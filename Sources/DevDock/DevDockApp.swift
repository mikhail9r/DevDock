import SwiftUI

enum AppTheme: String {
    case system, light, dark

    static let key = "appearance"

    @MainActor func apply() {
        let name: NSAppearance.Name? = switch self {
        case .system: nil
        case .light: .aqua
        case .dark: .darkAqua
        }
        guard NSApp.appearance?.name != name else { return }
        NSApp.appearance = name.flatMap { NSAppearance(named: $0) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = Dashboard()

    func applicationWillFinishLaunching(_ notification: Notification) {
        let stored = UserDefaults.standard.string(forKey: AppTheme.key)
        (stored.flatMap(AppTheme.init(rawValue:)) ?? .system).apply()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let icon = Brand.icon { NSApp.applicationIconImage = icon }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        model.servers.shutdown()
    }
}

@main
struct DevDockApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("DevDock", id: "main") {
            Workspace(model: delegate.model)
                .task {
                    while !Task.isCancelled {
                        delegate.model.refresh(automatic: true)
                        try? await Task.sleep(for: .seconds(20), tolerance: .seconds(2))
                    }
                }
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1140, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Добавить проект…") { delegate.model.chooseFolder(scan: false) }
                    .keyboardShortcut("o")
                Button("Найти проекты…") { delegate.model.chooseFolder(scan: true) }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                Button("Обновить статус") { delegate.model.refresh() }.keyboardShortcut("r")
            }
            SidebarCommands()
            ProjectCommands(model: delegate.model)
        }
        Settings {
            Preferences(model: delegate.model)
        }
        MenuBarExtra {
            QuickMenu(model: delegate.model)
        } label: {
            Image(nsImage: Brand.menu).accessibilityLabel("DevDock")
        }
    }
}

struct ProjectCommands: Commands {
    let model: Dashboard

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            SettingsLink { Text("Настройки…") }.keyboardShortcut(",")
        }
        CommandGroup(after: .sidebar) {
            ForEach(Array([SectionFilter.all, .favorites, .recent, .running, .changed].enumerated()), id: \.offset) { index, section in
                Button(section.title) { model.section = section }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
            }
        }
        CommandMenu("Проект") {
            if let project = model.projects.first(where: { $0.id == model.detail }) {
                Button("Открыть в редакторе") { model.open(project) }.keyboardShortcut(.return)
                Button("Открыть в Terminal") { model.open(project, in: .terminal) }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                Button("Показать в Finder") { model.open(project, in: .finder) }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                Divider()
                let state = model.servers.states[project.id]
                Button(state?.active == true ? "Остановить" : "Запустить…") {
                    if state?.active == true { model.servers.stop(path: project.id) }
                    else { model.launch(project) }
                }.keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(state?.stopping == true || (state?.active != true && project.command(in: model.snapshot(for: project.id)?.info?.scripts ?? []) == nil))
            } else {
                Text("Выберите проект")
            }
        }
    }
}

struct QuickMenu: View {
    let model: Dashboard
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Открыть DevDock") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Divider()
        let active = model.filtered(.running)
        let favorites = model.filtered(.favorites)
        if !active.isEmpty {
            Section("Серверы") {
                ForEach(active) { project in
                    let state = model.servers.states[project.id] ?? ServerState()
                    Menu(project.name + (state.url?.port.map { "  :\($0)" } ?? "")) {
                        actions(project, state)
                    }
                }
            }
        }
        Section("Избранное") {
            if favorites.isEmpty { Text("Нет избранных проектов") }
            ForEach(favorites) { project in
                Menu(project.name) { actions(project, model.servers.states[project.id] ?? ServerState()) }
            }
        }
        Divider()
        Button("Завершить DevDock") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    @ViewBuilder private func actions(_ project: Project, _ state: ServerState) -> some View {
        Text(project.shortPath)
        Button("Открыть в редакторе") { model.open(project) }
        Button("Показать в Finder") { model.open(project, in: .finder) }
        if state.active {
            if let url = state.url {
                Button("Открыть в браузере") { NSWorkspace.shared.open(url) }
            }
            Button("Остановить") { model.servers.stop(path: project.id) }.disabled(state.stopping)
        } else if let script = project.command(in: model.snapshot(for: project.id)?.info?.scripts ?? []) {
            Button("Запустить \(script)…") {
                NSApp.activate(ignoringOtherApps: true)
                model.launch(project)
            }
        }
    }
}
