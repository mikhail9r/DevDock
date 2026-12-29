import AppKit

struct Editor: Identifiable, Hashable {
    let url: URL
    var id: String { url.path }
    var name: String {
        let label = url.deletingPathExtension().lastPathComponent
        return label == "Visual Studio Code" ? "VS Code" : label
    }

    @MainActor static func installed() -> [Editor] {
        ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.openai.codex",
         "dev.zed.Zed", "com.sublimetext.4", "com.panic.Nova", "com.apple.dt.Xcode",
         "com.jetbrains.WebStorm", "com.jetbrains.intellij", "com.jetbrains.pycharm",
         "com.google.android.studio"].compactMap { bundle in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle).map(Editor.init)
        }
    }
}

@MainActor
enum Applications {
    static func choose() -> Editor? {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(filePath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = "Выбрать редактор"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return Editor(url: url)
    }

    static func open(_ folder: URL, using app: URL) async throws {
        if app.path == "/Applications/Codex.app", Bundle(url: app)?.bundleIdentifier == "com.openai.codex" {
            let cli = app.appending(path: "Contents/Resources/codex")
            if FileManager.default.isExecutableFile(atPath: cli.path) {
                try await Task.detached {
                    let process = Process()
                    process.executableURL = cli
                    process.arguments = ["app", folder.path]
                    process.standardInput = FileHandle.nullDevice
                    try process.run()
                    process.waitUntilExit()
                    if process.terminationStatus != 0 { throw CocoaError(.executableLoad) }
                }.value
                return
            }
        }
        _ = try await NSWorkspace.shared.open([folder], withApplicationAt: app,
                                              configuration: NSWorkspace.OpenConfiguration())
    }

    static func confirm(_ plan: LaunchPlan, restart: Bool) -> Bool {
        let alert = NSAlert()
        alert.messageText = restart ? "Перезапустить сервер?" : "Запустить скрипт?"
        alert.informativeText = "Скрипты и настройки проекта могут выполнять произвольный код с вашими правами. Продолжайте, только если доверяете папке и её зависимостям."
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 440, height: 190))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let text = NSTextView(frame: scroll.contentView.bounds)
        text.isEditable = false
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainerInset = NSSize(width: 8, height: 8)
        text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        text.string = plan.preview
        scroll.documentView = text
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Отмена").keyEquivalent = "\r"
        alert.addButton(withTitle: restart ? "Перезапустить" : "Запустить").keyEquivalent = ""
        return alert.runModal() == .alertSecondButtonReturn
    }

    static func report(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "DevDock"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }
}
