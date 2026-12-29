import SwiftUI

struct ImportSheet: View {
    let model: Dashboard
    @LocalState private var selected = Set<String>()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Импорт проектов").font(.title.weight(.semibold))
                Spacer()
                if !model.candidates.isEmpty {
                    let all = selected.count == model.candidates.count
                    Button(all ? "Снять выбор" : "Выбрать все") {
                        selected = all ? [] : Set(model.candidates)
                    }.dockGlass()
                }
            }

            if model.scanning {
                ProgressView("Поиск проектов…").controlSize(.small).frame(height: 130)
            } else if model.candidates.isEmpty {
                Text("В выбранной папке нет новых проектов.").foregroundStyle(.secondary).frame(height: 110)
            } else {
                List(model.candidates, id: \.self) { path in
                    let checked = selected.contains(path)
                    Button {
                        if checked { selected.remove(path) } else { selected.insert(path) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                .font(.title2).foregroundStyle(checked ? Color.accentColor : .secondary)
                                .accessibilityHidden(true)
                            ProjectFolder(stack: [], size: 36).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text((path as NSString).lastPathComponent).fontWeight(.medium)
                                Text((path as NSString).abbreviatingWithTildeInPath)
                                    .font(.callout).foregroundStyle(.secondary)
                            }.lineLimit(1).truncationMode(.middle)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 6).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(path)
                        .accessibilityAddTraits(checked ? .isSelected : [])
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .frame(height: min(340, 16 + CGFloat(model.candidates.count) * 56))
                .background(Color(nsColor: .controlColor).opacity(0.42))
                .clipShape(.rect(cornerRadius: 22))
                .padding(.vertical, 18)
            }

            HStack {
                Spacer()
                Button("Отмена") { model.cancelImport() }
                    .dockGlass().keyboardShortcut(.cancelAction)
                Button("Добавить (\(selected.count))") {
                    model.add(model.candidates.filter { selected.contains($0) })
                    model.cancelImport()
                }
                .dockProminent()
                .keyboardShortcut(.defaultAction)
                .disabled(selected.isEmpty || model.scanning || model.removingAll)
            }
        }
        .controlSize(.large).padding(24)
        .frame(width: 566)
        .presentationBackground(.regularMaterial)
        .presentationCornerRadius(30)
        .onChange(of: model.candidates, initial: true) { selected = Set(model.candidates) }
    }
}

