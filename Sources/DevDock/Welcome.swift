import SwiftUI

struct Welcome: View {
    let model: Dashboard
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @LocalState private var entered = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            Image(nsImage: Brand.icon ?? NSApp.applicationIconImage)
                .resizable().frame(width: 142, height: 142)
                .overlay(alignment: .bottomTrailing) {
                    Button { model.chooseFolder(scan: false) } label: {
                        Image(systemName: "plus").font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.blue).frame(width: 26, height: 26)
                    }.dockGlass(.circle).controlSize(.extraLarge)
                        .accessibilityLabel("Добавить папку").help("Добавить папку")
                }
                .scaleEffect(entered || reduceMotion ? 1 : 0.96)
                .opacity(entered ? 1 : 0)
                .onAppear {
                    withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.2)) { entered = true }
                }
            Text("Добро пожаловать в DevDock")
                .font(.system(size: 30, weight: .bold)).tracking(-0.7).padding(.top, 22)
            Text("Перетащите папки сюда или найдите проекты\nв рабочем каталоге на этом Mac.")
                .multilineTextAlignment(.center).font(.system(size: 15)).foregroundStyle(.secondary)
                .lineSpacing(3).padding(.top, 10)
            HStack(spacing: 12) {
                Button { model.chooseFolder(scan: false) } label: {
                    Label("Добавить папку", systemImage: "folder.badge.plus")
                        .padding(.horizontal, 6)
                }.dockProminent().help("Добавить папку  ⌘O")
                Button { model.chooseFolder(scan: true) } label: {
                    Label("Найти проекты", systemImage: "magnifyingglass")
                        .padding(.horizontal, 6)
                }.dockGlass().help("Найти проекты  ⇧⌘O")
            }.font(.body.weight(.medium)).controlSize(.large).padding(.top, 28)
            Spacer()
            Spacer().frame(height: 52)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
