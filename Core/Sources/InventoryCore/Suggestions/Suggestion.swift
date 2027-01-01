/// Some items in well-known places that someone can probably do without.
public struct Suggestion: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable, CaseIterable {
        case appCaches, xcodeBuilds, deviceSupport, oldProjects, downloads
        // These don't come back.
        case deviceBackups, simulators, docker, trash
    }

    public struct Item: Sendable, Equatable, Identifiable {
        public let id: NodeID
        /// The item whose name tells what this one belongs to. For the cache of an app, that's the folder of the app.
        public let owner: NodeID
        public let bytes: Int64
        /// When someone last worked with it, as far as dates tell. Nil if that isn't a reason to suggest it.
        public let lastUse: UInt32?
    }

    public let kind: Kind
    /// Largest first. None of them is inside another.
    public let items: [Item]

    public var id: Kind { kind }
    public var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
}

extension Suggestion.Kind {
    public var title: String {
        switch self {
        case .appCaches: "App Caches"
        case .xcodeBuilds: "Xcode Builds"
        case .deviceSupport: "Xcode Device Support"
        case .simulators: "Unused Simulators"
        case .oldProjects: "Old Projects"
        case .downloads: "Developer Downloads"
        case .deviceBackups: "iPhone and iPad Backups"
        case .docker: "Docker"
        case .trash: "Trash"
        }
    }

    public var explanation: String {
        switch self {
        case .appCaches: "Apps make or load these files again when they need them. It’s best to quit an app first."
        case .xcodeBuilds: "Xcode makes these again the next time you build."
        case .deviceSupport: "Xcode copies these from an iPhone or another device again when you connect it."
        case .simulators:
            "Not used for 3 months. Delete those that you don’t need in Xcode, where it lists your devices. Without their files, "
                + "they can’t start any more."
        case .oldProjects: "Packages and builds in projects that haven’t changed for 3 months. Your tools can bring them back."
        case .downloads: "Package managers keep what they’ve downloaded, and download it again when it’s needed."
        case .deviceBackups: "Not renewed for 6 months. They don’t come back, so be sure that you don’t need them."
        case .docker:
            "Holds all images, containers and volumes. Don’t move it. It gets smaller when you delete some of them in Docker "
                + "Desktop."
        case .trash: "What’s in the Trash takes up space until you empty it."
        }
    }

    /// Whether programs make or load these things again by themselves.
    public var comesBack: Bool {
        switch self {
        case .appCaches, .xcodeBuilds, .deviceSupport, .oldProjects, .downloads: true
        case .deviceBackups, .simulators, .docker, .trash: false
        }
    }

    /// Whether the items can just go to the Trash. Otherwise, there's another program that knows how to delete them.
    public var canMoveToTrash: Bool {
        switch self {
        case .appCaches, .xcodeBuilds, .deviceSupport, .oldProjects, .downloads, .deviceBackups: true
        case .simulators, .docker, .trash: false
        }
    }
}
