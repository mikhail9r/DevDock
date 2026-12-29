import Foundation

struct GitInfo: Sendable, Equatable {
    var branch: String?
    var changes: [String] = []
    var commit: String?
    var error: String?
}

enum Git {
    static let executable = [
        "/Library/Developer/CommandLineTools/usr/bin/git",
        "/Applications/Xcode.app/Contents/Developer/usr/bin/git",
        "/opt/homebrew/bin/git", "/usr/local/bin/git"
    ].first(where: FileManager.default.isExecutableFile)

    static func status(path: String) -> GitInfo {
        let directory = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
        var parent = directory
        while !FileManager.default.fileExists(atPath: parent.appendingPathComponent(".git").path) {
            guard parent.pathComponents.count > 1 else { return GitInfo() }
            parent.deleteLastPathComponent()
        }
        guard let executable else { return GitInfo(error: "Git не найден. Установите Command Line Tools или Git.") }
        var options = [
            "--no-pager", "--no-optional-locks", "--work-tree=\(parent.path)",
            "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null",
            "-c", "maintenance.auto=false", "-c", "gc.auto=0", "-c", "color.ui=false"
        ]
        do {
            let filters = try run(executable, directory, options + [
                "config", "--includes", "--name-only", "-z", "--get-regexp", #"^filter\..*\.(clean|process|smudge)$"#
            ], allowNoMatch: true)
            for key in filters.split(separator: "\0") {
                guard !key.contains("="), !key.contains("\u{FFFD}"), let dot = key.lastIndex(of: ".") else {
                    return GitInfo(error: "Не удалось безопасно отключить фильтры Git.")
                }
                options += ["-c", "\(key)=", "-c", "\(key[..<dot]).required=false"]
            }

            let result = try run(executable, directory, options + [
                "status", "--porcelain=v2", "--branch", "-z", "--no-ahead-behind",
                "--untracked-files=all", "--ignore-submodules=all", "--", "."
            ])
            let prefix = directory.pathComponents.dropFirst(parent.pathComponents.count).joined(separator: "/")
            var (info, revision) = parse(result, prefix: prefix.isEmpty ? "" : prefix + "/")
            if let revision {
                info.commit = try run(executable, directory, options + [
                    "log", "-1", "--no-show-signature", "--no-notes", "--no-patch", "--format=%h %s", revision, "--"
                ]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return info
        } catch {
            return GitInfo(error: "Не удалось получить статус Git. Проверьте репозиторий и права доступа.")
        }
    }

    private static func parse(_ output: String, prefix: String) -> (GitInfo, String?) {
        func relative(_ name: Substring) -> Substring {
            name.hasPrefix(prefix) ? name.dropFirst(prefix.count) : name
        }
        var info = GitInfo()
        var revision: String?
        var lines = output.split(separator: "\0").makeIterator()
        while let record = lines.next() {
            if record.hasPrefix("# branch.oid ") {
                let oid = record.dropFirst("# branch.oid ".count)
                if !oid.isEmpty && oid.allSatisfy(\.isHexDigit) { revision = String(oid) }
            } else if record.hasPrefix("# branch.head ") {
                let name = record.dropFirst("# branch.head ".count)
                info.branch = name == "(detached)" ? "HEAD · \(revision?.prefix(7) ?? "")" : String(name)
            } else if record.hasPrefix("? ") {
                info.changes.append("?? \(relative(record.dropFirst(2)))")
            } else if let type = record.first, "12u".contains(type) {
                let fields = record.split(separator: " ", maxSplits: type == "1" ? 8 : type == "2" ? 9 : 10,
                                          omittingEmptySubsequences: false)
                guard fields.count > 2, let path = fields.last else { continue }
                if type == "2", let original = lines.next() {
                    info.changes.append("\(fields[1]) \(relative(original)) → \(relative(path))")
                } else {
                    info.changes.append("\(fields[1]) \(relative(path))")
                }
            }
        }
        return (info, revision)
    }

    private static func run(_ git: String, _ directory: URL, _ arguments: [String], allowNoMatch: Bool = false) throws -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: git)
        task.arguments = arguments
        task.currentDirectoryURL = directory
        task.environment = [
            "PATH": "/usr/bin:/bin", "LC_ALL": "C", "GIT_TERMINAL_PROMPT": "0", "GIT_ALLOW_PROTOCOL": "",
            "GIT_NO_LAZY_FETCH": "1", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"
        ]
        let output = Pipe()
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        task.standardInput = FileHandle.nullDevice
        try task.run()
        let timeout = DispatchWorkItem { [weak task] in
            if let task, task.isRunning { task.terminate() }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 10, execute: timeout)
        defer {
            timeout.cancel()
            if task.isRunning { task.terminate() }
        }
        var buffer = Data()
        while let chunk = try output.fileHandleForReading.read(upToCount: 65_536), !chunk.isEmpty {
            guard buffer.count + chunk.count <= 8 * 1_024 * 1_024 else { throw CocoaError(.fileReadTooLarge) }
            buffer.append(chunk)
        }
        task.waitUntilExit()
        guard task.terminationReason == .exit, task.terminationStatus == 0 ||
              (allowNoMatch && task.terminationStatus == 1 && buffer.isEmpty)
        else { throw CocoaError(.fileReadUnknown) }
        return String(decoding: buffer, as: UTF8.self)
    }
}
