import SwiftUI
import UniformTypeIdentifiers

typealias LocalState = SwiftUI.State

extension View {
    @ViewBuilder func dockGlass(_ shape: ButtonBorderShape = .capsule) -> some View {
        if #available(macOS 26, *) { buttonStyle(.glass).buttonBorderShape(shape).tint(nil) }
        else { buttonStyle(.bordered).buttonBorderShape(shape) }
    }

    @ViewBuilder func dockProminent(_ shape: ButtonBorderShape = .capsule) -> some View {
        if #available(macOS 26, *) { buttonStyle(.glassProminent).buttonBorderShape(shape) }
        else { buttonStyle(.borderedProminent).buttonBorderShape(shape) }
    }

    func dockMenu() -> some View {
        menuStyle(.button).menuIndicator(.visible).dockGlass().controlSize(.large)
    }
}

struct WorkspaceBackground: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            if !opaque {
                LinearGradient(colors: [.blue.opacity(scheme == .dark ? 0.14 : 0.09), .cyan.opacity(0.02), .clear],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [.cyan.opacity(scheme == .dark ? 0.09 : 0.12), .clear],
                               center: .bottomLeading, startRadius: 0, endRadius: 650)
            }
        }.ignoresSafeArea()
    }
}

struct ProjectFolder: View {
    let stack: [String]
    var size: CGFloat = 56
    private static let image = NSWorkspace.shared.icon(for: .folder)

    private var symbol: String {
        switch stack.first {
        case "React": "atom"
        case "Swift": "swift"
        case "Xcode": "hammer.fill"
        case "Rust": "gearshape.fill"
        case "FastAPI", "Vite": "bolt.fill"
        case "Python", "Flask", "Django": "terminal.fill"
        case "Astro": "sparkles"
        case "Docker": "shippingbox.fill"
        case "Vue", "Next.js", "Nuxt", "Svelte": "globe"
        default: "chevron.left.forwardslash.chevron.right"
        }
    }

    var body: some View {
        Image(nsImage: Self.image)
            .resizable().scaledToFit()
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.32, weight: .semibold))
                    .foregroundStyle(Color(red: 0.02, green: 0.29, blue: 0.54).opacity(0.7))
                    .shadow(color: .white.opacity(0.4), radius: 0.4, y: 1)
                    .offset(y: size * 0.075)
            }.accessibilityHidden(true)
    }
}

struct AppIcon: View {
    let url: URL?
    let fallback: String
    var size: CGFloat = 19
    private static let icons = NSCache<NSURL, NSImage>()

    private static func image(for url: URL) -> NSImage {
        if let icon = icons.object(forKey: url as NSURL) { return icon }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icons.setObject(icon, forKey: url as NSURL)
        return icon
    }

    var body: some View {
        if let url {
            Image(nsImage: Self.image(for: url))
                .resizable().frame(width: size, height: size)
        } else {
            Image(systemName: fallback).frame(width: size, height: size)
        }
    }
}

struct ProjectSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @LocalState private var hovered = false
    var interactive = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        content
            .background {
                shape.fill(Color(nsColor: .controlBackgroundColor))
                    .shadow(color: .black.opacity(0.045), radius: 5, y: 3)
                if scheme == .dark { shape.fill(.white.opacity(0.03)) }
            }
            .overlay(shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.3 : 0.065)).allowsHitTesting(false))
            .overlay {
                if interactive {
                    shape.strokeBorder(.primary.opacity(0.13))
                        .opacity(hovered ? 1 : 0)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
                        .allowsHitTesting(false)
                }
            }
            .onHover { if interactive { hovered = $0 } }
    }
}
