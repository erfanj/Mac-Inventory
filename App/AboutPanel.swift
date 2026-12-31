import AppKit

/// The panel that "About Mac Inventory" opens.
@MainActor
enum AboutPanel {
    static func show() {
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: credits,
            // Otherwise, the number of the build would follow the version in brackets.
            .version: "",
        ])
    }

    private static var credits: NSAttributedString {
        let maker = "@erfanj"
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        centered.paragraphSpacing = 2
        let credits = NSMutableAttributedString(
            string: "Made by \(maker)\nThe Basics Well Made Series",
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.labelColor,
                .paragraphStyle: centered,
            ])
        credits.addAttribute(
            .link, value: "https://github.com/erfanj", range: (credits.string as NSString).range(of: maker))
        return credits
    }
}
