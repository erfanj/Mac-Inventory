import InventoryCore
import SwiftUI

extension View {
    /// Floats above the content. Liquid Glass where macOS has it, a blurred panel elsewhere.
    @ViewBuilder
    func floatingPanel(cornerRadius: CGFloat = 20) -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            background(.regularMaterial, in: .rect(cornerRadius: cornerRadius))
                .overlay { RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(.separator, lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.18), radius: 14, y: 5)
        }
    }

    /// The button people most likely want.
    @ViewBuilder
    func prominentButton() -> some View {
        if #available(macOS 26, *) { buttonStyle(.glassProminent) } else { buttonStyle(.borderedProminent) }
    }

    /// Marks a row under the pointer, and optionally one that is switched on.
    func hoverBackground(isOn: Bool = false) -> some View { modifier(HoverBackground(isOn: isOn)) }

    /// Explains something when the pointer rests on it, and to VoiceOver.
    ///
    /// SwiftUI has `help` for that. But if the pointer leaves with its very first movement, as it often does with small
    /// buttons, that explanation stays for ten seconds and covers something else. In the toolbar, it's all right.
    func explained(by text: String) -> some View { shownInFull(text).accessibilityHint(text) }

    /// Shows text that may be cut off in full when the pointer rests on it. VoiceOver reads all of it anyway.
    func shownInFull(_ text: String) -> some View { overlay { HelpTag(text: text).accessibilityHidden(true) } }
}

private struct HelpTag: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSView { PassiveView() }

    func updateNSView(_ view: NSView, context: Context) {
        if view.toolTip != text { view.toolTip = text }
    }

    private final class PassiveView: NSView {
        /// Clicks are for what's below.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

private struct HoverBackground: ViewModifier {
    let isOn: Bool
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: 8)
                    .fill(isOn ? AnyShapeStyle(.tint.opacity(0.2)) : AnyShapeStyle(.quaternary.opacity(isHovered ? 0.6 : 0)))
            }
            .onHover { isHovered = $0 }
    }
}

/// Lines up the titles of labels below each other, although their icons aren't equally wide.
struct AlignedLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon
                .frame(width: 20)
                .accessibilityHidden(true)
            configuration.title
        }
    }
}

/// Explains the section of a form above it. By itself, macOS 15 would move it to the right.
struct Explanation: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A title on the left and a value on the right, like in a form.
struct SpreadLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer(minLength: 4)
            configuration.content
                .foregroundStyle(.secondary)
        }
    }
}

/// For sizes and other details that can be in the sidebar.
///
/// macOS 27 blends secondary text in a sidebar with what's behind it. That makes small text too pale, above all if someone
/// wants more contrast.
struct DetailStyle: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> some ShapeStyle {
        // In a selected row, text has to be white.
        guard #available(macOS 27, *), environment.backgroundProminence == .standard else {
            return AnyShapeStyle(.secondary)
        }
        return AnyShapeStyle(Color(nsColor: .secondaryLabelColor))
    }
}

extension ShapeStyle where Self == DetailStyle {
    static var detail: DetailStyle { DetailStyle() }
}

extension Color {
    init(_ color: SRGBColor) {
        self.init(.sRGB, red: Double(color.red), green: Double(color.green), blue: Double(color.blue))
    }
}

/// The square that connects a name with a colour in the treemap.
struct Swatch: View {
    let highlight: Highlight
    var size: CGFloat = 12
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size / 4)
        let color = Color(highlight.color(dark: colorScheme == .dark))
        Group {
            // What's gone isn't on the map, and the colour stands for what has shrunk there.
            if highlight == .change(.gone) { shape.strokeBorder(color, lineWidth: 2) } else { shape.fill(color) }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
