import Foundation
import InventoryCore

/// Something that someone wants to see in a window.
enum Place: Sendable {
    case folder(URL)
    case savedScan(URL)
    /// Something else, for example a picture or a web page.
    case other(name: String)
    case missing(name: String)

    /// All folders and saved scans among some things, or what the first one is if there are none. This asks the disk, which
    /// can take a while.
    static func all(in urls: [URL]) -> [Place] {
        let places = urls.compactMap(Place.init(at:))
        guard places.isEmpty, let url = urls.first else { return places }
        let isMissing = url.isFileURL && !FileManager.default.fileExists(atPath: url.filePath)
        let name = url.isFileURL ? url.lastPathComponent : url.host() ?? url.absoluteString
        return [isMissing ? .missing(name: name) : .other(name: name)]
    }

    /// Nil if it's neither a folder nor a saved scan.
    private init?(at url: URL) {
        guard url.isFileURL else { return nil }
        // An alias or a symbolic link stands for something else.
        let url = (try? URL(resolvingAliasFileAt: url)) ?? url
        if url.isFolder {
            self = .folder(url)
        } else if SavedScan.isSavedScan(url) {
            self = .savedScan(url)
        } else {
            return nil
        }
    }

    /// Nil if there's nothing to see there.
    var url: URL? {
        switch self {
        case .folder(let url), .savedScan(let url): url
        case .other, .missing: nil
        }
    }
}
