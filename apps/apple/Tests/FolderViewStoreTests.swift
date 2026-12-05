import XCTest
@testable import CubbyCore

final class FolderViewStoreTests: XCTestCase {
    private let icons = FolderView(mode: .icons, sort: .size, ascending: false, iconSize: 128)

    private func makeStore() -> FolderViewStore {
        FolderViewStore(url: makeTemporaryDirectory().appending(path: "f.json"), legacyProfile: "p")
    }

    func testStoresAndPersistsViews() throws {
        let url = makeTemporaryDirectory().appending(path: "folders.json")
        let store = FolderViewStore(url: url, legacyProfile: "p")
        XCTAssertFalse(store.isDirty)
        XCTAssertNil(store.view(for: "/a", profile: "p"))
        store.setView(icons, for: "/a", profile: "p", defaultView: .standard)
        XCTAssertTrue(store.isDirty)
        try store.save()
        XCTAssertFalse(store.isDirty)
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        XCTAssertNil(json?["folders"])
        XCTAssertNotNil((json?["profiles"] as? [String: Any])?["p"])
        let reloaded = FolderViewStore(url: url, legacyProfile: "p")
        XCTAssertEqual(reloaded.view(for: "/a", profile: "p"), icons)
        XCTAssertFalse(reloaded.isDirty)
    }

    func testPersistsColumns() throws {
        let url = makeTemporaryDirectory().appending(path: "folders.json")
        var view = FolderView.standard
        view.columns = [.init(id: "kind", width: 90, hidden: false), .init(id: "name", width: 300, hidden: false)]
        let store = FolderViewStore(url: url, legacyProfile: nil)
        store.setView(view, for: "/a", profile: "p", defaultView: .standard)
        try store.save()
        XCTAssertEqual(FolderViewStore(url: url, legacyProfile: nil).view(for: "/a", profile: "p")?.columns, view.columns)
    }

    func testViewsAreScopedToProfile() {
        let store = makeStore()
        var list = FolderView.standard
        list.columns = [.init(id: "size", width: 80, hidden: true)]
        store.setView(icons, for: "/a", profile: "work", defaultView: .standard)
        store.setView(list, for: "/a", profile: "home", defaultView: .standard)
        XCTAssertEqual(store.view(for: "/a", profile: "work"), icons)
        XCTAssertEqual(store.view(for: "/a", profile: "home"), list)
        XCTAssertNil(store.view(for: "/a", profile: "other"))
        XCTAssertNil(store.view(for: "/b", profile: "work"))
        store.setView(.standard, for: "/a", profile: "work", defaultView: .standard)
        XCTAssertNil(store.view(for: "/a", profile: "work"))
        XCTAssertEqual(store.view(for: "/a", profile: "home"), list)
        XCTAssertNil(store.profiles["work"])
    }

    func testDefaultViewRemovesEntry() throws {
        let url = makeTemporaryDirectory().appending(path: "folders.json")
        let store = FolderViewStore(url: url, legacyProfile: nil)
        store.setView(.standard, for: "/a", profile: "p", defaultView: .standard)
        XCTAssertFalse(store.isDirty)
        store.setView(icons, for: "/a", profile: "p", defaultView: .standard)
        try store.save()
        store.setView(.standard, for: "/a", profile: "p", defaultView: .standard)
        XCTAssertTrue(store.isDirty)
        XCTAssertTrue(store.entries(for: "p").isEmpty)
    }

    func testColumnsMakeViewDifferFromDefault() {
        let store = makeStore()
        var view = FolderView.standard
        view.columns = [.init(id: "name", width: 200, hidden: false)]
        store.setView(view, for: "/a", profile: "p", defaultView: .standard)
        XCTAssertEqual(store.view(for: "/a", profile: "p"), view)
    }

