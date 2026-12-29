import AppKit

@MainActor
enum Brand {
    static let icon = image("DevDockFolder", "icns")
    static let menu: NSImage = {
        let mark = image("MenuMark", "png")
            ?? NSImage(systemSymbolName: "folder.fill", accessibilityDescription: "DevDock")
            ?? NSImage()
        mark.isTemplate = true
        mark.size = NSSize(width: 19, height: 19)
        return mark
    }()

    private static func image(_ name: String, _ ext: String) -> NSImage? {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource: name, withExtension: ext)
                ?? bundle.url(forResource: name, withExtension: ext, subdirectory: "Resources") else { return nil }
        return NSImage(contentsOf: url)
    }
}
