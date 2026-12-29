import Foundation
import Testing
@testable import DevDock

private func workspace(_ test: (URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    try test(directory.resolvingSymlinksInPath())
}

@Test func scanIncludesNestedProjectsWithoutFollowingLinksOrDependencies() throws {
    try workspace { root in
        let manager = FileManager.default
        for path in ["front", "front/backend", "front/node_modules/module", "node_modules", ".hidden", "dist"] {
            let folder = root.appendingPathComponent(path)
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data().write(to: folder.appendingPathComponent("Cargo.toml"))
        }
        try manager.createSymbolicLink(at: root.appendingPathComponent("recursive"), withDestinationURL: root)
        try Data().write(to: root.appendingPathComponent("Package.swift"))
        #expect(try Discovery.scan(root: root.path) == [root.path, root.path + "/front", root.path + "/front/backend"])
        #expect(throws: (any Error).self) { try Discovery.scan(root: root.path + "/node_modules") }
        #expect(throws: (any Error).self) { try Discovery.scan(root: "/") }
    }
}

@Test func detectsFrameworksAndOrdersValidatedScripts() throws {
    try workspace { root in
        let manifest = """
        {"dependencies":{"react":"18","next":"14"},"devDependencies":{"typescript":"5"},
         "scripts":{"build":"tsc","--debug":"bad","test":false,"serve":"npm run dev",
                    "start":"next start","dev":"next dev","bad script":"no","other":"   "}}
        """
        try Data(manifest.utf8).write(to: root.appendingPathComponent("package.json"))
        try Data("[project]\nname = 'flask-demo'\ndependencies = ['fastapi>=0.1'] # django".utf8).write(to: root.appendingPathComponent("pyproject.toml"))
        try Data().write(to: root.appendingPathComponent("pnpm-lock.yaml"))
        let info = try Discovery.inspect(path: root.path)
        #expect(info.manager == "pnpm")
        #expect(info.stack == ["Next.js", "React", "TypeScript", "Node.js", "FastAPI", "Python"])
        #expect(info.scripts == ["dev", "start", "serve", "build"])
        #expect(info.warning != nil)
        try Data(#"{"packageManager":"yarn@4","scripts":{"dev":"vite"}}"#.utf8)
            .write(to: root.appendingPathComponent("package.json"))
        let snapshot = Snapshot.fetch(root.path)
        #expect(snapshot.manager == "yarn")
        #expect(snapshot.git == GitInfo())
    }
}

@Test func malformedOrLinkedManifestDoesNotExposeCommands() throws {
    try workspace { root in
        let manifest = root.appendingPathComponent("package.json")
        let config = root.appendingPathComponent("test.json")
        try Data(#"{"scripts":{"dev":"anything"}}"#.utf8).write(to: config)
        try FileManager.default.createSymbolicLink(at: manifest, withDestinationURL: config)
        #expect(try Discovery.inspect(path: root.path).scripts.isEmpty)
        try FileManager.default.removeItem(at: manifest)
        try Data("invalid JSON".utf8).write(to: manifest)
        #expect(try Discovery.inspect(path: root.path).warning != nil)
        #expect(throws: (any Error).self) { try Discovery.inspect(path: root.path + "/absent") }
    }
}

@Test(.enabled(if: Git.executable != nil)) func readsGitStatusWithoutRunningRepositoryCommandsOrUpdatingIndex() throws {
    try workspace { root in
        let executable = try #require(Git.executable)
        func git(_ arguments: String...) throws {
            let command = Process()
            command.executableURL = URL(fileURLWithPath: executable)
            command.arguments = ["-c", "user.name=DevDock", "-c", "user.email=devdock@example.invalid"] + arguments
            command.currentDirectoryURL = root
            command.environment = ["PATH": "/usr/bin:/bin", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"]
            command.standardOutput = FileHandle.nullDevice
            try command.run()
            command.waitUntilExit()
            try #require(command.terminationStatus == 0)
        }

        try git("init", "-b", "main")
        #expect(Git.status(path: root.path).branch == "main")
        let file = root.appendingPathComponent("a file")
        try Data("initial".utf8).write(to: file)
        try Data("other".utf8).write(to: root.appendingPathComponent("old"))
        try git("add", ".")
        try git("commit", "-m", "Sample commit")
        try git("mv", "old", "new name")
        try Data("updated content".utf8).write(to: file)
        try Data("* filter=sample".utf8).write(to: root.appendingPathComponent(".gitattributes"))
        try git("config", "filter.sample.clean", "touch invoked && cat")
        try git("config", "core.fsmonitor", "touch invoked")
        let index = root.appendingPathComponent(".git/index")
        let before = try Data(contentsOf: index)
        let info = Git.status(path: root.path)
        #expect(info.branch == "main")
        #expect(info.commit?.hasSuffix(" Sample commit") == true)
        #expect(info.changes.contains(".M a file"))
        #expect(info.changes.contains("R. old → new name"))
        #expect(info.changes.contains("?? .gitattributes"))
        #expect(!FileManager.default.fileExists(atPath: root.path + "/invoked"))
        #expect(try Data(contentsOf: index) == before)
        let nested = root.appendingPathComponent("app 1")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
        try Data().write(to: nested.appendingPathComponent("child.txt"))
        let child = Git.status(path: nested.path)
        #expect(child.branch == "main")
        #expect(child.changes == ["?? child.txt"])
    }
}
