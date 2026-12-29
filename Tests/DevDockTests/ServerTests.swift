import Foundation
import Testing
@testable import DevDock

private func serverFixture(_ json: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: "DevDock \(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    try json.write(to: dir.appending(path: "package.json"), atomically: true, encoding: .utf8)
    return dir
}

private let hasNode = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"].contains { directory in
    ["node", "npm"].allSatisfy { FileManager.default.isExecutableFile(atPath: "\(directory)/\($0)") }
}

@Test func validatesServerScriptNames() {
    for name in ["dev", "start:api", "serve_2", "web.ui-test"] {
        #expect(Servers.validScript(name))
    }
    for name in ["", "--help", "start;date", "../serve", "dev\n", "$(date)", "dev --port 8000"] {
        #expect(!Servers.validScript(name))
    }
}

@Test @MainActor func selectsDeclaredManagerAndRejectsUnsupportedTools() throws {
    let dir = try serverFixture(#"{"packageManager":"yarn@4.1.0","scripts":{"dev":"vite"}}"#)
    defer { try? FileManager.default.removeItem(at: dir) }
    try Data().write(to: dir.appending(path: "pnpm-lock.yaml"))
    #expect(try Discovery.inspect(path: dir.path).manager == "yarn")
    let manifest = dir.appending(path: "package.json")
    try #"{"scripts":{"dev":"vite"}}"#.write(to: manifest, atomically: true, encoding: .utf8)
    #expect(try Discovery.inspect(path: dir.path).manager == "pnpm")
    try #"{"packageManager":"other@1","scripts":{"dev":"echo hello"}}"#
        .write(to: manifest, atomically: true, encoding: .utf8)
    #expect(throws: Error.self) { try Servers().prepare(path: dir.path, script: "dev") }
}

@Test(.enabled(if: hasNode)) @MainActor func confirmsHooksAndRefusesChangedLaunch() throws {
    let dir = try serverFixture(#"{"scripts":{"predev":"echo before","dev":"echo run","postdev":"echo after"}}"#)
    defer { try? FileManager.default.removeItem(at: dir) }
    let servers = Servers()
    let plan = try servers.prepare(path: dir.path, script: "dev")
    #expect(["echo before", "echo run", "echo after"].allSatisfy { plan.preview.contains($0) })
    try #"{"scripts":{"dev":"echo changed"}}"#
        .write(to: dir.appending(path: "package.json"), atomically: true, encoding: .utf8)
    #expect(throws: Error.self) { try servers.start(plan) }
    #expect(servers.states.isEmpty)
}

@Test(.enabled(if: hasNode)) @MainActor func serverLifecycleAndPortConflict() async throws {
    let dir = try serverFixture(#"{"scripts":{"dev":"node server.js"}}"#)
    let servers = Servers()
    defer {
        servers.shutdown()
        try? FileManager.default.removeItem(at: dir)
    }
    let script = #"require("net").createServer().listen(0, "127.0.0.1")"#
    try script.write(to: dir.appending(path: "server.js"), atomically: true, encoding: .utf8)
    let launch = try servers.prepare(path: dir.path, script: "dev")
    try servers.start(launch)
    for _ in 0..<100 where servers.states[dir.path]?.port == nil {
        try await Task.sleep(for: .milliseconds(100))
    }
    let port = try #require(servers.states[dir.path]?.port)
    let started = try #require(servers.states[dir.path]?.started)
    let conflict = try serverFixture(#"{"scripts":{"dev":"node server.js"}}"#)
    defer { try? FileManager.default.removeItem(at: conflict) }
    try script.replacingOccurrences(of: "listen(0", with: "listen(\(port)")
        .write(to: conflict.appending(path: "server.js"), atomically: true, encoding: .utf8)
    try servers.start(servers.prepare(path: conflict.path, script: "dev"))
    for _ in 0..<100 where servers.states[conflict.path]?.active == true {
        try await Task.sleep(for: .milliseconds(100))
    }
    #expect(servers.states[conflict.path]?.error?.contains("Порт занят") == true)
    #expect(servers.states[conflict.path]?.log.hasPrefix("$ npm run dev\n") == true)
    #expect(servers.states[dir.path]?.port == port)
    try servers.start(launch)
    for _ in 0..<100 where servers.states[dir.path]?.started == started || servers.states[dir.path]?.port == nil {
        try await Task.sleep(for: .milliseconds(100))
    }
    #expect(servers.states[dir.path]?.started != started)
    #expect(servers.states[dir.path]?.port != nil)
    servers.stop(path: dir.path)
    for _ in 0..<50 where servers.states[dir.path]?.active == true {
        try await Task.sleep(for: .milliseconds(100))
    }
    #expect(servers.states[dir.path]?.active == false)
    #expect(servers.states[dir.path]?.error == nil)
}
