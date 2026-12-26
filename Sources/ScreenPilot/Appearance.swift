import SwiftUI
import AppKit

enum AppPalette {
    private static func color(_ day: Int, _ night: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? night : day
            return NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                           green: CGFloat((hex >> 8) & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
    static let accent = color(0x096C59, 0x78E8C4)
    static let canvas = color(0xF6F8F8, 0x14191C)
    static let surface = color(0xFFFFFF, 0x20272B)
    static let sidebar = color(0xEDF2F1, 0x192024)
    static let selected = color(0xD4EAE3, 0x26443E)
    static let tint = color(0xE8F5F0, 0x1C3835)
    static let border = color(0xDEE5E3, 0x343F43)
    static let secondary = color(0x526460, 0xB1C2BF)
    static let warning = color(0x99540C, 0xFFBD72)
}

extension View {
    func panel(radius: CGFloat = 16, selected: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self
            .background(AppPalette.surface, in: shape)
            .overlay {
                shape.strokeBorder(selected ? AppPalette.accent : AppPalette.border, lineWidth: selected ? 2 : 1)
                    .allowsHitTesting(false)
            }
    }
}

struct PanelSection<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: Content

    init(_ title: String, icon: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Label {
                Text(title).font(.system(size: 15, weight: .semibold))
            } icon: {
                Image(systemName: icon).foregroundStyle(AppPalette.accent)
            }
            .accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .panel()
    }
}

struct ActionMessage: View {
    let text: String
    var warning = false

    var body: some View {
        Label(text, systemImage: warning ? "exclamationmark.triangle" : "info.circle")
            .font(.callout)
            .foregroundStyle(warning ? AppPalette.warning : AppPalette.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }
}