struct Preferences: View {
    @Bindable var model: Dashboard
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppTheme.key) private var theme: AppTheme = .system
    @LocalState private var confirmRemoval = false
    @LocalState private var failure: String?

    private var message: String {
        let active = model.filtered(.running).count
        let servers = active == 0 ? "" : "DevDock остановит запущенные им серверы (\(active)).\n\n"
        return "\(servers)Из библиотеки исчезнут все проекты (\(model.projects.count)), включая избранные, и их настройки. Папки и файлы останутся на диске."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                Text("Настройки").font(.title.weight(.semibold))
                Spacer()
                Button("Готово") { dismiss() }
                    .dockProminent().controlSize(.large).keyboardShortcut(.defaultAction)
            }
            VStack(alignment: .leading, spacing: 14) {
                Text("Оформление").font(.headline)
                HStack(spacing: 18) {
                    appearance("Системная", mode: .system)
                    appearance("Светлая", mode: .light)
                    appearance("Тёмная", mode: .dark)
                }
            }
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.title3.weight(.medium)).frame(width: 26).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Редактор по умолчанию").fontWeight(.medium)
                        Text("Можно изменить в меню проекта.").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    editorMenu
                }.padding(.vertical, 16)
                Divider().padding(.leading, 38)
                HStack(spacing: 12) {
                    Image(systemName: "folder").font(.title3.weight(.medium))
                        .frame(width: 26).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("Библиотека").fontWeight(.medium)
                            Text("\(model.projects.count)").foregroundStyle(.secondary).monospacedDigit()
                        }
                        Text("Папки и файлы останутся на диске.").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if model.removingAll { ProgressView().controlSize(.small) }
                    Button(role: .destructive) { confirmRemoval = true } label: {
                        Label("Удалить все проекты…", systemImage: "trash").foregroundStyle(.red)
                    }
                    .dockGlass().controlSize(.large).fixedSize()
                    .disabled(model.projects.isEmpty || model.loadError != nil)
                }.padding(.vertical, 16)
                if let failure {
                    Text(failure).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 16)
                }
            }
            .padding(.horizontal, 16)
            .background(Color(nsColor: .controlColor).opacity(0.42), in: .rect(cornerRadius: 22))
        }
        .padding(24)
        .frame(width: 566)
        .background(.regularMaterial)
        .onExitCommand { if !model.removingAll && !confirmRemoval { dismiss() } }
        .disabled(model.removingAll)
        .interactiveDismissDisabled(model.removingAll)
        .alert("Вы точно хотите удалить все проекты из DevDock?", isPresented: $confirmRemoval) {
            Button("Отмена", role: .cancel) {}.keyboardShortcut(.defaultAction)
            Button("Удалить все проекты", role: .destructive) {
                failure = nil
                Task {
                    do {
                        try await model.removeAllConfirmed()
                        dismiss()
                    } catch { failure = error.localizedDescription }
                }
            }
        } message: { Text(message) }
    }

    private var editorMenu: some View {
        let selected = model.defaultEditor.isEmpty ? nil : Editor(url: URL(fileURLWithPath: model.defaultEditor))
        return Menu {
            Picker("Редактор", selection: $model.defaultEditor) {
                Text("Автоматически").tag("")
                ForEach(model.editors) { editor in Text(editor.name).tag(editor.id) }
                if let selected, !model.editors.contains(where: { $0.id == selected.id }) {
                    Text(selected.name).tag(selected.id)
                }
            }.pickerStyle(.inline).labelsHidden()
            Divider()
            Button("Другое приложение…") { model.selectEditor() }
        } label: {
            HStack(spacing: 5) {
                if let selected { AppIcon(url: selected.url, fallback: "app") }
                Text(selected?.name ?? "Автоматически").lineLimit(1).truncationMode(.middle)
            }
        }
        .dockMenu()
        .frame(maxWidth: 202, alignment: .trailing)
        .accessibilityLabel("Редактор по умолчанию")
        .accessibilityValue(selected?.name ?? "Автоматически")
        .help(selected?.name ?? "Первый доступный редактор")
    }

    private func appearance(_ title: String, mode: AppTheme) -> some View {
        let selected = theme == mode
        return Button {
            guard theme != mode else { return }
            theme = mode
            mode.apply()
        } label: {
            VStack(spacing: 10) {
                ZStack {
                    desktop(dark: mode == .dark)
                    if mode == .system {
                        desktop(dark: true).mask { HStack(spacing: 0) { Color.clear; Color.black } }
                    }
                }
                .frame(height: 86)
                .clipShape(.rect(cornerRadius: 15))
                .overlay {
                    RoundedRectangle(cornerRadius: 15).inset(by: -5)
                        .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2.5)
                }
                HStack(spacing: 5) {
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                    Text(title).fontWeight(selected ? .semibold : .regular)
                }
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func desktop(dark: Bool) -> some View {
        ZStack {
            LinearGradient(colors: dark ? [Color(red: 0.02, green: 0.07, blue: 0.19), .blue] : [.cyan, .blue],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Ellipse().fill(.white.opacity(dark ? 0.08 : 0.26))
                .rotationEffect(.degrees(-28)).offset(x: -32, y: -27)
            Ellipse().fill(.blue.opacity(0.54)).rotationEffect(.degrees(-24)).offset(x: 35, y: 38)
            HStack(spacing: 0) {
                VStack(spacing: 5) {
                    HStack(spacing: 3) {
                        ForEach([Color.red, .yellow, .green], id: \.self) { color in
                            Circle().fill(color).frame(width: 4, height: 4)
                        }
                    }
                    Capsule().fill(.blue.opacity(0.65)).frame(width: 24, height: 5)
                    Spacer(minLength: 0)
                }.padding(.top, 6).frame(width: 33)
                VStack(alignment: .leading, spacing: 5) {
                    Capsule().frame(width: 27, height: 4)
                    Capsule().frame(height: 3).opacity(0.45)
                    Capsule().frame(height: 3).opacity(0.45)
                }
                .foregroundStyle(dark ? .white.opacity(0.4) : .black.opacity(0.25))
                .padding(9).frame(maxHeight: .infinity, alignment: .top)
                .background(dark ? Color(white: 0.17) : .white)
            }
            .frame(width: 104, height: 57)
            .background(dark ? .black.opacity(0.56) : .white.opacity(0.72))
            .clipShape(.rect(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.3)))
            .shadow(color: .black.opacity(0.18), radius: 5, y: 3)
        }.accessibilityHidden(true)
    }
}
