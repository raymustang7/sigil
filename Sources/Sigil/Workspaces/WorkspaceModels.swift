import Foundation

/// A rectangle in global top-left-origin screen coordinates (the convention both
/// the Accessibility API and Chrome's AppleScript `bounds` use).
struct ScreenRect: Codable, Equatable {
    var x: Int
    var y: Int
    var w: Int
    var h: Int

    var centerX: Int { x + w / 2 }
    var centerY: Int { y + h / 2 }

    func contains(_ px: Int, _ py: Int) -> Bool {
        px >= x && px < x + w && py >= y && py < y + h
    }
}

struct ChromeWindowState: Codable {
    var bounds: ScreenRect
    var tabURLs: [String]
    var activeURL: String?
}

struct ClaudeWindowState: Codable {
    var bounds: ScreenRect
    var url: String?
    var title: String?
}

struct Workspace: Codable, Identifiable {
    var id: UUID
    var name: String
    var displayKey: String
    var chromeWindows: [ChromeWindowState]
    var claudeWindows: [ClaudeWindowState]
    /// Every other app's windows on this display, front-most first. Optional for older files.
    var otherWindows: [AppWindowState]?
    /// The display's full visibility stack across all apps, front-most first.
    var stack: [AppWindowState]?
    var savedAt: Date
}

struct StoreFile: Codable {
    var workspaces: [Workspace] = []
    /// displayKey -> id of the workspace currently active on that display
    var active: [String: UUID] = [:]
}

/// Saved workspaces, persisted as JSON in `~/Library/Application Support/Sigil/workspaces.json`.
/// Mutated from the main thread (menu actions) and from `WorkspaceSwitcher.queue`, so every
/// access goes through a lock.
final class WorkspaceStore {
    static let shared = WorkspaceStore(
        directory: applicationSupport.appendingPathComponent("Sigil", isDirectory: true),
        legacyFile: applicationSupport.appendingPathComponent("WorkspaceManager/workspaces.json")
    )

    private static var applicationSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    private var data = StoreFile()
    private let url: URL
    private let lock = NSLock()

    /// - Parameter legacyFile: the standalone Workspace Manager app's store. If Sigil has no
    ///   store of its own yet, this one is copied in once so existing workspaces carry over.
    ///   The original is left untouched.
    init(directory: URL, legacyFile: URL? = nil) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent("workspaces.json")
        if let legacyFile, !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.copyItem(at: legacyFile, to: url)
        }
        load()
    }

    /// Where a store file that could not be read was moved to, if that happened at launch.
    private(set) var unreadableBackup: URL?

    /// Display keys whose active workspace was set during this launch (not carried over from
    /// an earlier one).
    private var activatedThisLaunch: Set<String> = []

    /// True when something is at the store's path that could neither be read nor moved aside.
    /// Nothing is saved then: overwriting it could destroy the user's workspaces.
    private(set) var isReadOnly = false

    private func load() {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        guard let raw = try? Data(contentsOf: url) else {
            isReadOnly = true
            Log.write("workspaces: \(url.lastPathComponent) exists but cannot be opened; workspaces will not be saved")
            return
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        do {
            data = try dec.decode(StoreFile.self, from: raw)
        } catch {
            // Never save over a file we could not read: it may hold every workspace the user
            // has. Move it aside so the next save starts a new file and the old one survives.
            let stamp = DateFormatter()
            stamp.locale = Locale(identifier: "en_US_POSIX")
            stamp.dateFormat = "yyyyMMdd-HHmmss"
            let backup = url.deletingLastPathComponent()
                .appendingPathComponent("workspaces.unreadable-\(stamp.string(from: Date())).json")
            do {
                try FileManager.default.moveItem(at: url, to: backup)
                unreadableBackup = backup
                Log.write("workspaces: store could not be read (\(error)); kept as \(backup.lastPathComponent)")
            } catch let moveError {
                isReadOnly = true
                Log.write("workspaces: store could not be read and could not be moved aside: \(moveError)")
            }
        }
    }

    /// Whether the workspace marked active on this display was entered during this launch. A
    /// marker left from an earlier launch says nothing about what is on screen now.
    func wasActivatedThisLaunch(_ displayKey: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return activatedThisLaunch.contains(displayKey)
    }

    /// Caller must hold `lock`.
    private func save() {
        guard !isReadOnly else { return }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        do {
            try enc.encode(data).write(to: url, options: .atomic)
        } catch {
            Log.write("workspaces: could not save the store: \(error)")
        }
    }

    func workspaces(for displayKey: String) -> [Workspace] {
        lock.lock(); defer { lock.unlock() }
        return data.workspaces.filter { $0.displayKey == displayKey }.sorted { $0.name < $1.name }
    }

    func activeWorkspace(for displayKey: String) -> Workspace? {
        lock.lock(); defer { lock.unlock() }
        guard let id = data.active[displayKey] else { return nil }
        return data.workspaces.first { $0.id == id }
    }

    func upsert(_ ws: Workspace) {
        lock.lock(); defer { lock.unlock() }
        if let i = data.workspaces.firstIndex(where: { $0.id == ws.id }) {
            data.workspaces[i] = ws
        } else {
            data.workspaces.append(ws)
        }
        save()
    }

    func delete(id: UUID) {
        lock.lock(); defer { lock.unlock() }
        data.workspaces.removeAll { $0.id == id }
        for (k, v) in data.active where v == id { data.active.removeValue(forKey: k) }
        save()
    }

    func setActive(_ id: UUID?, for displayKey: String) {
        lock.lock(); defer { lock.unlock() }
        if let id {
            data.active[displayKey] = id
            activatedThisLaunch.insert(displayKey)
        } else {
            data.active.removeValue(forKey: displayKey)
            activatedThisLaunch.remove(displayKey)
        }
        save()
    }
}
