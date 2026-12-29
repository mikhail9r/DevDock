import Foundation

struct Project: Identifiable, Codable, Equatable, Sendable {
    let path: String
    var favorite = false
    var lastUsed: Date?
    var editor: String?
    var script: String?

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var shortPath: String { (path as NSString).abbreviatingWithTildeInPath }

    func command(in scripts: [String]) -> String? {
        if let script { return scripts.contains(script) ? script : nil }
        return scripts.first { ["dev", "start", "serve", "preview"].contains($0) }
    }
}

struct Library {
    let url: URL

    init(url: URL = URL.applicationSupportDirectory.appending(path: "DevDock/projects.json")) {
        self.url = url
    }

    func read() throws -> [Project] {
        do {
            let projects = try JSONDecoder().decode([Project].self, from: Data(contentsOf: url))
            guard Set(projects.map(\.path)).count == projects.count,
                  projects.allSatisfy({ $0.path.hasPrefix("/") }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return projects
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }

    func save(_ projects: [Project]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(projects).write(to: url, options: .atomic)
    }
}

enum SectionFilter: Hashable {
    case all, favorites, recent, running, changed, stack(String)

    var title: String {
        switch self {
        case .all: "Все проекты"
        case .favorites: "Избранное"
        case .recent: "Недавние"
        case .running: "Серверы"
        case .changed: "Изменения"
        case .stack(let name): name
        }
    }

    var symbol: String {
        switch self {
        case .all: "folder"
        case .favorites: "star"
        case .recent: "clock"
        case .running: "server.rack"
        case .changed: "arrow.triangle.branch"
        case .stack: "chevron.left.forwardslash.chevron.right"
        }
    }
}

struct Snapshot: Sendable, Equatable {
    var info: ProjectInfo?
    var git: GitInfo?
    var manager: String? { info?.manager }
    var unavailable: String?

    static func fetch(_ path: String) -> Self {
        do {
            let info = try Discovery.inspect(path: path)
            return Self(info: info, git: Git.status(path: path))
        } catch {
            return Self(unavailable: error.localizedDescription)
        }
    }
}
