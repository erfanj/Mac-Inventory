/// The broad groups a file can belong to.
///
/// The order is fixed: it decides which colour a category gets, so a category looks the same in every scan
/// no matter how much space it uses.
public enum FileCategory: UInt8, CaseIterable, Sendable, Codable, Identifiable {
    case video, images, audio, documents, apps, archives, code, data, other

    public var id: UInt8 { rawValue }

    public var title: String {
        switch self {
        case .video: "Video"
        case .images: "Images"
        case .audio: "Audio"
        case .documents: "Documents"
        case .apps: "Apps & System"
        case .archives: "Archives & Disk Images"
        case .code: "Code"
        case .data: "Data"
        case .other: "Other"
        }
    }
}

/// A colour with components in the range 0...1, in the sRGB colour space.
public struct SRGBColor: Sendable, Hashable {
    public var red: Float
    public var green: Float
    public var blue: Float

    public init(red: Float, green: Float, blue: Float) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public init(hex: UInt32) {
        self.init(
            red: Float((hex >> 16) & 0xFF) / 255,
            green: Float((hex >> 8) & 0xFF) / 255,
            blue: Float(hex & 0xFF) / 255)
    }
}

extension FileCategory {
    /// The category's colour.
    ///
    /// Any two tiles can touch in a treemap, so these were chosen by search so that every pair (not only
    /// neighbours in the list) stays distinguishable, including with red-green colour blindness.
    /// `docs/DESIGN.md` records the measured distances. Re-measure before changing a value.
    public func color(dark: Bool) -> SRGBColor {
        switch self {
        case .video: SRGBColor(hex: dark ? 0xE37783 : 0xF85C75)
        case .images: SRGBColor(hex: dark ? 0xC29600 : 0xE1AD21)
        case .audio: SRGBColor(hex: dark ? 0xA22269 : 0x97016B)
        case .documents: SRGBColor(hex: dark ? 0x0486F3 : 0x3E90FF)
        case .apps: SRGBColor(hex: dark ? 0x6B42C1 : 0x443DBB)
        case .archives: SRGBColor(hex: dark ? 0x8A4E00 : 0x7F5200)
        case .code: SRGBColor(hex: dark ? 0x548841 : 0x329700)
        case .data: SRGBColor(hex: dark ? 0x16B1B6 : 0x38CFC4)
        case .other: SRGBColor(hex: dark ? 0x73767D : 0x979AA1)
        }
    }
}
