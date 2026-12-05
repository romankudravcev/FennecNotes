import Foundation

extension JSONEncoder {
    static var pretty: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }
}

extension JSONDecoder {
    static var iso: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

/// File access that plays well with iCloud Drive, Google Drive (File Provider) and other sync clients:
/// coordinated reads/writes, atomic replacement, and on-demand download of cloud-only files.
enum FileIO {
    static func read(_ url: URL) throws -> Data {
        requestDownloadIfNeeded(url)
        var result: Result<Data, Error> = .failure(CocoaError(.fileReadUnknown))
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
            result = Result { try Data(contentsOf: readURL) }
        }
        if let coordinationError { throw coordinationError }
        return try result.get()
    }

    static func readString(_ url: URL) throws -> String {
        String(decoding: try read(url), as: UTF8.self)
    }

    static func write(_ data: Data, to url: URL) throws {
        var writeError: Error?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { writeURL in
            do { try data.write(to: writeURL, options: .atomic) } catch { writeError = error }
        }
        if let coordinationError { throw coordinationError }
        if let writeError { throw writeError }
    }

    static func write(_ string: String, to url: URL) throws {
        try write(Data(string.utf8), to: url)
    }

    static func move(_ from: URL, to: URL) throws {
        var moveError: Error?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: from, options: .forMoving,
                                                         writingItemAt: to, options: .forReplacing,
                                                         error: &coordinationError) { a, b in
            do { try FileManager.default.moveItem(at: a, to: b) } catch { moveError = error }
        }
        if let coordinationError { throw coordinationError }
        if let moveError { throw moveError }
    }

    static func modificationDate(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// iCloud Drive can evict files to save space; ask for them before reading.
    static func requestDownloadIfNeeded(_ url: URL) {
        guard let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
              values.isUbiquitousItem == true,
              values.ubiquitousItemDownloadingStatus != .current
        else { return }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
    }

    /// Files sync clients write when two devices edited the same file.
    static func isSyncConflictCopy(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.contains("conflict") || lower.contains("konflikt") || lower.range(of: #" \(\d+\)\."#, options: .regularExpression) != nil
    }

    /// A file or folder name safe on every sync service (no slashes, colons, leading dots, trailing spaces).
    static func safeName(_ raw: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|")
        var name = raw.components(separatedBy: bad).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty { name = String(localized: "Ohne Titel") }
        return String(name.prefix(120))
    }

    /// Returns `url` or, if taken, "name 2", "name 3", …
    static func uniqueURL(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        let dir = url.deletingLastPathComponent()
        var n = 2
        while true {
            var candidate = dir.appending(path: "\(base) \(n)")
            if !ext.isEmpty { candidate = candidate.appendingPathExtension(ext) }
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            n += 1
        }
    }
}
