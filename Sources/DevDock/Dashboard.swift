import AppKit
import Observation

@MainActor @Observable
private final class ProjectStatus {
    private(set) var hasChanges = false
    private(set) var stack: [String] = []
    var snapshot: Snapshot? {
        didSet {
            hasChanges = snapshot?.git?.changes.isEmpty == false
            stack = snapshot?.info?.stack ?? []
        }
    }
}

@MainActor @Observable
final class Dashboard {
    private let library: Library
    private(set) var projects: [Project] = []
    private var statuses: [String: ProjectStatus] = [:]
    private(set) var loadError: String?
    private(set) var removingAll = false
    @ObservationIgnored private(set) var refreshing = false
    private(set) var manualRefresh = false
    private var refreshAgain = false
    let servers = Servers()
    var editors = Editor.installed()
    var defaultEditor = UserDefaults.standard.string(forKey: "defaultEditor") ?? "" {
        didSet { UserDefaults.standard.set(defaultEditor, forKey: "defaultEditor") }
    }
    var section: SectionFilter = .all {
        didSet {
            detail = nil
            query = ""
        }
    }
    var query = ""
    var detail: String?
    var scanning = false
    var candidates: [String] = []
    var importing = false
    private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var preparing = Set<String>()

    init(library: Library = Library()) {
        self.library = library
        do {
            projects = Self.byName(try library.read())
            statuses = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, ProjectStatus()) })
        } catch {
            loadError = "Не удалось прочитать \(library.url.path). Запись отключена для защиты данных. \(error.localizedDescription)"
        }
    }

    private static func byName(_ items: [Project]) -> [Project] {
        items.map { (name: $0.name, project: $0) }.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.project.path < $1.project.path : order == .orderedAscending
        }.map(\.project)
    }

    func snapshot(for path: String) -> Snapshot? {
        statuses[path]?.snapshot
    }

    var stackCounts: [String: Int] {
        statuses.values.reduce(into: [:]) { counts, status in
            for name in status.stack { counts[name, default: 0] += 1 }
        }
    }

    func count(in filter: SectionFilter) -> Int {
        switch filter {
        case .all: projects.count
        case .favorites: projects.lazy.filter(\.favorite).count
        case .recent: projects.lazy.filter { $0.lastUsed != nil }.count
        case .running: servers.states.values.lazy.filter(\.active).count
        case .changed: statuses.values.lazy.filter(\.hasChanges).count
        case .stack(let name): stackCounts[name] ?? 0
        }
    }

    func filtered(_ filter: SectionFilter) -> [Project] {
        switch filter {
        case .all: projects
        case .favorites: projects.filter(\.favorite)
        case .recent: projects.filter { $0.lastUsed != nil }.sorted { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }
        case .running: projects.filter { servers.states[$0.id]?.active == true }
        case .changed: projects.filter { statuses[$0.id]?.hasChanges == true }
        case .stack(let stack): projects.filter { statuses[$0.id]?.stack.contains(stack) == true }
        }
    }

    var visible: [Project] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let items = filtered(section)
        guard !term.isEmpty else { return items }
        let current = statuses
        return items.filter { project in
            let snapshot = current[project.id]?.snapshot
            return project.path.localizedCaseInsensitiveContains(term)
                || snapshot?.git?.branch?.localizedCaseInsensitiveContains(term) == true
                || snapshot?.info?.stack.contains(where: { $0.localizedCaseInsensitiveContains(term) }) == true
        }
    }

    func refresh(automatic: Bool = false) {
        guard !removingAll, !projects.isEmpty else { return }
        guard !refreshing else {
            if !automatic { refreshAgain = true }
            return
        }
        refreshing = true
        let paths = projects.map(\.path)
        let previous = statuses.compactMapValues(\.snapshot)
        let fetch: @Sendable (String) -> (String, Snapshot)? = { path in
            let updated = Snapshot.fetch(path)
            return previous[path] == updated ? nil : (path, updated)
        }
        Task {
            let indicator = automatic ? nil : Task {
                try await Task.sleep(for: .milliseconds(150))
                try Task.checkCancellation()
                manualRefresh = true
            }
            await withTaskGroup(of: (String, Snapshot)?.self) { group in
                var iterator = paths.makeIterator()
                for _ in 0..<4 {
                    if let path = iterator.next() {
                        group.addTask(priority: .utility) { fetch(path) }
                    }
                }
                var pending: [String: Snapshot] = [:]
                var nextUpdate = ContinuousClock.now + .milliseconds(150)
                for await result in group {
                    if let (path, snapshot) = result { pending[path] = snapshot }
                    if !pending.isEmpty && ContinuousClock.now >= nextUpdate {
                        publish(pending)
                        pending.removeAll(keepingCapacity: true)
                        nextUpdate = .now + .milliseconds(150)
                    }
                    if let next = iterator.next() {
                        group.addTask(priority: .utility) { fetch(next) }
                    }
                }
                publish(pending)
            }
            indicator?.cancel()
            manualRefresh = false
            refreshing = false
            if case .stack(let name) = section, detail == nil, stackCounts[name] == nil { section = .all }
            if refreshAgain {
                refreshAgain = false
                refresh()
            }
        }
    }

    private func publish(_ changes: [String: Snapshot]) {
        for (path, updated) in changes { statuses[path]?.snapshot = updated }
    }

    func chooseFolder(scan: Bool) {
        guard !removingAll, loadError == nil, !importing else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = scan ? "Найти проекты" : "Добавить"
        panel.message = scan ? "Выберите рабочую папку для поиска проектов" : "Выберите папку проекта"
        guard panel.runModal() == .OK, !removingAll, let url = panel.url else { return }
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        guard path != "/" else {
            Applications.report("Выберите отдельную рабочую папку.")
            return
        }
        if !scan {
            add([path])
            return
        }
        scanning = true
        candidates = []
        importing = true
        scanTask = Task {
            let worker = Task.detached(priority: .userInitiated) { try Discovery.scan(root: path) }
            do {
                let paths = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                let known = Set(projects.map(\.path))
                candidates = paths.filter { !known.contains($0) }
                scanning = false
            } catch {
                if !Task.isCancelled {
                    importing = false
                    scanning = false
                    Applications.report(error.localizedDescription)
                }
            }
        }
    }

    func cancelImport() {
        scanTask?.cancel()
        scanTask = nil
        candidates = []
        importing = false
        scanning = false
    }

    func add(_ paths: [String]) {
        guard !removingAll, loadError == nil, !paths.isEmpty else { return }
        var known = Set(projects.map(\.path))
        let new = paths.filter { known.insert($0).inserted }.map { Project(path: $0) }
        if !new.isEmpty {
            guard save(Self.byName(projects + new)) else { return }
            for project in new { statuses[project.id] = ProjectStatus() }
        }
        section = .all
        if new.isEmpty { detail = paths.first }
        refresh()
    }

    func remove(_ project: Project) {
        guard !removingAll, servers.states[project.id]?.active != true else { return }
        let alert = NSAlert()
        alert.messageText = "Убрать «\(project.name)» из DevDock?"
        alert.informativeText = "Папка и все файлы останутся на диске."
        alert.addButton(withTitle: "Отмена")
        alert.addButton(withTitle: "Убрать")
        if alert.runModal() == .alertSecondButtonReturn {
            guard save(projects.filter { $0.id != project.id }) else { return }
            statuses[project.id] = nil
            servers.forget(path: project.id)
            detail = nil
            if case .stack(let name) = section, stackCounts[name] == nil { section = .all }
        }
    }

    func removeAllConfirmed() async throws {
        struct RemovalError: LocalizedError {
            let errorDescription: String?
        }

        if let loadError { throw RemovalError(errorDescription: loadError) }
        guard !removingAll else { throw RemovalError(errorDescription: "Очистка библиотеки уже выполняется.") }
        try Task.checkCancellation()
        removingAll = true
        defer { removingAll = false }
        cancelImport()
        candidates = []

        let paths = Array(servers.states.keys)
        for path in paths { servers.stop(path: path) }
        let deadline = ContinuousClock.now + .seconds(6)
        while servers.states.values.contains(where: \.active) {
            guard ContinuousClock.now < deadline else {
                throw RemovalError(errorDescription: "Не все серверы удалось остановить. Список проектов сохранён.")
            }
            try await Task.sleep(for: .milliseconds(75))
        }

        try Task.checkCancellation()
        try library.save([])
        projects = []
        statuses = [:]
        section = .all
        for path in paths { servers.forget(path: path) }
    }

    @discardableResult private func save(_ items: [Project]) -> Bool {
        guard !removingAll, loadError == nil else { return false }
        do {
            try library.save(items)
            projects = items
            return true
        } catch {
            Applications.report(error.localizedDescription)
            return false
        }
    }

    func update(_ project: Project, change: (inout Project) -> Void) {
        guard !removingAll, let index = projects.firstIndex(where: { $0.id == project.id }) else { return }
        var copy = projects
        change(&copy[index])
        save(copy)
    }

    func editor(_ project: Project) -> Editor? {
        let id = project.editor ?? defaultEditor
        if id.isEmpty { return editors.first }
        return Editor(url: URL(filePath: id))
    }

    @discardableResult func selectEditor(for project: Project? = nil) -> URL? {
        guard let editor = Applications.choose() else { return nil }
        if !editors.contains(editor) { editors.append(editor) }
        if let project { update(project) { $0.editor = editor.id } }
        else { defaultEditor = editor.id }
        return editor.url
    }

    enum Destination { case editor, finder, terminal }

    func open(_ project: Project, in target: Destination = .editor) {
        let folder = URL(filePath: project.path, directoryHint: .isDirectory)
        let application: URL? = switch target {
        case .finder: NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
        case .terminal: NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
        case .editor: editor(project)?.url
        }
        Task {
            let (available, installed) = await Task.detached(priority: .userInitiated) {
                var directory: ObjCBool = false
                let fm = FileManager.default
                let valid = fm.fileExists(atPath: project.path, isDirectory: &directory)
                    && directory.boolValue && fm.isReadableFile(atPath: project.path)
                return (valid, application.map { fm.fileExists(atPath: $0.path) } ?? false)
            }.value
            guard !removingAll, projects.contains(where: { $0.id == project.id }) else { return }
            guard available else {
                Applications.report("Папка недоступна: \(project.path)")
                refresh()
                return
            }
            let app: URL
            if installed, let application {
                app = application
            } else if target == .editor {
                guard let choice = selectEditor(for: project) else { return }
                app = choice
            } else {
                Applications.report(target == .terminal ? "Terminal не найден." : "Finder не найден.")
                return
            }
            do {
                try await Applications.open(folder, using: app)
                update(project) { $0.lastUsed = Date() }
            } catch { Applications.report(error.localizedDescription) }
        }
    }

    func launch(_ project: Project) {
        guard !removingAll else { return }
        guard let script = project.command(in: snapshot(for: project.id)?.info?.scripts ?? []) else {
            Applications.report("Выберите доступный скрипт в карточке проекта.")
            return
        }
        guard preparing.insert(project.id).inserted else { return }
        Task {
            defer { preparing.remove(project.id) }
            do {
                let plan = try await Task.detached(priority: .userInitiated) { [servers] in
                    try servers.prepare(path: project.path, script: script)
                }.value
                guard !removingAll, projects.contains(where: { $0.id == project.id && $0.script == project.script }),
                      Applications.confirm(plan, restart: servers.states[project.id]?.active == true),
                      !removingAll, projects.contains(where: { $0.id == project.id }) else { return }
                try servers.start(plan)
                update(project) { $0.lastUsed = Date() }
            } catch {
                Applications.report(error.localizedDescription)
                refresh()
            }
        }
    }
}
