import Darwin
import Foundation
import Observation

@Observable fileprivate final class ServerLog {
    var text: String

    init(_ text: String) { self.text = text }
}

struct ServerState {
    var active = false
    var stopping = false
    var started: Date?
    var url: URL?
    var port: Int? { url?.port }
    fileprivate var output: ServerLog?
    var log: String { output?.text ?? "" }
    var error: String?
    var script: String?
    var manager: String?
}

struct LaunchPlan: Equatable {
    let path: String
    let script: String
    let manager: String
    let preview: String
    fileprivate let executable: URL
    fileprivate let arguments: [String]
    fileprivate let searchPath: String
    fileprivate let manifest: Data
}

private struct ServerError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

@MainActor @Observable
final class Servers {
    private(set) var states: [String: ServerState] = [:]
    @ObservationIgnored private var running: [String: Process] = [:]
    @ObservationIgnored private var stopping: [String: [ServerChild]] = [:]
    @ObservationIgnored private var pending: [String: LaunchPlan] = [:]

    nonisolated static func validScript(_ name: String) -> Bool {
        name.wholeMatch(of: /[A-Za-z0-9_][A-Za-z0-9_.:-]{0,127}/) != nil
    }

    nonisolated private static func package(_ path: String) throws -> (Data, [String: Any]) {
        let url = URL(filePath: path).appending(path: "package.json")
        guard let data = try? Discovery.config(url) else {
            throw ServerError("Нужен доступный файл package.json размером до 2 МБ. Символические ссылки не поддерживаются.")
        }
        guard let package = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ServerError("Некорректный формат package.json.")
        }
        return (data, package)
    }

    nonisolated static func detectManager(path: String, package: [String: Any]) -> String {
        if let value = package["packageManager"] as? String {
            return String(value.prefix(while: { $0 != "@" }))
        }
        for (file, manager) in [("pnpm-lock.yaml", "pnpm"), ("yarn.lock", "yarn"),
                                ("bun.lockb", "bun"), ("bun.lock", "bun")] {
            if FileManager.default.fileExists(atPath: URL(filePath: path).appending(path: file).path) {
                return manager
            }
        }
        return "npm"
    }

    nonisolated private static func toolPaths() -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var paths = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":").filter { $0.hasPrefix("/") }.map(String.init)
        paths += ["/opt/homebrew/bin", "/usr/local/bin", home + "/.bun/bin", home + "/.volta/bin",
                  home + "/Library/pnpm", home + "/Library/pnpm/bin", home + "/.local/bin", "/usr/bin", "/bin"]
        let nvm = home + "/.nvm/versions/node"
        if let versions = try? FileManager.default.contentsOfDirectory(atPath: nvm) {
            paths += versions.filter { $0.hasPrefix("v") && !$0.contains(":") }
                .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
                .map { nvm + "/" + $0 + "/bin" }
        }
        return paths
    }

    nonisolated func prepare(path: String, script: String) throws -> LaunchPlan {
        guard path.hasPrefix("/"), Self.validScript(script),
              !path.unicodeScalars.contains(where: {
                  $0.properties.generalCategory == .control || CharacterSet.newlines.contains($0) || $0.properties.isBidiControl
              }) else {
            throw ServerError("Недопустимый путь или имя скрипта.")
        }
        let (data, package) = try Self.package(path)
        let manager = Self.detectManager(path: path, package: package)
        guard ["npm", "pnpm", "yarn", "bun"].contains(manager) else {
            throw ServerError("В package.json указан неподдерживаемый менеджер пакетов.")
        }
        guard let scripts = package["scripts"] as? [String: Any],
              let command = scripts[script] as? String,
              !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ServerError("Скрипт «\(script)» отсутствует или пуст. Обновите проект.")
        }
        let paths = Self.toolPaths()
        guard let executable = paths.lazy.map({ URL(filePath: $0).appending(path: manager) })
            .first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            throw ServerError("Не найден \(manager). Установите менеджер пакетов и проверьте PATH.")
        }
        let arguments = (manager == "bun" ? ["--no-install"] : []) + ["run", script]
        var preview = "\(path)\n\(executable.path) \(arguments.joined(separator: " "))"
        for key in ["pre" + script, script, "post" + script] {
            guard let body = scripts[key] as? String else { continue }
            guard !body.unicodeScalars.contains(where: {
                ($0.properties.generalCategory == .control && $0 != "\n" && $0 != "\t") || $0.properties.isBidiControl
            }) else {
                throw ServerError("В скрипте «\(key)» обнаружены управляющие символы.")
            }
            preview += "\n\n\(key)\n\(body)"
        }
        return LaunchPlan(path: path, script: script, manager: manager, preview: preview,
                          executable: executable, arguments: arguments,
                          searchPath: paths.joined(separator: ":"), manifest: data)
    }

    func start(_ plan: LaunchPlan) throws {
        let path = plan.path
        guard try prepare(path: path, script: plan.script) == plan else {
            throw ServerError("Параметры запуска изменились. Проверьте и подтвердите команду ещё раз.")
        }
        if running[path] != nil {
            stop(path: path)
            pending[path] = plan
            return
        }

        let process = Process()
        process.currentDirectoryURL = URL(filePath: path)
        process.executableURL = plan.executable
        process.arguments = plan.arguments
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = plan.searchPath
        environment["PWD"] = path
        environment["COREPACK_ENABLE_NETWORK"] = "0"
        environment["COREPACK_ENABLE_AUTO_PIN"] = "0"
        if plan.manager == "pnpm" {
            environment["npm_config_manage_package_manager_versions"] = "false"
            environment["PNPM_CONFIG_PM_ON_FAIL"] = "error"
        }
        environment["npm_config_yes"] = "false"
        environment["NO_COLOR"] = "1"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let output = pipe.fileHandleForReading
        guard fcntl(output.fileDescriptor, F_SETFL, O_NONBLOCK) != -1 else {
            throw ServerError("Не удалось открыть журнал сервера.")
        }
        try process.run()
        running[path] = process
        let command = "$ \(plan.manager) \(plan.arguments.joined(separator: " "))\n"
        let console = ServerLog(command)
        states[path] = ServerState(active: true, started: Date(), output: console, script: plan.script, manager: plan.manager)
        let reader = Task.detached(priority: .utility) { [weak self] in
            var monitor = ServerMonitor(command: command)
            while true {
                let active = process.isRunning
                let previous = monitor.url
                let log = monitor.update(output: output, process: process)
                if log != nil || previous != monitor.url || !active {
                    await self?.receive(path: path, process: process, log: log, url: monitor.url,
                                        exitStatus: active ? nil : process.terminationStatus)
                }
                if !active { return }
                try? await Task.sleep(for: monitor.delay, tolerance: .milliseconds(25))
            }
        }
        process.terminationHandler = { _ in reader.cancel() }
    }

    private func receive(path: String, process: Process, log: String?, url: URL?, exitStatus: Int32?) {
        guard running[path] === process, var state = states[path] else { return }
        if let log { state.output?.text = log }
        guard state.url != url || exitStatus != nil else { return }
        state.url = url
        if let exitStatus {
            stopping.removeValue(forKey: path)?.forEach { $0.signal(SIGKILL) }
            running[path] = nil
            if !state.stopping && exitStatus != 0 {
                if state.log.range(of: #"(?i)EADDRINUSE|address already in use|port \d+ (?:is )?(?:already )?in use"#,
                             options: .regularExpression) != nil {
                    state.error = "Порт занят. Освободите его или измените настройки сервера."
                } else {
                    state.error = "Процесс завершился с кодом \(exitStatus). Проверьте журнал."
                }
            }
            state.active = false
            state.stopping = false
            state.url = nil
            state.started = nil
        }
        states[path] = state
        if exitStatus != nil, let next = pending.removeValue(forKey: path) {
            do { try start(next) } catch { states[path]?.error = error.localizedDescription }
        }
    }

    func stop(path: String) {
        pending[path] = nil
        guard let process = running[path], states[path]?.stopping == false else { return }
        states[path]?.stopping = true
        let children = ServerChild.descendants(of: process)
        stopping[path] = children
        for child in children where getpgid(child.pid) != process.processIdentifier { child.signal(SIGTERM) }
        if process.isRunning { process.terminate() }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.running[path] === process else { return }
            self.forceStop(path, process)
        }
    }

    func shutdown() {
        pending.removeAll()
        for (path, process) in running { forceStop(path, process) }
    }

    func forget(path: String) {
        if running[path] == nil { states[path] = nil }
    }

    private func forceStop(_ path: String, _ process: Process) {
        let children = ServerChild.descendants(of: process) + (stopping[path] ?? [])
        let pid = process.processIdentifier
        if process.isRunning, pid > 1, getpgid(pid) == pid, pid != getpgrp() { killpg(pid, SIGKILL) }
        children.forEach { $0.signal(SIGKILL) }
    }
}

