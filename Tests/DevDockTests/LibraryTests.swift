import Foundation
import Observation
import Testing
@testable import DevDock

@Test func libraryRoundTripAndInvalidFile() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appending(path: "projects.json")
    let store = Library(url: file)
    #expect(try store.read().isEmpty)
    let project = Project(path: "/tmp/Проект 1", favorite: true, lastUsed: Date(timeIntervalSince1970: 100),
                          editor: "/Applications/Example.app", script: "start")
    try store.save([project])
    #expect(try store.read() == [project])
    try store.save([project, project])
    #expect(throws: CocoaError.self) { try store.read() }
    try Data("invalid".utf8).write(to: file)
    #expect(throws: DecodingError.self) { try store.read() }
}

@Test @MainActor func libraryKeepsNaturalOrderWhenSearchingAndFiltering() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = Library(url: dir.appending(path: "projects.json"))
    let first = Project(path: "/tmp/B/App 2", favorite: true)
    let second = Project(path: "/tmp/A/App 10", lastUsed: Date())
    try store.save([second, first])
    let model = Dashboard(library: store)
    model.query = "  APP  "
    #expect(model.visible == [first, second])
    model.query = "/a/"
    #expect(model.visible == [second])
    model.section = .favorites
    #expect(model.visible == [first])
    #expect(model.count(in: .recent) == 1)
    #expect(model.count(in: .all) == 2)
}

@Test @MainActor func refreshingOneProjectDoesNotInvalidateOtherCards() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = Library(url: dir.appending(path: "projects.json"))
    let folders = ["one", "two"].map { dir.appending(path: $0) }
    for folder in folders {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    try store.save(folders.map { Project(path: $0.path) })
    let model = Dashboard(library: store)
    model.refresh()
    while model.refreshing { try await Task.sleep(for: .milliseconds(10)) }
    let first = withObservationTracking {
        model.snapshot(for: folders[0].path)
    } onChange: {
        Issue.record("An unchanged project received an update")
    }
    #expect(first != nil)
    try Data().write(to: folders[1].appending(path: "Package.swift"))
    model.refresh(automatic: true)
    #expect(!model.manualRefresh)
    while model.refreshing { try await Task.sleep(for: .milliseconds(10)) }
    #expect(model.stackCounts["Swift"] == 1)
}

@Test func missingPreferredScriptIsNeverReplacedSilently() {
    var project = Project(path: "/tmp/test")
    #expect(project.command(in: ["dev", "start"]) == "dev")
    #expect(project.command(in: ["deploy", "install"]) == nil)
    project.script = "start"
    #expect(project.command(in: ["dev", "start"]) == "start")
    #expect(project.command(in: ["dev"]) == nil)
}

@Test @MainActor func clearingLibraryPreservesProjectFilesAndResetsFilters() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = Library(url: dir.appending(path: "projects.json"))
    let folder = dir.appending(path: "local")
    let marker = folder.appending(path: "file.txt")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("keep".utf8).write(to: marker)
    try store.save([Project(path: folder.path, favorite: true), Project(path: dir.appending(path: "other").path)])
    let model = Dashboard(library: store)
    model.section = .favorites
    model.query = "local"
    model.detail = folder.path
    #expect(model.visible.count == 1)
    try await model.removeAllConfirmed()
    #expect(try store.read().isEmpty)
    #expect(model.projects.isEmpty && model.detail == nil && model.query.isEmpty)
    #expect(model.section == .all)
    #expect(try Data(contentsOf: marker) == Data("keep".utf8))
}
