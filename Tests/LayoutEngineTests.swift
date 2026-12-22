import XCTest
@testable import FreePad

final class LayoutEngineTests: XCTestCase {
    private func ids(_ layout: Layout) -> [[String]] {
        layout.pages.map { $0.map(\.id) }
    }

    func testDefaultLayoutChunksAndAddsUtilitiesFolder() {
        let l = LayoutEngine.defaultLayout(primary: ["a", "b", "c", "d", "e"], utilities: ["u1", "u2"], capacity: 4)
        XCTAssertEqual(l.pages.count, 2)
        XCTAssertEqual(l.pages[0].map(\.id), ["app:a", "app:b", "app:c", "app:d"])
        XCTAssertEqual(l.pages[1].count, 2)
        XCTAssertEqual(l.pages[1][1].folder?.apps, ["u1", "u2"])
        XCTAssertEqual(l.pages[1][1].folder?.name, "Utilidades")
    }

    func testMergeRemovesUninstalledAndAppendsNew() {
        let folder = Folder(id: UUID(), name: "F", apps: ["x", "gone"])
        let saved = Layout(pages: [[.app("a"), .app("gone2"), .folder(folder)]])
        let merged = LayoutEngine.merge(saved, installed: ["a", "x", "new1", "new2"], capacity: 3)
        XCTAssertEqual(merged.pages.count, 2)
        XCTAssertEqual(merged.pages[0][0].id, "app:a")
        XCTAssertEqual(merged.pages[0][1].folder?.apps, ["x"])
        XCTAssertEqual(merged.pages[0][2].id, "app:new1")
        XCTAssertEqual(ids(merged)[1], ["app:new2"])
    }

    func testMergeDropsEmptyFoldersAndDuplicates() {
        let folder = Folder(id: UUID(), name: "F", apps: ["gone"])
        let saved = Layout(pages: [[.app("a"), .folder(folder), .app("a")]])
        let merged = LayoutEngine.merge(saved, installed: ["a"], capacity: 10)
        XCTAssertEqual(ids(merged), [["app:a"]])
    }

    func testMoveWithinPage() {
        let l = Layout(pages: [[.app("a"), .app("b"), .app("c")]])
        let moved = LayoutEngine.move(l, itemID: "app:a", toPage: 0, index: 2, capacity: 3)
        XCTAssertEqual(ids(moved), [["app:b", "app:c", "app:a"]])
    }

    func testMoveIntoFullPageCascadesOverflow() {
        let l = Layout(pages: [[.app("a"), .app("b")], [.app("c"), .app("d")]])
        let moved = LayoutEngine.move(l, itemID: "app:c", toPage: 0, index: 0, capacity: 2)
        XCTAssertEqual(ids(moved), [["app:c", "app:a"], ["app:b", "app:d"]])
    }

    func testMoveToNewPageKeepsEmptyUntilNormalize() {
        let l = Layout(pages: [[.app("a"), .app("b")]])
        let moved = LayoutEngine.move(l, itemID: "app:b", toPage: 1, index: 0, capacity: 2)
        XCTAssertEqual(ids(moved), [["app:a"], ["app:b"]])
        let back = LayoutEngine.move(moved, itemID: "app:b", toPage: 0, index: 1, capacity: 2)
        XCTAssertEqual(ids(back), [["app:a", "app:b"], []])
        XCTAssertEqual(ids(LayoutEngine.normalize(back, capacity: 2)), [["app:a", "app:b"]])
    }

    func testCombineCreatesFolderAtTargetPosition() {
        let l = Layout(pages: [[.app("a"), .app("b"), .app("c")]])
        let combined = LayoutEngine.combine(l, dragged: "c", onto: "app:a", folderName: { _, _ in "Juegos" }, capacity: 3)
        XCTAssertEqual(combined.pages[0].count, 2)
        XCTAssertEqual(combined.pages[0][0].folder?.apps, ["a", "c"])
        XCTAssertEqual(combined.pages[0][0].folder?.name, "Juegos")
        XCTAssertEqual(combined.pages[0][1].id, "app:b")
    }

    func testCombineIntoExistingFolderAppends() {
        let f = Folder(id: UUID(), name: "F", apps: ["x"])
        let l = Layout(pages: [[.folder(f), .app("a")]])
        let combined = LayoutEngine.combine(l, dragged: "a", onto: "folder:" + f.id.uuidString, folderName: { _, _ in "" }, capacity: 3)
        XCTAssertEqual(combined.pages[0].count, 1)
        XCTAssertEqual(combined.pages[0][0].folder?.apps, ["x", "a"])
    }

    func testRemoveLastAppFromFolderDeletesFolder() {
        let f = Folder(id: UUID(), name: "F", apps: ["x"])
        let l = Layout(pages: [[.folder(f), .app("a")]])
        let r = LayoutEngine.removeFromFolder(l, appID: "x", folderID: f.id, toPage: 0, index: 1, capacity: 3)
        XCTAssertEqual(ids(r), [["app:a", "app:x"]])
    }

    func testRemovingSecondToLastAppDissolvesFolder() {
        let f = Folder(id: UUID(), name: "F", apps: ["x", "y"])
        let l = Layout(pages: [[.app("a"), .folder(f)]])
        let r = LayoutEngine.removeFromFolder(l, appID: "x", folderID: f.id, toPage: 0, index: 2, capacity: 4)
        XCTAssertEqual(ids(r), [["app:a", "app:y", "app:x"]])
    }

    func testDissolveFolderReleasesAppsInPlace() {
        let f = Folder(id: UUID(), name: "F", apps: ["x", "y", "z"])
        let l = Layout(pages: [[.app("a"), .folder(f), .app("b")]])
        let r = LayoutEngine.dissolveFolder(l, folderID: f.id, capacity: 4)
        XCTAssertEqual(ids(r), [["app:a", "app:x", "app:y", "app:z"], ["app:b"]])
    }

    func testMoveInFolderAndRename() {
        let f = Folder(id: UUID(), name: "F", apps: ["x", "y", "z"])
        var l = Layout(pages: [[.folder(f)]])
        l = LayoutEngine.moveInFolder(l, folderID: f.id, appID: "z", to: 0)
        XCTAssertEqual(l.folder(f.id)?.apps, ["z", "x", "y"])
        l = LayoutEngine.renameFolder(l, folderID: f.id, to: "  Nuevo  ")
        XCTAssertEqual(l.folder(f.id)?.name, "Nuevo")
        l = LayoutEngine.renameFolder(l, folderID: f.id, to: "   ")
        XCTAssertEqual(l.folder(f.id)?.name, "Nuevo")
    }

    func testReflowChangesCapacity() {
        let l = Layout(pages: [[.app("a"), .app("b")], [.app("c")]])
        XCTAssertEqual(ids(LayoutEngine.reflow(l, capacity: 3)), [["app:a", "app:b", "app:c"]])
        XCTAssertEqual(ids(LayoutEngine.reflow(l, capacity: 1)), [["app:a"], ["app:b"], ["app:c"]])
    }

    func testLayoutRoundTripsThroughJSON() throws {
        let f = Folder(id: UUID(), name: "F", apps: ["x"])
        let l = Layout(pages: [[.app("a"), .folder(f)], [.app("b")]])
        let data = try JSONEncoder().encode(l)
        XCTAssertEqual(try JSONDecoder().decode(Layout.self, from: data), l)
    }
}
