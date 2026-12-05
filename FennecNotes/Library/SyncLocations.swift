import Foundation

/// Where the library lives. Syncing is done by whatever service owns that folder
/// (iCloud Drive, Google Drive for desktop, Nextcloud, Syncthing, …), so the app needs no accounts.
struct LibraryLocation: Identifiable, Hashable {
    enum Kind: String { case local, iCloud, googleDrive, cloudStorage, custom }

    var kind: Kind
    var name: String
    var detail: String
    var url: URL
    /// In the App Store version (sandboxed) the app may only use folders the user picked.
    /// Such places are offered, but choosing one opens a folder dialog to confirm it.
    var needsPick = false
    var id: String { url.path }

    var symbol: String {
        switch kind {
        case .local: return "internaldrive"
        case .iCloud: return "icloud"
        case .googleDrive, .cloudStorage: return "externaldrive.badge.icloud"
        case .custom: return "folder"
        }
    }
}

enum SyncLocations {
    static let folderName = "FennecNotes"
    private static let defaultsKey = "libraryPath"
    private static let bookmarkKey = "libraryBookmark"

    /// Running inside the App Sandbox (App Store build)?
    static let isSandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil

    /// The user's real home folder (in the sandbox, `homeDirectoryForCurrentUser` is the app's container).
    static var realHome: URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    static var localDefault: URL {
        URL.applicationSupportDirectory.appending(path: "FennecNotes/Library", directoryHint: .isDirectory)
    }

    /// The folder whose security scope is open for this run of the app.
    private static var accessedURL: URL?

