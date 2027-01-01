/// The places where things are that someone can do without, and what has to be true for them.
///
/// Apps are free to keep something precious even in a cache, and some do. So this only has places for which Apple or the
/// makers of a tool say that things there can go, and leaves out what's known to be an exception.
enum SuggestionRules {
    /// After how many days without a change something counts as not used any more. The explanations mention that.
    static let oldUse = 90
    static let oldBackup = 180

    struct Place {
        let kind: Suggestion.Kind
        /// The path below a home folder. A star stands for any characters in a name.
        let path: [[UInt8]]
        /// How many folders further up the one is whose name tells what an item belongs to.
        var ownerDistance = 0
        /// Only suggests what hasn't changed for so many days.
        var minimumAge: Int?
        /// Names at the end of the path that aren't suggested. They can have a star, too.
        var exceptions: [[UInt8]] = []

        init(
            _ kind: Suggestion.Kind, _ path: String, ownerDistance: Int = 0, minimumAge: Int? = nil,
            except exceptions: [String] = []
        ) {
            self.kind = kind
            self.path = path.split(separator: "/").map { Array($0.utf8) }
            self.ownerDistance = ownerDistance
            self.minimumAge = minimumAge
            self.exceptions = exceptions.map { Array($0.utf8) }
        }
    }

    /// An item only belongs to the first place that fits.
    static let places: [Place] = [
        Place(.xcodeBuilds, "Library/Developer/Xcode/DerivedData/*"),
        Place(.xcodeBuilds, "Library/Developer/CoreSimulator/Caches/*"),
        // There's one for each system: iOS, watchOS and so on.
        Place(.deviceSupport, "Library/Developer/Xcode/* DeviceSupport/*"),
        // Without this folder, a simulator starts like a new one. The files next to it say which one it is.
        Place(.simulators, "Library/Developer/CoreSimulator/Devices/*/data", ownerDistance: 1, minimumAge: oldUse),

        Place(.downloads, "Library/Caches/Homebrew"),
        Place(.downloads, "Library/Caches/CocoaPods"),
        Place(.downloads, "Library/Caches/org.swift.swiftpm"),
        Place(.downloads, "Library/Caches/org.carthage.CarthageKit"),
        Place(.downloads, "Library/Caches/Yarn"),
        Place(.downloads, "Library/Caches/pnpm"),
        Place(.downloads, "Library/Caches/pip"),
        Place(.downloads, "Library/Caches/pypoetry/cache", ownerDistance: 1),
        Place(.downloads, "Library/Caches/pypoetry/artifacts", ownerDistance: 1),
        Place(.downloads, "Library/Caches/composer"),
        Place(.downloads, "Library/Caches/deno"),
        Place(.downloads, "Library/Caches/go-build"),
        Place(.downloads, "Library/pnpm/store", ownerDistance: 1),
        Place(.downloads, ".npm/_cacache", ownerDistance: 1),
        Place(.downloads, ".npm/_npx", ownerDistance: 1),
        Place(.downloads, ".yarn/berry/cache", ownerDistance: 2),
        Place(.downloads, ".bun/install/cache", ownerDistance: 2),
        Place(.downloads, ".cargo/registry", ownerDistance: 1),
        Place(.downloads, ".cargo/git", ownerDistance: 1),
        Place(.downloads, ".gradle/caches", ownerDistance: 1),
        Place(.downloads, ".gradle/wrapper/dists", ownerDistance: 2),
        Place(.downloads, ".cocoapods/repos", ownerDistance: 1),
        Place(.downloads, ".nuget/packages", ownerDistance: 1),
        // Next to this folder is what someone needs to sign in.
        Place(.downloads, ".cache/huggingface/hub/*"),

        Place(.appCaches, "Library/Caches/Google/*", except: ["AndroidStudio*"]),
        Place(
            .appCaches, "Library/Caches/*",
            except: [
                // Their caches have the local history of files in them.
                "JetBrains", "Google",
                // Environments that projects use, and programs that only come back when someone installs them again.
                "pypoetry", "Coursier", "ms-playwright*", "Cypress",
            ]),
        Place(.appCaches, "Library/Containers/*/Data/Library/Caches/*", ownerDistance: 4),
        Place(.appCaches, "Library/Group Containers/*/Library/Caches/*", ownerDistance: 3),

        Place(.deviceBackups, "Library/Application Support/MobileSync/Backup/*", minimumAge: oldBackup),
        Place(.docker, "Library/Containers/com.docker.docker/Data/vms/*/data/Docker.raw"),
        Place(.trash, ".Trash"),
    ]

    /// Folders in a project that a tool can make again from a file next to them.
    static let projectFolders: [(name: [UInt8], source: [UInt8])] = [
        ("node_modules", "package.json"), ("Pods", "Podfile"), ("target", "Cargo.toml"), (".build", "Package.swift"),
    ].map { (Array($0.utf8), Array($1.utf8)) }

    /// Folders at the top of a disk that have nothing to do with anyone's own projects.
    static let systemFolders = Set(
        [
            "Applications", "System", "Volumes", "bin", "cores", "dev", "etc", "opt", "private", "sbin", "tmp", "usr",
            "var",
        ].map { Array($0.utf8) })

    /// Whether programs keep their own things in a folder with this name, wherever it is. There's also a Library in a copy
    /// of a home folder.
    static func belongsToPrograms(_ name: some Collection<UInt8>) -> Bool {
        name.first == UInt8(ascii: ".") || name.elementsEqual("Library".utf8)
    }

    /// Whether a name fits a pattern with at most one star in it.
    static func fits(_ name: some BidirectionalCollection<UInt8>, _ pattern: [UInt8]) -> Bool {
        guard let star = pattern.firstIndex(of: UInt8(ascii: "*")) else { return name.elementsEqual(pattern) }
        let (start, end) = (pattern[..<star], pattern[(star + 1)...])
        return name.count >= start.count + end.count && name.starts(with: start)
            && name.suffix(end.count).elementsEqual(end)
    }
}
