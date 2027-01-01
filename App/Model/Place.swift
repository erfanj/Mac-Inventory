import Foundation
import InventoryCore

/// Something that someone wants to see in a window.
enum Place: Sendable {
    case folder(URL)
    case savedScan(URL)
    /// Something else, for example a picture or a web page.
    case other(name: String)
    case missing(name: String)

    /// The first folder or saved scan among some things. Asks the disk, which can take a while.
    init?(anyOf urls: [URL]) {
        for url in urls where url.isFileURL {
            // An alias or a symbolic link stands for something else.
            let url = (try? URL(resolvingAliasFileAt: url)) ?? url
            if url.isFolder {
                self = .folder(url)
                return
            }
            if SavedScan.isSavedScan(url) {
                self = .savedScan(url)
                return
            }
        }
        guard let url = urls.first else { return nil }
        let isMissing = url.isFileURL && !FileManager.default.fileExists(atPath: url.filePath)
        let name = url.isFileURL ? url.lastPathComponent : url.host() ?? url.absoluteString
        self = isMissing ? .missing(name: name) : .other(name: name)
    }
}
