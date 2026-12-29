import SwiftUI

struct ProjectCard: View {
    let model: Dashboard
    let project: Project
    let compact: Bool

    private var snapshot: Snapshot? { model.snapshot(for: project.id) }
    private var state: ServerState { model.servers.states[project.id] ?? ServerState() }
    private var scripts: [String] { snapshot?.info?.scripts ?? [] }
    private var stack: [String] { snapshot?.info?.stack ?? [] }
    private var problem: String? { snapshot?.unavailable ?? state.error ?? snapshot?.info?.warning ?? snapshot?.git?.error }

    var body: some View {
        Group {
            if compact {
                HStack(spacing: 14) {
                    title
                    Branch(info: snapshot?.git).frame(width: 161, alignment: .leading)
                    HStack {
                        if state.active || !scripts.isEmpty || state.error != nil { status }
                        else { Text("Нет скриптов").font(.callout).foregroundStyle(.secondary) }
                    }.frame(width: 102, alignment: .leading)
                    EditorButton(model: model, project: project, compact: true)
                    launchControl
                    actions
                }.padding(.horizontal, 6).padding(.vertical, 7)
            } else {
                VStack(spacing: 15) {
                    HStack(alignment: .top, spacing: 8) {
                        title
                        actions.padding(.top, 5)
                    }
                    HStack(spacing: 8) {
                        if let problem {
                            Label(problem, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange).lineLimit(1).help(problem)
                        } else {
                            Branch(info: snapshot?.git)
                        }
                        Spacer(minLength: 0)
                        if state.active || !scripts.isEmpty || state.error != nil { status }
                    }.frame(height: 19).font(.callout)
                    Divider()
                    HStack(spacing: 8) {
                        EditorButton(model: model, project: project)
                        FolderTools(model: model, project: project)
                        Spacer(minLength: 0)
                        launchControl
                    }.controlSize(.large).frame(height: 34)
                }
                .padding(18)
                .modifier(ProjectSurface(interactive: true))
            }
        }
        .contextMenu { ProjectMenu(model: model, project: project) }
    }

    @ViewBuilder private var launchControl: some View {
        if state.active || !scripts.isEmpty {
            RunButton(model: model, project: project, compact: true)
        } else {
            Button { model.detail = project.id } label: {
                Image(systemName: "info").font(.body.weight(.medium)).frame(width: 18, height: 18)
            }.dockGlass(.circle).accessibilityLabel("Подробнее").help("Подробнее")
        }
    }

    private var title: some View {
        Button { model.detail = project.id } label: {
            HStack(spacing: 12) {
                ProjectFolder(stack: stack, size: compact ? 48 : 60)
                VStack(alignment: .leading, spacing: 3) {
                    Text(project.name).font(.system(size: compact ? 14 : 17, weight: .semibold)).truncationMode(.middle)
                    Text(project.shortPath).font(.callout).foregroundStyle(.secondary).truncationMode(.middle)
                    if compact, let problem {
                        Text(problem).foregroundStyle(.orange).font(.caption)
                    } else if !compact || !stack.isEmpty {
                        Text(stack.isEmpty ? (snapshot == nil ? "Проверка…" : "Локальная папка") : stack.joined(separator: " · "))
                            .foregroundStyle(.secondary).font(.callout)
                    }
                }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help(([project.path] + stack).joined(separator: " · "))
    }

    private var status: some View {
        Group {
            if let url = state.url, !state.stopping {
                Button { NSWorkspace.shared.open(url) } label: {
                    HStack(spacing: 5) {
                        ServerBadge(state: state)
                        Image(systemName: "arrow.up.right").font(.caption.weight(.semibold))
                    }.foregroundStyle(.green)
                }.buttonStyle(.plain).help(url.absoluteString).accessibilityLabel("Открыть в браузере")
            } else { ServerBadge(state: state) }
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            StarButton(model: model, project: project)
            Menu { ProjectMenu(model: model, project: project) } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 17)).frame(width: 22, height: 24)
            }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .fixedSize().foregroundStyle(.secondary).accessibilityLabel("Действия с проектом")
        }
    }
}

struct EditorButton: View {
    let model: Dashboard
    let project: Project
    var compact = false

    var body: some View {
        let editor = model.editor(project)
        Button { model.open(project) } label: {
            HStack(spacing: 5) {
                AppIcon(url: editor?.url, fallback: "chevron.left.forwardslash.chevron.right", size: 20)
                if !compact {
                    Text(editor?.name ?? "Редактор").font(.body.weight(.medium)).lineLimit(1)
                }
            }
        }.dockGlass(compact ? .circle : .capsule)
            .help("Открыть в редакторе").accessibilityLabel(editor?.name ?? "Редактор")
            .disabled(model.snapshot(for: project.id)?.unavailable != nil)
    }
}

struct FolderTools: View {
    let model: Dashboard
    let project: Project
    private static let finder = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
    private static let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
    var body: some View {
        HStack(spacing: 6) {
            Button { model.open(project, in: .finder) } label: {
                AppIcon(url: Self.finder, fallback: "folder", size: 21)
            }.help("Показать в Finder").accessibilityLabel("Показать в Finder")
            Button { model.open(project, in: .terminal) } label: {
                AppIcon(url: Self.terminal, fallback: "terminal", size: 21)
            }.help("Открыть Terminal").accessibilityLabel("Открыть Terminal")
        }.dockGlass(.circle)
            .disabled(model.snapshot(for: project.id)?.unavailable != nil)
    }
}