private struct ServerChild {
    let pid: pid_t
    let start: UInt64

    private init?(_ pid: pid_t, parent: pid_t? = nil) {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_pid == pid else { return nil }
        if let parent, info.pbi_ppid != parent { return nil }
        self.pid = pid
        self.start = info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }

    func signal(_ value: Int32) {
        guard ServerChild(pid)?.start == start else { return }
        kill(pid, value)
    }

    static func descendants(of process: Process) -> [ServerChild] {
        let root = process.processIdentifier
        guard process.isRunning, root > 1 else { return [] }
        var children: [ServerChild] = []
        var pending = [root]
        var visited: Set<pid_t> = [root]
        var pids = [pid_t](repeating: 0, count: 256)
        while let parent = pending.popLast(), visited.count < 1024 {
            let count = proc_listchildpids(parent, &pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
            for pid in pids.prefix(max(0, Int(count))) where visited.insert(pid).inserted {
                guard let child = ServerChild(pid, parent: parent) else { continue }
                children.append(child)
                pending.append(pid)
            }
        }
        return children
    }
}

private struct ServerMonitor {
    private enum Escape { case none, start, sequence }
    private var escape = Escape.none
    private var bytes = [UInt8]()
    private var buffer = [UInt8](repeating: 0, count: 16_384)
    private let startup = ContinuousClock.now + .seconds(3)
    private var nextProbe = ContinuousClock.now
    private var latest = ""
    private(set) var delay = Duration.milliseconds(120)
    private(set) var url: URL?

