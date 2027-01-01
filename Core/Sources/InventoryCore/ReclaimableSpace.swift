import Dispatch
import Foundation
import Synchronization

/// What becomes free when something is deleted.
public struct FreedSpace: Sendable, Equatable {
    /// At least this much.
    public var bytes: Int64
    /// The part of it that snapshots may still have. If there are any, it only becomes free when they're gone as well.
    public var held: Int64

    public init(bytes: Int64 = 0, held: Int64 = 0) {
        self.bytes = bytes
        self.held = held
    }
}

/// Finds out how much space deleting something would really free.
///
/// Copies made with Finder share their data with the original. As long as one of them is left, that data stays on disk.
/// The same goes for a file that also has a name somewhere else (a hard link), and for local Time Machine snapshots.
///
/// Only the disk knows, and it has to be asked about every single file. So the answers are kept: as long as the same
/// scan is shown, no file is asked about twice, whatever is moved to the Trash or scanned again in the meantime.
public final class ReclaimableSpace: Sendable {
    /// Answers questions about a file. Returns nil if that's not possible.
    typealias Disk = @Sendable (
        _ path: UnsafePointer<CChar>, _ allocated: Int64, _ sharesData: Bool
    ) -> FileSharing?

    private let disk: Disk
    private let answers = Mutex(Answers())
    private let askedCount = Atomic<Int>(0)

    /// Keep one of these for each scan. Other scans have other identifiers.
    public convenience init() {
        self.init { FileSharing(path: $0, allocated: $1, sharesData: $2) }
    }

    /// Tests can bring a disk of their own.
    init(disk: @escaping Disk) { self.disk = disk }

    /// How many files the disk has been asked about. Goes up while something is being measured.
    public var askedFiles: Int { askedCount.load(ordering: .relaxed) }

    /// How many files the disk has to be asked about before it's clear how much space some items would free.
    public func unknownFiles(in ids: [NodeID], of tree: FileTree) -> Int { unknown(in: ids, of: tree).count }

    /// Adds up what all files inside some items would free together. None of the items may be inside another. Returns nil
    /// if the disk can't tell, if that takes too long, if the task is cancelled, or if the tree is from a saved scan. What
    /// was found out until then is kept.
    ///
    /// This can be a lot of files, so call it in the background.
    public func measure(_ ids: [NodeID], in tree: FileTree, within limit: Duration? = nil) -> FreedSpace? {
        // Other files can have the same paths by now.
        if tree.isSaved { return nil }
        let end = limit.map { ContinuousClock.now + $0 }
        guard ask(about: unknown(in: ids, of: tree), in: tree, until: end) else { return nil }

        let answers = answers.withLock { $0 }
        let namesInTrash = tree.namesInTrash(with: ids)
        var freed = FreedSpace()
        var (size, unclear) = (Int64(0), Int64(0))
        var copies: [UInt64: Copies] = [:]
        for id in ids {
            tree.visitFiles(in: id, opensPackages: true) { index, node in
                guard node.allocated > 0 else { return }
                size += node.allocated
                guard let answer = answers.answer(for: index, node, in: tree.volume) else {
                    unclear += node.allocated
                    return
                }
                if answer.names > 1, answer.names > namesInTrash[node.fileID] ?? 0 { return }
                if answer.copies > 1 {
                    copies[answer.copyID, default: Copies()].add(answer, size: node.allocated)
                } else {
                    freed.bytes += answer.own
                    freed.held += answer.held
                }
            }
        }
        // A few files don't matter.
        if unclear > size / 50 { return nil }

        if copies.contains(where: { !$0.value.isComplete }) {
            // Some of the others may be in the Trash already.
            for (index, answer) in answers.unusual where answer.copies > 1 && tree.wasMovedToTrash(index) {
                copies[answer.copyID]?.add(answer, size: tree.nodes[index].allocated)
            }
        }
        for group in copies.values where group.isComplete {
            freed.bytes += group.size
            freed.held += group.size
        }
        return freed
    }

    /// The files that have to be asked about. Those of the same folder are next to each other.
    private func unknown(in ids: [NodeID], of tree: FileTree) -> [UInt32] {
        let answers = answers.withLock { $0 }
        var files: [UInt32] = []
        for id in ids {
            tree.visitFiles(in: id, opensPackages: true) { index, node in
                if node.allocated > 0, answers.answer(for: index, node, in: tree.volume) == nil {
                    files.append(UInt32(index))
                }
            }
        }
        return files
    }