    func testViewsAreKeyedByPathOnly() {
        let store = makeStore()
        store.setView(icons, for: "/old", profile: "p", defaultView: .standard)
        XCTAssertNil(store.view(for: "/new", profile: "p"))
        XCTAssertEqual(store.view(for: "/old", profile: "p"), icons)
        XCTAssertEqual(Array(store.entries(for: "p").keys), ["/old"])
    }

    func testLoadsEntriesSavedWithIdentities() throws {
        let url = makeTemporaryDirectory().appending(path: "folders.json")
        try JSONStore.write(Data(#"{"profiles":{"p":{"/a":{"view":{"mode":"icons","sort":"size","ascending":false,"iconSize":128},"identity":{"device":1,"inode":10}}}}}"#.utf8), to: url)
        let store = FolderViewStore(url: url, legacyProfile: nil)
        XCTAssertEqual(store.view(for: "/a", profile: "p"), icons)
        XCTAssertFalse(store.isDirty)
    }

    func testRemoveProfileDropsItsEntries() throws {
        let url = makeTemporaryDirectory().appending(path: "folders.json")
        let store = FolderViewStore(url: url, legacyProfile: nil)
        store.setView(icons, for: "/a", profile: "p", defaultView: .standard)
        store.setView(icons, for: "/a", profile: "q", defaultView: .standard)
        try store.save()
        store.removeProfile("missing")
        XCTAssertFalse(store.isDirty)
        store.removeProfile("p")
        XCTAssertTrue(store.isDirty)
        XCTAssertNil(store.view(for: "/a", profile: "p"))
        try store.save()
        let reloaded = FolderViewStore(url: url, legacyProfile: nil)
        XCTAssertEqual(Array(reloaded.profiles.keys), ["q"])
    }

    func testMigratesLegacyFoldersToProfile() throws {
        let url = makeTemporaryDirectory().appending(path: "folders.json")
        try JSONStore.write(Data(#"{"folders":{"/a":{"view":{"mode":"icons","sort":"size","ascending":false,"iconSize":128},"identity":{"device":1,"inode":10}}}}"#.utf8), to: url)
        let store = FolderViewStore(url: url, legacyProfile: "p")
        XCTAssertTrue(store.isDirty)
        XCTAssertEqual(store.view(for: "/a", profile: "p"), icons)
        try store.save()
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        XCTAssertNil(json?["folders"])
        XCTAssertEqual(FolderViewStore(url: url, legacyProfile: "x").view(for: "/a", profile: "p"), icons)
    }

    func testKeepsLegacyFoldersWithoutProfile() throws {
        let url = makeTemporaryDirectory().appending(path: "folders.json")
        try JSONStore.write(Data(#"{"folders":{"/a":{"view":{"mode":"icons","sort":"size","ascending":false,"iconSize":128}}}}"#.utf8), to: url)
        let store = FolderViewStore(url: url, legacyProfile: nil)
        XCTAssertFalse(store.isDirty)
        XCTAssertTrue(store.profiles.isEmpty)
        store.setView(icons, for: "/b", profile: "p", defaultView: .standard)
        try store.save()
        let migrated = FolderViewStore(url: url, legacyProfile: "q")
        XCTAssertEqual(migrated.view(for: "/a", profile: "q"), icons)
        XCTAssertEqual(migrated.view(for: "/b", profile: "p"), icons)
    }

    func testPrunesMissingPathsAcrossProfilesOnlyAboveThreshold() {
        let store = makeStore()
        store.setView(icons, for: "/gone", profile: "p", defaultView: .standard)
        store.setView(icons, for: "/gone", profile: "q", defaultView: .standard)
        store.prune { _ in false }
        XCTAssertEqual(store.count, 2)
        for index in 0..<FolderViewStore.pruneThreshold {
            store.setView(icons, for: "/keep/\(index)", profile: "p", defaultView: .standard)
        }
        store.prune { $0.hasPrefix("/keep") }
        XCTAssertNil(store.entries(for: "p")["/gone"])
        XCTAssertNil(store.profiles["q"])
        XCTAssertEqual(store.count, FolderViewStore.pruneThreshold)
    }
}
