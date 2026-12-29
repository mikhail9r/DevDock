import SwiftUI

struct Workspace: View {
    @Bindable var model: Dashboard
    @AppStorage("sidebarVisible") private var sidebar = true
    @LocalState private var dropping = false

    private var visibility: Binding<NavigationSplitViewVisibility> {
        Binding(get: { sidebar ? .all : .detailOnly }, set: { sidebar = $0 != .detailOnly })
    }

    var body: some View {
        NavigationSplitView(columnVisibility: visibility) {
            Sidebar(model: model)
                .navigationSplitViewColumnWidth(min: 190, ideal: 222, max: 300)
        } detail: {
            Group {
                if let message = model.loadError {
                    ContentUnavailableView("Ошибка библиотеки", systemImage: "exclamationmark.triangle", description: Text(message))
                } else if model.projects.isEmpty {
                    Welcome(model: model).navigationTitle("DevDock")
                } else {
                    ProjectLibrary(model: model)
                }
            }
            .frame(minWidth: 700, maxWidth: .infinity, maxHeight: .infinity)
            .background { WorkspaceBackground() }
        }
        .frame(minWidth: 940, minHeight: 590)
        .dropDestination(for: URL.self) { urls, _ in
            let paths = urls.compactMap { url -> String? in
                guard url.isFileURL else { return nil }
                let folder = url.resolvingSymlinksInPath().standardizedFileURL
                guard let info = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isVolumeKey, .isPackageKey]),
                      info.isDirectory == true, info.isVolume != true, info.isPackage != true,
                      folder.path != "/" else { return nil }
                return folder.path
            }
            guard !paths.isEmpty, model.loadError == nil, !model.removingAll else { return false }
            model.add(paths)
            return true
        } isTargeted: { dropping = $0 }
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: 18).strokeBorder(.blue, lineWidth: 3)
                    .background(.blue.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
                    .padding(6).allowsHitTesting(false)
            }
        }
        .sheet(isPresented: $model.importing, onDismiss: model.cancelImport) { ImportSheet(model: model) }
    }
}

private struct RefreshButton: View {
    let model: Dashboard

    var body: some View {
        Button { model.refresh() } label: { Label("Обновить", systemImage: "arrow.clockwise") }
            .disabled(model.manualRefresh).help("Обновить статусы  ⌘R")
    }
}

private struct ProjectLibrary: View {
    @Bindable var model: Dashboard
    @AppStorage("compactProjects") private var compact = false
    @AppStorage("projectOrder") private var order = "name"

    private var ordered: [Project] {
        let items = model.visible
        if model.section == .recent { return items }
        switch order {
        case "favorites": return items.sorted { $0.favorite && !$1.favorite }
        case "recent": return items.sorted { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }
        default: return items
        }
    }