    init(command: String) {
        bytes = Array(command.utf8)
    }

    mutating func update(output: FileHandle, process: Process) -> String? {
        let start = bytes.count
        for _ in 0..<32 {
            let count = read(output.fileDescriptor, &buffer, buffer.count)
            guard count > 0 else { break }
            let chunk = buffer.prefix(count)
            if escape == .none, !chunk.contains(0x1B) {
                bytes.append(contentsOf: chunk)
            } else {
                for byte in chunk {
                    switch (escape, byte) {
                    case (_, 0x1B): escape = .start
                    case (.start, 0x5B): escape = .sequence
                    case (.sequence, 0x20...0x3F): continue
                    case (.sequence, 0x40...0x7E): escape = .none
                    default:
                        escape = .none
                        bytes.append(byte)
                    }
                }
            }
        }
        let changed = bytes.count != start
        if changed {
            if bytes.count > 96_000 { bytes.removeFirst(bytes.count - 96_000) }
            latest = String(decoding: bytes, as: UTF8.self)
            delay = .milliseconds(150)
        } else {
            delay = min(delay * 2, .milliseconds(600))
        }
        if process.isRunning, ContinuousClock.now >= nextProbe {
            let ports = Self.listeningPorts(process)
            if url?.port.map(ports.contains) != true || latest.contains("://") {
                url = Self.endpoint(log: latest, ports: ports, previous: url)
            }
            let now = ContinuousClock.now
            nextProbe = now + (url == nil ? (now < startup ? .milliseconds(500) : .seconds(1)) : .seconds(4))
        }
        return changed ? latest : nil
    }

    static func endpoint(log: String, ports: Set<Int>, previous: URL?) -> URL? {
        guard !ports.isEmpty else { return nil }
        let local = #/(https?)://(localhost|127\.0\.0\.1|0\.0\.0\.0|\[::1\]|\[::\]):([0-9]+)(/[\w.~%+/-]*)?/#
        for match in log.matches(of: local).reversed() {
            if let port = Int(match.3), ports.contains(port) {
                let host = ["0.0.0.0", "[::]"].contains(String(match.2)) ? "localhost" : String(match.2)
                return URL(string: "\(match.1)://\(host):\(port)\(match.4 ?? "")")
            }
        }
        if let previous, let port = previous.port, ports.contains(port) { return previous }
        return ports.min().flatMap { URL(string: "http://localhost:\($0)") }
    }

    private static func listeningPorts(_ process: Process) -> Set<Int> {
        var ports: Set<Int> = []
        let pids = [process.processIdentifier] + ServerChild.descendants(of: process).map(\.pid)
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: 1024)
        let stride = MemoryLayout<proc_fdinfo>.stride
        for pid in pids {
            let count = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * stride))
            for fd in fds.prefix(max(0, Int(count) / stride)) where fd.proc_fdtype == PROX_FDTYPE_SOCKET {
                var socket = socket_fdinfo()
                let length = Int32(MemoryLayout<socket_fdinfo>.size)
                guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &socket, length) == length,
                      socket.psi.soi_kind == SOCKINFO_TCP else { continue }
                let tcp = socket.psi.soi_proto.pri_tcp
                if tcp.tcpsi_state == TSI_S_LISTEN {
                    ports.insert(Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport))))
                }
            }
        }
        return ports
    }
}
