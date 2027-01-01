import Foundation

#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// A specific type of file, such as "MPEG-4 movie". Kinds are told apart by filename extension.
public struct FileKind: Sendable, Hashable, Identifiable {
    /// Position in `FileTree.kinds`.
    public let id: UInt16
    /// Lowercase extension without the dot. Empty for the built-in kinds below.
    public let fileExtension: String
    public let name: String
    public let category: FileCategory
    /// Whether a folder with this extension is shown as a single item, like an app.
    public let isPackage: Bool

    /// Whether this stands for the unused space of a volume and not for files.
    public var isFreeSpace: Bool { id == BuiltInKind.freeSpace.rawValue }
}

/// Kinds that don't come from a filename extension.
enum BuiltInKind: UInt16, CaseIterable {
    case plain, folder, symbolicLink, executable, freeSpace, otherSpace

    /// Extension kinds are numbered from here on.
    static let extensionBase: UInt16 = 16

    var kind: FileKind {
        let (name, category): (String, FileCategory) =
            switch self {
            case .plain: ("Document without extension", .other)
            case .folder: ("Folder", .other)
            case .symbolicLink: ("Alias", .other)
            case .executable: ("Unix executable", .apps)
            case .freeSpace: ("Free space", .other)
            case .otherSpace: ("System & hidden space", .other)
            }
        return FileKind(id: rawValue, fileExtension: "", name: name, category: category, isPackage: false)
    }
}

/// Works out the category and display name for a filename extension.
enum KindCatalog {
    static func kind(id: UInt16, fileExtension: String) -> FileKind {
        let known = categories[fileExtension]
        var name = "\(fileExtension.uppercased()) file"
        var category = known ?? .other
        var isPackage = packages.contains(fileExtension)

        #if canImport(UniformTypeIdentifiers)
        // The system knows localized names, and types that installed apps have declared. An extension can stand for files
        // as well as for packages, such as "pages".
        let package = type(for: fileExtension, conformingTo: .package)
        if let type = type(for: fileExtension, conformingTo: .data) ?? package {
            if let description = type.localizedDescription, !description.isEmpty {
                name = description.prefix(1).uppercased() + description.dropFirst()
            }
            if known == nil { category = self.category(of: type) }
        }
        isPackage = isPackage || package != nil
        #endif
        return FileKind(id: id, fileExtension: fileExtension, name: name, category: category, isPackage: isPackage)
    }

    /// Whether a folder with this name is shown as a single item.
    static func isPackage(name: [UInt8]) -> Bool {
        name.withUnsafeBufferPointer { ExtensionKey(filename: $0) }.map { kind(id: 0, fileExtension: $0.string).isPackage } ?? false
    }

    #if canImport(UniformTypeIdentifiers)
    /// Nil if neither the system nor an app has declared one.
    private static func type(for fileExtension: String, conformingTo supertype: UTType) -> UTType? {
        UTType(filenameExtension: fileExtension, conformingTo: supertype).flatMap { $0.isDynamic ? nil : $0 }
    }

    private static func category(of type: UTType) -> FileCategory {
        let rules: [(UTType, FileCategory)] = [
            (.movie, .video), (.video, .video), (.image, .images), (.audio, .audio),
            (.archive, .archives), (.diskImage, .archives),
            (.application, .apps), (.framework, .apps), (.executable, .apps), (.bundle, .apps),
            (.sourceCode, .code), (.script, .code), (.json, .code), (.xml, .code), (.propertyList, .code),
            (.database, .data), (.log, .data),
            (.presentation, .documents), (.spreadsheet, .documents), (.font, .documents), (.text, .documents),
            (.compositeContent, .documents),
        ]
        return rules.first { type.conforms(to: $0.0) }?.1 ?? .other
    }
    #endif

    private static let packages: Set<String> = [
        "app", "appex", "band", "bundle", "component", "dsym", "fcpbundle", "imovielibrary",
        "kext", "key", "logicx", "mdimporter", "musiclibrary", "numbers", "pages", "pkg", "playground",
        "photoslibrary", "plugin", "prefpane", "qlgenerator", "rtfd", "saver", "sparsebundle", "tvlibrary",
        "utm", "vst", "vst3", "workflow", "xcarchive", "xcodeproj", "xcworkspace", "xpc",
    ]

    private static let categories: [String: FileCategory] = {
        let lists: [(FileCategory, String)] = [
            (.video, """
                mov mp4 m4v mkv avi webm mpg mpeg m2ts mts ts vob wmv flv 3gp 3g2 ogv mxf braw r3d dv prproj
                fcpbundle imovielibrary tvlibrary srt
                """),
            (.images, """
                jpg jpeg png gif tif tiff heic heif webp bmp ico icns svg psd psb ai eps raw dng cr2 cr3 nef arw
                orf raf rw2 avif jxl exr hdr tga xcf sketch fig procreate afphoto afdesign blend photoslibrary
                car ktx ktx2 dds astc pvr icon
                """),
            (.audio, """
                mp3 m4a aac wav aif aiff flac alac ogg opus wma mid midi caf amr m4b m4p aup3 als logicx band
                musiclibrary sf2 exs nki ncw
                """),
            (.documents, """
                pdf doc docx xls xlsx ppt pptx pages numbers key rtf rtfd txt md markdown odt ods odp epub mobi
                azw3 csv tsv tex bib eml emlx msg mbox ics vcf webloc one djvu ttf otf ttc woff woff2 dfont
                """),
            (.apps, """
                app appex framework dylib so kext bundle plugin prefpane component xpc saver exe dll msi o a lib
                node wasm nib storyboardc metallib strings loctable stringsdict tbd vst vst3 aaxplugin sys class
                xcarchive dsym
                """),
            (.archives, """
                zip gz tgz bz2 tbz xz txz zst 7z rar tar dmg iso pkg mpkg xip cpio deb rpm jar war apk ipa ipsw
                aar sparseimage sparsebundle img qcow2 vmdk vdi vhd vhdx utm pvm hdd toast aea lz4 br whl crate
                """),
            (.code, """
                swift m mm h hpp c cc cpp cxx rs go py pyc pyi ipynb rb java kt kts js mjs cjs jsx tsx vue svelte
                css scss sass less html htm xml json jsonl yaml yml toml ini cfg conf plist sh bash zsh fish pl
                php lua r jl scala clj ex exs erl hs ml sql graphql proto gradle cmake make mk map lock patch
                diff d swiftmodule swiftinterface swiftdoc pbxproj xcodeproj xcworkspace playground xib storyboard
                xcconfig entitlements modulemap
                """),
            (.data, """
                db sqlite sqlite3 sqlitedb db-wal db-shm realm mdb accdb ldb sst log ips crash dat data bin cache
                pack idx index parquet arrow feather h5 hdf5 npy npz pkl pt pth safetensors gguf ggml onnx
                mlmodel mlmodelc mlpackage weights ckpt tflite rdb dump bak tmp swp store tracev3 lm vmem sav
                """),
        ]
        var result: [String: FileCategory] = [:]
        for (category, list) in lists {
            for word in list.split(whereSeparator: \.isWhitespace) { result[String(word)] = category }
        }
        return result
    }()
}
