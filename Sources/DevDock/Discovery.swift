import Foundation

struct ProjectInfo: Sendable, Equatable {
    var stack: [String] = []
    var scripts: [String] = []
    var manager: String?
    var warning: String?
}

enum Discovery {
    private static let ignored = Set([
        "node_modules", "vendor", "pods", "dist", "build", "target", "deriveddata",
        "venv", "__pycache__", "library", "bower_components", "coverage", "carthage"
    ])

    private static let markers = [
        ("Swift", ["Package.swift"]),
        ("Rust", ["Cargo.toml"]),
        ("Go", ["go.mod", "go.work"]),
        ("Ruby", ["Gemfile"]),
        ("PHP", ["composer.json"]),
        ("Kotlin", ["build.gradle.kts", "settings.gradle.kts"]),
        ("Java", ["pom.xml", "build.gradle", "settings.gradle"]),
        ("C++", ["CMakeLists.txt"]),
        ("Dart", ["pubspec.yaml"]),
        ("Docker", ["Dockerfile", "docker-compose.yml", "docker-compose.yaml", "compose.yml", "compose.yaml"])
    ]
    private static let python = ["pyproject.toml", "requirements.txt", "setup.py", "setup.cfg", "Pipfile"]
    private static let projectFiles = Set(markers.flatMap(\.1) + python + [".git", "package.json", "tsconfig.json"])
    private static let extensions = [".xcodeproj", ".xcworkspace", ".csproj", ".sln"]

    private struct DiscoveryError: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    static func scan(root: String) throws -> [String] {
        let directory = URL(fileURLWithPath: root, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
        let attributes = try directory.resourceValues(forKeys: [.isDirectoryKey, .isVolumeKey])
        guard attributes.isDirectory == true, attributes.isVolume != true, directory.path != "/",
              !directory.pathComponents.contains(where: { $0.lowercased() == "node_modules" || $0.hasPrefix(".") }),
              !["/System", "/Library", "/Volumes", "/Applications", "/Users", "/private"].contains(directory.path)
        else { throw DiscoveryError("Выберите рабочую папку внутри диска, вне системных и скрытых каталогов.") }

        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isHiddenKey, .isPackageKey, .isVolumeKey]
        var pending = [directory]
        var results: [String] = []
        while let folder = pending.popLast() {
            try Task.checkCancellation()
            let items: [URL]
            do {
                items = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))
            } catch {
                if folder == directory { throw DiscoveryError("Не удалось прочитать выбранную папку.") }
                continue
            }
            var isProject = false
            for item in items {
                try Task.checkCancellation()
                let name = item.lastPathComponent
                let projectFile = projectFiles.contains(name) || extensions.contains(where: name.hasSuffix)
                if !projectFile && (name.hasPrefix(".") || ignored.contains(name.lowercased())) { continue }
                guard let info = try? item.resourceValues(forKeys: keys), info.isSymbolicLink != true else { continue }
                let bundle = name.hasSuffix(".xcodeproj") || name.hasSuffix(".xcworkspace")
                if projectFile && (info.isRegularFile == true || (info.isDirectory == true && (name == ".git" || bundle))) {
                    isProject = true
                }
                if info.isDirectory == true, !projectFile, info.isHidden != true, info.isPackage != true, info.isVolume != true {
                    pending.append(item)
                }
            }
            if isProject { results.append(folder.resolvingSymlinksInPath().path) }
        }
        return results.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static func inspect(path: String) throws -> ProjectInfo {
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else {
            throw DiscoveryError("Папка недоступна. Проверьте путь и права доступа.")
        }
        let files = Set(names)
        var info = ProjectInfo()
        var warnings: [String] = []
        var typescript = files.contains("tsconfig.json")
        if files.contains("package.json") {
            do {
                let data = try config(directory.appendingPathComponent("package.json"))
                guard let package = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw DiscoveryError("Некорректный формат package.json.")
                }
                var dependencies = Set<String>()
                for key in ["dependencies", "devDependencies", "peerDependencies", "optionalDependencies"] {
                    if let values = package[key] as? [String: Any] { dependencies.formUnion(values.keys) }
                }
                let frameworks = [
                    ("next", "Next.js"), ("nuxt", "Nuxt"), ("astro", "Astro"), ("@angular/core", "Angular"),
                    ("svelte", "Svelte"), ("react", "React"), ("vue", "Vue"), ("electron", "Electron"),
                    ("@nestjs/core", "NestJS"), ("express", "Express"), ("vite", "Vite"), ("tailwindcss", "Tailwind")
                ]
                for (module, label) in frameworks where dependencies.contains(module) { info.stack.append(label) }
                typescript = typescript || dependencies.contains("typescript")
                if let scripts = package["scripts"] as? [String: Any] {
                    let priority = ["dev", "start", "serve", "preview"]
                    info.scripts = scripts.keys.filter { name in
                        guard Servers.validScript(name), let script = scripts[name] as? String else { return false }
                        return !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !script.contains("\0")
                    }.sorted {
                        (priority.firstIndex(of: $0) ?? priority.count, $0) < (priority.firstIndex(of: $1) ?? priority.count, $1)
                    }
                    if !info.scripts.isEmpty {
                        info.manager = Servers.detectManager(path: path, package: package)
                    }
                    if info.scripts.count < scripts.count { warnings.append("Пропущены некорректные скрипты package.json.") }
                } else if package["scripts"] != nil {
                    warnings.append("Некорректный раздел scripts в package.json.")
                }
            } catch {
                warnings.append("Не удалось прочитать package.json. Проверьте JSON и размер файла (до 2 МБ).")
            }
            info.stack.append(typescript ? "TypeScript" : "JavaScript")
            info.stack.append("Node.js")
        } else if typescript {
            info.stack.append("TypeScript")
        }
        if !files.isDisjoint(with: python) {
            for name in ["pyproject.toml", "requirements.txt", "Pipfile"] where files.contains(name) {
                guard let data = try? config(directory.appendingPathComponent(name)) else {
                    warnings.append("Не удалось прочитать \(name).")
                    continue
                }
                let content = String(decoding: data, as: UTF8.self)
                    .replacingOccurrences(of: "#[^\n]*", with: "", options: .regularExpression)
                    .lowercased()
                for framework in ["FastAPI", "Django", "Flask"] where !info.stack.contains(framework) {
                    let dependency = #"(?m)(?:^[ \t]*['"]?|[\[,]\s*['"])\#(framework.lowercased())(?=[\s\['"=<>!~@]|$)"#
                    if content.range(of: dependency, options: .regularExpression) != nil {
                        info.stack.append(framework)
                    }
                }
            }
            info.stack.append("Python")
        }
        if names.contains(where: { $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") }) {
            info.stack.append("Xcode")
        }
        if names.contains(where: { $0.hasSuffix(".csproj") || $0.hasSuffix(".sln") }) {
            info.stack.append("C#")
        }
        for (stack, configs) in markers where !files.isDisjoint(with: configs) { info.stack.append(stack) }
        if !warnings.isEmpty { info.warning = warnings.joined(separator: " ") }
        return info
    }

    static func config(_ url: URL) throws -> Data {
        let limit = 2 * 1_024 * 1_024
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var attributes = stat()
        guard fstat(fd, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFREG,
              attributes.st_size <= limit else { throw CocoaError(.fileReadUnknown) }
        let data = try file.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw CocoaError(.fileReadTooLarge) }
        return data
    }
}
