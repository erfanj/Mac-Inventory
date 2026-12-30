import Synchronization

/// A lowercase ASCII filename extension of up to 15 bytes, packed so that it can be compared and hashed cheaply.
struct ExtensionKey: Hashable, Sendable {
    private(set) var low: UInt64 = 0
    private(set) var high: UInt64 = 0

    /// Extracts the extension of a filename, or returns nil if it has none that says anything about its contents.
    ///
    /// Dotfiles (`.zshrc`), purely numeric suffixes (`log.1`) and long or non-ASCII suffixes don't count.
    @inline(__always)
    init?(filename: UnsafeBufferPointer<UInt8>) {
        let count = filename.count
        var dot = count - 1
        let lowest = max(1, count - 16)
        while dot >= lowest, filename[dot] != UInt8(ascii: ".") { dot -= 1 }
        guard dot >= lowest, dot < count - 1 else { return nil }

        var hasLetter = false
        var shift: UInt64 = 0
        for index in (dot + 1)..<count {
            var byte = filename[index]
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"): hasLetter = true
            case UInt8(ascii: "A")...UInt8(ascii: "Z"):
                hasLetter = true
                byte |= 0x20
            case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "_"), UInt8(ascii: "+"): break
            default: return nil
            }
            if shift < 64 { low |= UInt64(byte) << shift } else { high |= UInt64(byte) << (shift - 64) }
            shift += 8
        }
        guard hasLetter else { return nil }
    }

    var string: String {
        var bytes: [UInt8] = []
        for word in [low, high] {
            for shift in stride(from: UInt64(0), to: 64, by: 8) {
                let byte = UInt8(truncatingIfNeeded: word >> shift)
                if byte != 0 { bytes.append(byte) }
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    @inline(__always)
    var cacheSlot: Int {
        let mixed = (low ^ (high &* 0x9E37_79B9_7F4A_7C15)) &* 0xD6E8_FEB8_6659_FD93
        return Int(truncatingIfNeeded: mixed >> 55)  // 9 bits, see KindLookup
    }
}

/// Hands out one kind number per distinct extension, shared by all scanning threads.
final class KindRegistry: Sendable {
    private struct State {
        var numbers: [ExtensionKey: UInt16] = [:]
        var keys: [ExtensionKey] = []
    }

    private let state = Mutex(State())

    func number(for key: ExtensionKey) -> UInt16 {
        state.withLock { state in
            if let number = state.numbers[key] { return number }
            let next = Int(BuiltInKind.extensionBase) + state.keys.count
            guard next < Int(UInt16.max) else { return BuiltInKind.plain.rawValue }
            state.keys.append(key)
            state.numbers[key] = UInt16(next)
            return UInt16(next)
        }
    }

    /// The table that turns kind numbers into names and categories.
    ///
    /// Looking up a name can be slow, so each one is only resolved once, and never while holding the lock that
    /// scanning threads need.
    func makeKinds() -> [FileKind] {
        let keys = state.withLock { $0.keys }
        return resolved.withLock { kinds in
            for key in keys.dropFirst(kinds.count - Int(BuiltInKind.extensionBase)) {
                kinds.append(KindCatalog.kind(id: UInt16(kinds.count), fileExtension: key.string))
            }
            return kinds
        }
    }

    private let resolved = Mutex<[FileKind]>(
        (0..<BuiltInKind.extensionBase).map { number in
            BuiltInKind(rawValue: number)?.kind
                ?? FileKind(id: number, fileExtension: "", name: "", category: .other, isPackage: false)
        })
}

/// One thread's cache in front of the registry. Most files share a handful of extensions, so this avoids
/// nearly all locking and hashing.
struct KindLookup {
    private let registry: KindRegistry
    private var keys = [ExtensionKey?](repeating: nil, count: 512)
    private var numbers = [UInt16](repeating: 0, count: 512)

    init(registry: KindRegistry) { self.registry = registry }

    @inline(__always)
    mutating func number(for key: ExtensionKey) -> UInt16 {
        let slot = key.cacheSlot
        if keys[slot] == key { return numbers[slot] }
        let number = registry.number(for: key)
        keys[slot] = key
        numbers[slot] = number
        return number
    }
}