    /// Returns whether there was enough time for all of them.
    private func ask(about files: [UInt32], in tree: FileTree, until end: ContinuousClock.Instant?) -> Bool {
        if files.isEmpty { return true }
        let chunk = 100
        let next = Atomic<Int>(0)
        let isStopped = Atomic<Bool>(false)
        // The disk can answer several questions at a time. More threads than this would mostly wait for each other.
        let threads = min(4, (files.count + chunk - 1) / chunk)
        DispatchQueue.concurrentPerform(iterations: threads) { _ in
            while true {
                // One of these threads is the one that the task runs on. Only there it's clear whether it was cancelled.
                if Task.isCancelled || end.map({ ContinuousClock.now >= $0 }) ?? false {
                    isStopped.store(true, ordering: .relaxed)
                }
                let start = next.add(chunk, ordering: .relaxed).oldValue
                guard start < files.count, !isStopped.load(ordering: .relaxed) else { return }
                let found = files[start..<min(start + chunk, files.count)].map { file in
                    let allocated = tree.nodes[Int(file)].allocated
                    let answer = tree.withPath(of: NodeID(Int(file))) { disk($0, allocated, tree.volume.sharesData) }
                    return (Int(file), allocated, answer)
                }
                answers.withLock { answers in
                    for case (let index, let allocated, let answer?) in found {
                        answers.add(answer, for: index, allocated: allocated)
                    }
                }
                askedCount.add(found.count, ordering: .relaxed)
            }
        }
        return !isStopped.load(ordering: .relaxed)
    }
}

/// Some exact copies of the same file, all of which use the same space.
///
/// Another one that was changed since can also have some of it. There's no way to find out, and it's rare: most copies are
/// either never changed, or there's only one other.
private struct Copies {
    /// How many of them would be gone.
    private var gone = 0
    private var all = 0
    private(set) var size: Int64 = 0

    var isComplete: Bool { gone >= all }

    mutating func add(_ answer: FileSharing, size: Int64) {
        gone += 1
        // There may have been more of them when the disk was asked about another one.
        all = max(all, answer.copies)
        self.size = max(self.size, size)
    }
}

/// What the disk has said about the files of a scan. There can be millions, so most of them only take one byte.
private struct Answers {
    private enum Part: UInt8 {
        case unknown
        /// All of its space is its own.
        case all
        /// The same, but all of it is in a snapshot, too.
        case held
        case unusual
    }

    private var parts: ContiguousArray<Part> = []
    private(set) var unusual: [Int: FileSharing] = [:]

    /// Returns nil as long as the disk hasn't been asked.
    func answer(for index: Int, _ node: FileTree.Node, in volume: ScannedVolume) -> FileSharing? {
        if !volume.sharesData, !node.flags.contains(.severalNames) { return FileSharing(own: node.allocated) }
        guard index < parts.count else { return nil }
        return switch parts[index] {
        case .unknown: nil
        case .all: FileSharing(own: node.allocated)
        case .held: FileSharing(own: node.allocated, held: node.allocated)
        case .unusual: unusual[index]
        }
    }

    mutating func add(_ answer: FileSharing, for index: Int, allocated: Int64) {
        if index >= parts.count { parts.append(contentsOf: repeatElement(.unknown, count: index + 1 - parts.count)) }
        if answer == FileSharing(own: allocated) {
            parts[index] = .all
        } else if answer == FileSharing(own: allocated, held: allocated) {
            parts[index] = .held
        } else {
            parts[index] = .unusual
            unusual[index] = answer
        }
    }
}

extension FileTree {
    /// Passes the path on in the form that the file system wants.
    fileprivate func withPath<T>(of id: NodeID, _ body: (UnsafePointer<CChar>) -> T) -> T {
        (pathBytes(of: id) + [0]).withUnsafeBufferPointer { buffer in
            buffer.withMemoryRebound(to: CChar.self) { body($0.baseAddress!) }
        }
    }

    /// Whether an item was moved to the Trash since the scan, alone or with a folder around it.
    fileprivate func wasMovedToTrash(_ index: Int) -> Bool {
        var (index, isRemoved) = (index, false)
        while index != NodeID.root.index {
            let parent = Int(nodes[index].parent)
            // After another scan of a folder, what it found before doesn't belong to the tree any more.
            guard nodes[parent].children.contains(index) else { return false }
            isRemoved = isRemoved || nodes[index].flags.contains(.removed)
            index = parent
        }
        return isRemoved
    }
}