struct StarButton: View {
    let model: Dashboard
    let project: Project
    var body: some View {
        Button { model.update(project) { $0.favorite.toggle() } } label: {
            Image(systemName: project.favorite ? "star.fill" : "star")
                .font(.system(size: 16)).frame(width: 22, height: 24)
                .foregroundStyle(project.favorite ? Color.orange : .secondary)
        }.buttonStyle(.plain)
            .help(project.favorite ? "Убрать из избранного" : "В избранное")
            .accessibilityLabel(project.favorite ? "Убрать из избранного" : "В избранное")
    }
}

struct ProjectMenu: View {
    let model: Dashboard
    let project: Project
    var body: some View {
        let state = model.servers.states[project.id] ?? ServerState()
        let scripts = model.snapshot(for: project.id)?.info?.scripts ?? []
        Button("Подробнее") { model.detail = project.id }
        Button("Открыть в редакторе") { model.open(project) }
        Button("Открыть в Terminal") { model.open(project, in: .terminal) }
        Button("Показать в Finder") { model.open(project, in: .finder) }
        Divider()
        EditorMenu(model: model, project: project)
        ScriptMenu(model: model, project: project)
        if state.active {
            Button("Перезапустить…") { model.launch(project) }.disabled(state.stopping || project.command(in: scripts) == nil)
        }
        Divider()
        Button("Убрать из DevDock…", role: .destructive) { model.remove(project) }.disabled(state.active)
    }
}
struct EditorMenu: View {
    let model: Dashboard
    let project: Project
    var body: some View {
        Menu("Редактор проекта") {
            Picker("Редактор", selection: Binding(get: { project.editor ?? "" }, set: { id in
                model.update(project) { $0.editor = id.isEmpty ? nil : id }
            })) {
                Text("По умолчанию").tag("")
                ForEach(model.editors) { editor in Text(editor.name).tag(editor.id) }
                if let id = project.editor, !model.editors.contains(where: { $0.id == id }) {
                    Text(URL(filePath: id).lastPathComponent).tag(id)
                }
            }.pickerStyle(.inline).labelsHidden()
            Button("Другое приложение…") { model.selectEditor(for: project) }
        }
    }
}

struct ScriptMenu: View {
    let model: Dashboard
    let project: Project
    var body: some View {
        let scripts = model.snapshot(for: project.id)?.info?.scripts ?? []
        if !scripts.isEmpty {
            Menu("Скрипт запуска") {
                ForEach(scripts, id: \.self) { script in
                    Button { model.update(project) { $0.script = script } } label: {
                        if project.command(in: scripts) == script { Label(script, systemImage: "checkmark") }
                        else { Text(script) }
                    }
                }
            }
        }
    }
}

struct Branch: View {
    let info: GitInfo?
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.triangle.branch")
            Text(info?.branch ?? (info?.error == nil ? "Без Git" : "Ошибка Git"))
                .font(.system(.callout, design: .monospaced)).truncationMode(.middle)
            if let count = info?.changes.count, count > 0 {
                Text(String(count)).font(.caption.weight(.semibold)).foregroundStyle(.orange)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(.orange.opacity(0.13), in: Capsule())
                    .help("Изменённых файлов: \(count)")
            } else if info?.branch != nil && info?.error == nil {
                Image(systemName: "checkmark").font(.caption.weight(.medium)).foregroundStyle(.green).help("Нет изменений")
            }
        }.lineLimit(1).foregroundStyle(.secondary).help(info?.error ?? info?.branch ?? "Нет репозитория")
    }
}

struct ServerBadge: View {
    let state: ServerState
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(state.active ? Color.green : state.error != nil ? .orange : .secondary.opacity(0.55)).frame(width: 7, height: 7)
            if state.stopping { Text("Остановка…") }
            else if let port = state.port { Text(":\(String(port))").monospacedDigit() }
            else if state.active { Text("Запущен") }
            else if state.error != nil { Text("Ошибка") }
            else { Text("Остановлен") }
        }.font(.callout.weight(.medium)).foregroundStyle(state.active ? Color.green : .secondary).fixedSize()
    }
}

struct RunButton: View {
    let model: Dashboard
    let project: Project
    var compact = false

    var body: some View {
        let state = model.servers.states[project.id] ?? ServerState()
        let chosen = project.command(in: model.snapshot(for: project.id)?.info?.scripts ?? [])
        let title = state.active ? "Остановить" : chosen == nil ? "Выбрать скрипт" : "Запустить"
        Button {
            if state.active { model.servers.stop(path: project.id) }
            else if chosen == nil { model.detail = project.id }
            else { model.launch(project) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: state.active ? "stop.fill" : chosen == nil ? "list.bullet" : "play.fill")
                    .font(.system(size: 12, weight: .medium)).frame(width: 18, height: 18)
                if !compact { Text(title).fontWeight(.medium) }
            }
        }.dockProminent(compact ? .circle : .capsule).tint(state.active ? .red : .blue)
            .disabled(state.stopping || model.removingAll).fixedSize().accessibilityLabel(title)
            .help(state.active ? title : chosen.map { "Запустить \($0)" } ?? title)
    }
}