    var body: some View {
        let items = ordered
        let detail = model.detail.flatMap { path in model.projects.first { $0.id == path } }
        return ZStack {
            collection(items)
                .opacity(detail == nil ? 1 : 0)
                .allowsHitTesting(detail == nil)
                .accessibilityHidden(detail != nil)
            if let detail { ProjectPage(model: model, project: detail).id(detail.id) }
        }
        .navigationTitle(detail?.name ?? model.section.title)
        .navigationSubtitle(detail == nil ? "Проектов: \(items.count)" : "")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                RefreshButton(model: model)
                libraryTools
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Добавить папку…") { model.chooseFolder(scan: false) }
                    Button("Найти проекты…") { model.chooseFolder(scan: true) }
                } label: {
                    Label("Добавить", systemImage: "plus")
                } primaryAction: { model.chooseFolder(scan: false) }
                .help("Добавить проект  ⌘O")
            }
        }
        .searchable(text: Binding(get: { model.query }, set: { text in
            if text != model.query {
                model.detail = nil
                model.query = text
            }
        }), placement: .toolbar, prompt: "Поиск проектов")
        .onSubmit(of: .search) { if let first = items.first { model.detail = first.id } }
    }

    private func collection(_ items: [Project]) -> some View {
        ZStack {
            if compact {
                List(items) { project in
                    ProjectCard(model: model, project: project, compact: true)
                        .listRowBackground(Color.clear)
                }
                .listStyle(.inset).scrollContentBackground(.hidden)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 305), spacing: 18)], spacing: 18) {
                        ForEach(items) { project in
                            ProjectCard(model: model, project: project, compact: false)
                        }
                    }.padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 28)
                }
            }
            if items.isEmpty {
                ContentUnavailableView {
                    Label(model.query.isEmpty ? "Здесь пока пусто" : "Проекты не найдены",
                          systemImage: model.query.isEmpty ? model.section.symbol : "magnifyingglass")
                } actions: {
                    if !model.query.isEmpty { Button("Очистить поиск") { model.query = "" }.dockGlass() }
                    Button("Все проекты") { model.section = .all }.dockGlass()
                }
            }
        }
    }

    @ViewBuilder
    private var libraryTools: some View {
        Picker("Вид", selection: Binding(get: { compact }, set: { value in
            model.detail = nil
            compact = value
        })) {
            Image(systemName: "square.grid.2x2").tag(false).help("Карточки").accessibilityLabel("Карточки")
            Image(systemName: "list.bullet").tag(true).help("Список").accessibilityLabel("Список")
        }.pickerStyle(.segmented).labelsHidden().fixedSize()
        Menu {
            if model.section != .recent {
                Picker("Сортировка", selection: Binding(get: { order }, set: { value in
                    model.detail = nil
                    order = value
                })) {
                    Text("По имени").tag("name")
                    Text("Сначала избранные").tag("favorites")
                    Text("Сначала недавние").tag("recent")
                }.pickerStyle(.inline)
            }
            TechnologyFilters(model: model)
        } label: { Label("Сортировка и фильтры", systemImage: "line.3.horizontal.decrease.circle") }
        .help("Сортировка и фильтры")
    }
}

private struct TechnologyFilters: View {
    let model: Dashboard

    var body: some View {
        Section("Технологии") {
            Button("Все проекты") { model.section = .all }
            ForEach(model.stackCounts.keys.sorted(), id: \.self) { name in
                Button { model.section = .stack(name) } label: {
                    if model.section == .stack(name) { Label(name, systemImage: "checkmark") }
                    else { Text(name) }
                }
            }
        }
    }
}

private enum Destination: Hashable {
    case section(SectionFilter)
    case project(String)
}

private struct Sidebar: View {
    let model: Dashboard
    private var selection: Binding<Destination?> {
        Binding {
            if let path = model.detail { return .project(path) }
            return .section(model.section)
        } set: { value in
            switch value {
            case .section(let section): model.section = section
            case .project(let path): model.detail = path
            case nil: break
            }
        }
    }

    var body: some View {
        List(selection: selection) {
            Section("Библиотека") {
                ForEach([SectionFilter.all, .favorites, .recent, .running, .changed], id: \.self) { section in
                    Label(section.title, systemImage: section.symbol)
                        .badge(model.count(in: section))
                        .tag(Destination.section(section))
                }
            }
            let favorites = model.filtered(.favorites)
            if !favorites.isEmpty {
                Section("Быстрый доступ") {
                    ForEach(favorites) { project in
                        Label {
                            HStack {
                                Text(project.name).lineLimit(1)
                                Spacer()
                                if model.servers.states[project.id]?.active == true {
                                    Circle().fill(.green).frame(width: 7, height: 7).accessibilityLabel("Сервер запущен")
                                }
                            }
                        } icon: { Image(systemName: "folder.fill") }
                        .tag(Destination.project(project.id))
                        .help(project.path)
                        .contextMenu { ProjectMenu(model: model, project: project) }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top, spacing: 0) {
            Button { model.section = .all } label: {
                HStack(spacing: 7) {
                    Image(nsImage: Brand.icon ?? NSApp.applicationIconImage)
                        .resizable().frame(width: 34, height: 34)
                    Text("DevDock").font(.system(size: 18, weight: .semibold)).tracking(-0.45)
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Все проекты  ⌘1").padding(.horizontal, 12).padding(.bottom, 8)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                SettingsLink {
                    Label("Настройки", systemImage: "gearshape")
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8)
                }.dockGlass().controlSize(.large).help("Настройки  ⌘,")
            }.padding(12)
        }
    }
}
