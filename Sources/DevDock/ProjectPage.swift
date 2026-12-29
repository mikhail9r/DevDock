import SwiftUI

struct ProjectPage: View {
    let model: Dashboard
    let project: Project
    @LocalState private var expanded = false

    private var snapshot: Snapshot? { model.snapshot(for: project.id) }
    private var state: ServerState { model.servers.states[project.id] ?? ServerState() }
    private var scripts: [String] { snapshot?.info?.scripts ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    Button { model.detail = nil } label: {
                        Label("Назад", systemImage: "chevron.backward")
                            .labelStyle(.iconOnly).frame(width: 18, height: 18)
                    }
                    .dockGlass(.circle).keyboardShortcut("[").help("Назад  ⌘[")
                    ProjectFolder(stack: snapshot?.info?.stack ?? [], size: 72)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(project.name).font(.title.bold()).lineLimit(1).truncationMode(.middle)
                        Text(project.shortPath).textSelection(.enabled).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                        if let stack = snapshot?.info?.stack, !stack.isEmpty {
                            Text(stack.joined(separator: " · ")).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    StarButton(model: model, project: project)
                    EditorButton(model: model, project: project)
                    FolderTools(model: model, project: project)
                    Menu { ProjectMenu(model: model, project: project) } label: {
                        Image(systemName: "ellipsis").frame(width: 18, height: 18)
                    }
                    .menuStyle(.button).menuIndicator(.hidden).dockGlass(.circle)
                    .help("Действия с проектом").accessibilityLabel("Действия с проектом")
                }.controlSize(.large)
                if let issue = snapshot?.unavailable ?? snapshot?.info?.warning {
                    Label(issue, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                git
                server
                if !scripts.isEmpty || state.active || !state.log.isEmpty { ServerConsole(state: state) }
            }.padding(.horizontal, 28).padding(.top, 14).padding(.bottom, 28)
        }
        .onExitCommand { model.detail = nil }
    }

    private var git: some View {
        let git = snapshot?.git
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                Text("Git").font(.headline)
                Branch(info: git)
                Spacer()
                if let changes = git?.changes, !changes.isEmpty {
                    Button { expanded.toggle() } label: {
                        Label(expanded ? "Скрыть файлы" : "Изменённые файлы", systemImage: expanded ? "chevron.up" : "chevron.down")
                    }.dockGlass()
                }
            }
            if let error = git?.error { Text(error).foregroundStyle(.orange) }
            if let commit = git?.commit {
                Text(commit).font(.system(.callout, design: .monospaced)).textSelection(.enabled).foregroundStyle(.secondary)
            }
            if expanded, let changes = git?.changes, !changes.isEmpty {
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(changes.indices, id: \.self) { i in Text(changes[i]).textSelection(.enabled) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: min(164, CGFloat(changes.count * 22))).font(.system(.callout, design: .monospaced))
            }
        }.padding(20).modifier(ProjectSurface())
    }

    private var server: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 12) {
                Label("Сервер", systemImage: "server.rack").font(.headline)
                if !scripts.isEmpty || state.active || state.error != nil { ServerBadge(state: state) }
                if let start = state.started {
                    Text(start, style: .timer).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                }
                Spacer()
                if let url = state.url {
                    Button { NSWorkspace.shared.open(url) } label: {
                        Label("Открыть в браузере", systemImage: "safari")
                    }.dockGlass().help(url.absoluteString)
                }
            }
            if !scripts.isEmpty || state.active {
                HStack(spacing: 10) {
                    Text("\(snapshot?.manager ?? state.manager ?? "") run").font(.system(.body, design: .monospaced))
                    let command = project.command(in: scripts)
                    Menu {
                        Picker("Скрипт", selection: Binding(get: { command ?? "" }, set: { choice in
                            guard scripts.contains(choice) else { return }
                            model.update(project) { $0.script = choice }
                        })) {
                            if command == nil { Text("Выберите скрипт").tag("").disabled(true) }
                            ForEach(scripts, id: \.self) { Text($0).tag($0) }
                        }.labelsHidden().pickerStyle(.inline)
                    } label: {
                        Text(command ?? "Выберите скрипт").lineLimit(1).truncationMode(.middle)
                    }.dockMenu().frame(maxWidth: 200, alignment: .leading).disabled(scripts.isEmpty)
                        .accessibilityLabel("Скрипт").accessibilityValue(command ?? "Не выбран")
                        .help(command ?? "Выберите скрипт")
                    Spacer()
                    if state.active {
                        Button { model.launch(project) } label: { Label("Перезапустить", systemImage: "arrow.clockwise") }
                            .dockGlass().disabled(state.stopping || project.command(in: scripts) == nil)
                    }
                    RunButton(model: model, project: project)
                        .disabled(!state.active && project.command(in: scripts) == nil)
                }.controlSize(.large)
            } else {
                Text(snapshot == nil ? "Проверка скриптов…" : "Нет доступных скриптов package.json.").foregroundStyle(.secondary)
            }
            if let error = state.error {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        }.padding(20).modifier(ProjectSurface())
    }

}

private struct ServerConsole: View {
    let state: ServerState
    @LocalState private var follow = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Label("Журнал", systemImage: "terminal").font(.headline)
                if let script = state.script { Text(script).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary) }
                Spacer()
                Toggle("Автопрокрутка", isOn: $follow).toggleStyle(.switch).controlSize(.small)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(state.log, forType: .string)
                } label: { Label("Скопировать журнал", systemImage: "doc.on.doc") }
                    .labelStyle(.iconOnly).dockGlass(.circle)
                    .disabled(state.log.isEmpty).help("Скопировать журнал")
            }.padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    Text(state.log.isEmpty ? "После запуска здесь появится вывод сервера." : state.log)
                        .font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        .foregroundStyle(state.log.isEmpty ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(18)
                    Color.clear.frame(height: 1).id("end")
                }
                .frame(height: 230)
                .background(.primary.opacity(0.03))
                .onChange(of: state.log, initial: true) { if follow { reader.scrollTo("end") } }
                .onChange(of: follow) { if follow { reader.scrollTo("end") } }
            }
        }.clipShape(RoundedRectangle(cornerRadius: 20)).modifier(ProjectSurface())
    }
}
