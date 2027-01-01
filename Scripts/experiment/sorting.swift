// Temporary: how long it takes to sort names like Finder does, and whether faster ways give the same order.
import CoreServices
import Foundation

let count = 50_000
var names: [String] = (0..<count).map { index in
    switch index % 6 {
    case 0: "IMG_\(index).JPG"
    case 1: "Screenshot \(index) at \(index / 60 % 24).\(index % 60).png"
    case 2: "Ünïcödé \(index).txt"
    case 3: "\(UInt64(index) &* 0x9E37_79B9_7F4A_7C15).cache"
    case 4: "message-\(index)@example.com.eml"
    default: ["写真 \(index)", "🎉 \(index).mov", "_private\(index)", ".hidden \(index)", "É\(index)", "e\u{301}\(index)", "ｆｕｌｌ\(index)"][index / 6 % 7]
    }
}
names.shuffle()

func time<T>(_ label: String, _ work: () -> T) -> T {
    let start = ContinuousClock.now
    let result = work()
    print("\(label): \(ContinuousClock.now - start)")
    return result
}

/// Sorts several parts at the same time, and then merges them.
func sortInParallel(_ count: Int, _ isBefore: @escaping @Sendable (Int, Int) -> Bool) -> [Int] {
    let parts = 8
    var all = Array(0..<count)
    all.withUnsafeMutableBufferPointer { buffer in
        nonisolated(unsafe) let buffer = buffer
        DispatchQueue.concurrentPerform(iterations: parts) { part in
            let range = count * part / parts..<count * (part + 1) / parts
            var slice = UnsafeMutableBufferPointer(rebasing: buffer[range])
            slice.sort(by: isBefore)
        }
    }
    var runs = (0..<parts).map { Array(all[count * $0 / parts..<count * ($0 + 1) / parts]) }
    while runs.count > 1 {
        let pairs = runs
        nonisolated(unsafe) var merged = [[Int]](repeating: [], count: pairs.count / 2)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: pairs.count / 2) { pair in
            let (a, b) = (pairs[2 * pair], pairs[2 * pair + 1])
            var (i, j, result) = (0, 0, [Int]())
            result.reserveCapacity(a.count + b.count)
            while i < a.count, j < b.count {
                if isBefore(b[j], a[i]) { result.append(b[j]); j += 1 } else { result.append(a[i]); i += 1 }
            }
            result += a[i...] + b[j...]
            lock.withLock { merged[pair] = result }
        }
        runs = merged
    }
    return runs[0]
}

print("locale \(Locale.current.identifier), \(ProcessInfo.processInfo.activeProcessorCount) cores")
let now = time("like now") { names.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }

let strings: [CFString] = time("make strings") {
    names.map { name in
        let units = Array(name.utf16)
        return CFStringCreateWithCharacters(nil, units, units.count)
    }
}
nonisolated(unsafe) let fixed = strings
let locale = CFLocaleCopyCurrent()!
nonisolated(unsafe) let fixedLocale = locale
let options: CFStringCompareFlags = [
    .compareCaseInsensitive, .compareNonliteral, .compareLocalized, .compareNumerically, .compareWidthInsensitive,
    .compareForcedOrdering,
]
@Sendable func isBefore(_ a: Int, _ b: Int) -> Bool {
    CFStringCompareWithOptionsAndLocale(
        fixed[a], fixed[b], CFRange(location: 0, length: CFStringGetLength(fixed[a])), options, fixedLocale) == .compareLessThan
}
let direct = time("CFString") { (0..<count).sorted(by: isBefore) }.map { names[$0] }
print("  same order: \(direct == now)")
let parallel = time("CFString in parallel") { sortInParallel(count, isBefore) }.map { names[$0] }
print("  same order: \(parallel == now)")
let list = names
let parallelNow = time("like now in parallel") {
    sortInParallel(count) { list[$0].localizedStandardCompare(list[$1]) == .orderedAscending }
}.map { names[$0] }
print("  same order: \(parallelNow == now)")

// Keys that can be compared byte by byte, as in Apple's old Technical Q&A 1159.
var collator: CollatorRef?
let collation = UCCollateOptions(
    kUCCollateComposeInsensitiveMask | kUCCollateWidthInsensitiveMask | kUCCollateCaseInsensitiveMask
        | kUCCollateDigitsOverrideMask | kUCCollateDigitsAsNumberMask | kUCCollatePunctuationSignificantMask)
UCCreateCollator(nil, 0, collation, &collator)
let keys: [[UCCollationValue]] = time("keys") {
    names.map { name in
        let units = Array(name.utf16)
        var key = [UCCollationValue](repeating: 0, count: units.count * 5 + 10)
        var size = 0
        UCGetCollationKey(collator, units, units.count, key.count, &size, &key)
        return Array(key[..<size])
    }
}
let byKey = time("sort by keys") { (0..<count).sorted { keys[$0].lexicographicallyPrecedes(keys[$1]) } }.map { names[$0] }
print("  same order: \(byKey == now), \(zip(byKey, now).filter { $0 != $1 }.count) are elsewhere")
for (mine, real) in zip(direct, now).filter({ $0 != $1 }).prefix(5) { print("    \(mine) instead of \(real)") }

// Every pair counts, not only those that a sort happens to compare.
var different = 0
for _ in 0..<300_000 {
    let (a, b) = (Int.random(in: 0..<count), Int.random(in: 0..<count))
    if (names[a].localizedStandardCompare(names[b]) == .orderedAscending) != isBefore(a, b) { different += 1 }
}
print("CFString disagrees for \(different) of 300000 pairs")