    /// The library folder the user chose (local by default). Folders outside the app's own area
    /// are remembered as a security-scoped bookmark, so the sandboxed app can open them again.
    static var current: URL {
        get {
            if let data = UserDefaults.standard.data(forKey: bookmarkKey) {
                var stale = false
                if let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope],
                                      relativeTo: nil, bookmarkDataIsStale: &stale) {
                    if accessedURL != url {
                        accessedURL?.stopAccessingSecurityScopedResource()
                        _ = url.startAccessingSecurityScopedResource()
                        accessedURL = url
                    }
                    if stale, let fresh = try? url.bookmarkData(options: [.withSecurityScope]) {
                        UserDefaults.standard.set(fresh, forKey: bookmarkKey)
                    }
                    return url
                }
            }
            if let path = UserDefaults.standard.string(forKey: defaultsKey) {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
            return localDefault
        }
        set {
            UserDefaults.standard.set(newValue.path, forKey: defaultsKey)
            if newValue.standardizedFileURL == localDefault.standardizedFileURL {
                UserDefaults.standard.removeObject(forKey: bookmarkKey)
            } else if let data = try? newValue.bookmarkData(options: [.withSecurityScope]) {
                UserDefaults.standard.set(data, forKey: bookmarkKey)
            }
        }
    }

    /// Detects places the user can sync through. Returns the suggested FennecNotes folder inside each.
    /// In the sandbox other folders can't be looked into, so the usual places are offered as
    /// suggestions that the user confirms in a folder dialog.
    static func detect() -> [LibraryLocation] {
        let fm = FileManager.default
        let home = realHome
        var result = [LibraryLocation(kind: .local, name: String(localized: "Nur auf diesem Mac"), detail: String(localized: "Keine Synchronisation"), url: localDefault)]

        if isSandboxed {
            let iCloud = home.appending(path: "Library/Mobile Documents/com~apple~CloudDocs", directoryHint: .isDirectory)
            result.append(LibraryLocation(kind: .iCloud, name: "iCloud Drive", detail: "iCloud Drive › \(folderName)",
                                          url: iCloud.appending(path: folderName, directoryHint: .isDirectory), needsPick: true))
            result.append(LibraryLocation(kind: .cloudStorage, name: String(localized: "Google Drive, OneDrive, Dropbox …"),
                                          detail: String(localized: "Ordner im jeweiligen Laufwerk wählen"),
                                          url: home.appending(path: "Library/CloudStorage/\(folderName)", directoryHint: .isDirectory),
                                          needsPick: true))
            if !result.contains(where: { $0.url.standardizedFileURL == current.standardizedFileURL }) {
                result.append(describe(current))
            }
            return result
        }

        // iCloud Drive (needs "iCloud Drive" turned on in System Settings).
        let iCloud = home.appending(path: "Library/Mobile Documents/com~apple~CloudDocs", directoryHint: .isDirectory)
        if fm.fileExists(atPath: iCloud.path) {
            result.append(LibraryLocation(kind: .iCloud, name: "iCloud Drive", detail: "iCloud Drive › \(folderName)",
                                          url: iCloud.appending(path: folderName, directoryHint: .isDirectory)))
        }

        // File Provider based services: Google Drive for desktop, OneDrive, Dropbox, Nextcloud (newer versions), Box, …
        let cloudStorage = home.appending(path: "Library/CloudStorage", directoryHint: .isDirectory)
        if let entries = try? fm.contentsOfDirectory(at: cloudStorage, includingPropertiesForKeys: nil) {
            for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let raw = entry.lastPathComponent
                if raw.hasPrefix("GoogleDrive-") {
                    let account = String(raw.dropFirst("GoogleDrive-".count))
                    // Google Drive shows "My Drive" (or a localized name) as the synced root.
                    let myDrive = (try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: [.isDirectoryKey]))?
                        .first { ["My Drive", "Meine Ablage"].contains($0.lastPathComponent) } ?? entry
                    result.append(LibraryLocation(kind: .googleDrive, name: "Google Drive", detail: "\(account) › \(myDrive.lastPathComponent) › \(folderName)",
                                                  url: myDrive.appending(path: folderName, directoryHint: .isDirectory)))
                } else {
                    let label = raw.split(separator: "-").first.map(String.init) ?? raw
                    result.append(LibraryLocation(kind: .cloudStorage, name: label, detail: "\(raw) › \(folderName)",
                                                  url: entry.appending(path: folderName, directoryHint: .isDirectory)))
                }
            }
        }

        // Classic sync clients that use a plain folder in the home directory.
        for name in ["Nextcloud", "ownCloud", "Seafile", "Sync", "Syncthing"] {
            let folder = home.appending(path: name, directoryHint: .isDirectory)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue {
                result.append(LibraryLocation(kind: .custom, name: name, detail: "~/\(name) › \(folderName)",
                                              url: folder.appending(path: folderName, directoryHint: .isDirectory)))
            }
        }
        return result
    }

    static func describe(_ url: URL) -> LibraryLocation {
        if url.standardizedFileURL == localDefault.standardizedFileURL {
            return LibraryLocation(kind: .local, name: String(localized: "Nur auf diesem Mac"), detail: String(localized: "Keine Synchronisation"), url: url)
        }
        let path = url.path
        if path.contains("/Library/Mobile Documents/com~apple~CloudDocs") {
            let rest = path.components(separatedBy: "com~apple~CloudDocs").last ?? ""
            return LibraryLocation(kind: .iCloud, name: "iCloud Drive",
                                   detail: "iCloud Drive" + rest.replacingOccurrences(of: "/", with: " › "), url: url)
        }
        if path.contains("/Library/CloudStorage/GoogleDrive-") {
            return LibraryLocation(kind: .googleDrive, name: "Google Drive", detail: url.lastPathComponent, url: url)
        }
        if path.contains("/Library/CloudStorage/") {
            return LibraryLocation(kind: .cloudStorage, name: String(localized: "Cloud-Laufwerk"), detail: url.lastPathComponent, url: url)
        }
        if !isSandboxed, let match = detect().first(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) {
            return match
        }
        let home = realHome.path
        let shown = path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
        return LibraryLocation(kind: .custom, name: url.lastPathComponent, detail: shown, url: url)
    }

    /// Moves (or merges) the library to a new place, then makes it current.
    static func moveLibrary(from old: URL, to new: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: new, withIntermediateDirectories: true)
        if fm.fileExists(atPath: old.path), old.standardizedFileURL != new.standardizedFileURL {
            for item in try fm.contentsOfDirectory(at: old, includingPropertiesForKeys: nil) {
                let target = FileIO.uniqueURL(new.appending(path: item.lastPathComponent))
                try FileIO.move(item, to: target)
            }
        }
        current = new
    }
}
