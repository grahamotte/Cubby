import Foundation

final class FolderViewStore {
    struct Entry: Codable, Equatable {
        var view: FolderView
    }

    private struct File: Codable {
        var profiles: [String: [String: Entry]]?
        var folders: [String: Entry]?
    }

    static let pruneThreshold = 2000

    let url: URL
    private(set) var profiles: [String: [String: Entry]] = [:]
    private var legacy: [String: Entry]?
    private(set) var isDirty = false

    init(url: URL, legacyProfile: String?) {
        self.url = url
        if let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(File.self, from: data) {
            profiles = file.profiles ?? [:]
            if let folders = file.folders {
                if let legacyProfile {
                    profiles[legacyProfile] = folders.merging(profiles[legacyProfile] ?? [:]) { _, current in current }
                    isDirty = true
                } else {
                    legacy = folders
                }
            }
        }
        profiles = profiles.filter { !$0.value.isEmpty }
    }

    var count: Int {
        profiles.values.reduce(0) { $0 + $1.count }
    }

    func entries(for profile: String) -> [String: Entry] {
        profiles[profile] ?? [:]
    }

    func view(for path: String, profile: String) -> FolderView? {
        profiles[profile]?[path]?.view
    }

    func setView(_ view: FolderView, for path: String, profile: String, defaultView: FolderView) {
        if view == defaultView {
            guard profiles[profile]?[path] != nil else { return }
            update(profile) { $0[path] = nil }
        } else {
            update(profile) { $0[path] = Entry(view: view) }
        }
        isDirty = true
    }

    func removeProfile(_ profile: String) {
        guard profiles.removeValue(forKey: profile) != nil else { return }
        isDirty = true
    }

    func prune(exists: (String) -> Bool) {
        guard count > FolderViewStore.pruneThreshold else { return }
        let before = count
        profiles = profiles.mapValues { $0.filter { exists($0.key) } }.filter { !$0.value.isEmpty }
        guard count != before else { return }
        isDirty = true
    }

    func save() throws {
        guard isDirty else { return }
        try JSONStore.write(try JSONStore.encode(File(profiles: profiles, folders: legacy)), to: url)
        isDirty = false
    }

    private func update(_ profile: String, _ change: (inout [String: Entry]) -> Void) {
        var entries = profiles[profile] ?? [:]
        change(&entries)
        profiles[profile] = entries.isEmpty ? nil : entries
    }
}
