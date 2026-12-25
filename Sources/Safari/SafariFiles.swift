import CryptoKit
import Foundation
import SQLite3

/// What Safari keeps on disk. macOS lets only apps with Full Disk Access read it.
struct SafariFiles: Sendable {
    struct NeedsFullDiskAccess: Error {}

    let home: URL

    /// The tabs on the user's other devices.
    func cloudTabs() throws -> [Entry] {
        try rows(
            in: "Library/Containers/com.apple.Safari/Data/Library/Safari/CloudTabs.db",
            """
            SELECT t.tab_uuid, d.device_name, t.title, t.url
            FROM cloud_tabs t JOIN cloud_tab_devices d ON t.device_uuid = d.device_uuid
            WHERE d.device_name <> ? ORDER BY d.device_name
            """, [Host.current().localizedName ?? ""]
        ).map { Entry(id: "cloud \($0[0])", section: $0[1], title: $0[2], address: $0[3]) }
    }

    /// The last hundred pages visited that have every word of `text` in the title or the address.
    func history(matching text: String) throws -> [Entry] {
        let words = text.split(whereSeparator: \.isWhitespace).map {
            "%" + $0.replacing(/[%_\\]/) { "\\\($0.output)" } + "%"
        }
        let conditions = words.indices.map {
            #"AND (i.url LIKE ?\#($0 + 1) ESCAPE '\' OR v.title LIKE ?\#($0 + 1) ESCAPE '\')"#
        }
        // SQLite takes the other columns of a group from the row that has the MAX.
        return try rows(
            in: "Library/Safari/History.db",
            """
            SELECT i.url, v.title, MAX(v.visit_time)
            FROM history_visits v JOIN history_items i ON v.history_item = i.id
            WHERE v.redirect_destination IS NULL \(conditions.joined(separator: " "))
            GROUP BY i.id ORDER BY 3 DESC LIMIT 100
            """, words
        ).map {
            let date = Date(timeIntervalSinceReferenceDate: Double($0[2]) ?? 0)
            return Entry(
                id: "visit \($0[0])", section: Self.day.string(from: date), title: $0[1], address: $0[0], date: date)
        }
    }

    func bookmarks() throws -> [Entry] {
        func entries(in folder: [String: Any], named name: String) -> [Entry] {
            Self.children(of: folder).flatMap { child -> [Entry] in
                let title = child["Title"] as? String ?? ""
                if title == Self.readingList { return [] }
                guard let address = child["URLString"] as? String else {
                    return entries(in: child, named: Self.folderNames[title] ?? title)
                }
                // A bookmarklet acts on the page it is clicked on, so there is nothing to open.
                return address.hasPrefix("javascript:") ? [] : [Self.entry(child, "bookmark", in: name)]
            }
        }
        return entries(in: try plist(), named: "Bookmarks")
    }

    func readingList(grouped: Bool, hidesRead: Bool) throws -> [Entry] {
        let list = Self.children(of: try plist()).first { $0["Title"] as? String == Self.readingList }
        let items = Self.children(of: list ?? [:]).compactMap { item -> Entry? in
            let status = item["ReadingList"] as? [String: Any]
            let isRead = status?["DateLastViewed"] != nil
            if isRead && hidesRead { return nil }
            var entry = Self.entry(item, "reading", in: grouped ? (isRead ? "Read" : "Unread") : "Reading List")
            entry.date = status?["DateAdded"] as? Date
            entry.summary = status?["PreviewText"] as? String ?? ""
            return entry
        }
        .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        return grouped ? ["Unread", "Read"].flatMap { name in items.filter { $0.section == name } } : items
    }

    /// The icon files Safari has for those sites.
    func icons(of sites: Set<String>) throws -> [String: URL] {
        // The character after "/" is "0", so this finds what starts with the site and can use the index.
        let found = try rows(
            in: "Library/Safari/Favicon Cache/favicons.db",
            """
            SELECT value, (
                SELECT uuid FROM page_url
                WHERE url >= value AND url < substr(value, 1, length(value) - 1) || '0' LIMIT 1)
            FROM json_each(?)
            """, [String(decoding: JSONEncoder().encode(sites), as: UTF8.self)])
        let folder = home.appending(path: "Library/Safari/Favicon Cache/favicons")
        return found.reduce(into: [:]) { icons, row in
            let name = Insecure.MD5.hash(data: Data(row[1].utf8)).map { String(format: "%02X", $0) }.joined()
            let file = folder.appending(path: name)
            if FileManager.default.fileExists(atPath: file.path) { icons[row[0]] = file }
        }
    }

    // MARK: - Reading

    private static let readingList = "com.apple.ReadingList"
    private static let folderNames = ["BookmarksBar": "Favorites", "BookmarksMenu": "Bookmarks Menu"]
    private static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateStyle = .full
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    private static func children(of node: [String: Any]) -> [[String: Any]] {
        node["Children"] as? [[String: Any]] ?? []
    }

    private static func entry(_ item: [String: Any], _ kind: String, in section: String) -> Entry {
        let own = (item["ReadingListNonSync"] as? [String: Any])?["Title"] as? String
        let title = own ?? (item["URIDictionary"] as? [String: Any])?["title"] as? String
        let address = item["URLString"] as? String ?? ""
        return Entry(
            id: "\(kind) \(item["WebBookmarkUUID"] as? String ?? UUID().uuidString)", section: section,
            title: title ?? "", address: address)
    }

    private func plist() throws -> [String: Any] {
        guard let file = try readable("Library/Safari/Bookmarks.plist") else { return [:] }
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil)
        return plist as? [String: Any] ?? [:]
    }

    private func rows(in path: String, _ sql: String, _ arguments: [String]) throws -> [[String]] {
        guard let file = try readable(path) else { return [] }
        var database: OpaquePointer?
        var statement: OpaquePointer?
        defer {
            sqlite3_finalize(statement)
            sqlite3_close(database)
        }
        var rows: [[String]] = []
        var status = sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READONLY, nil)
        sqlite3_busy_timeout(database, 1000)
        if status == SQLITE_OK { status = sqlite3_prepare_v2(database, sql, -1, &statement, nil) }
        if status == SQLITE_OK {
            let copies = unsafeBitCast(-1, to: sqlite3_destructor_type.self)  // SQLITE_TRANSIENT
            for (index, argument) in arguments.enumerated() {
                sqlite3_bind_text(statement, Int32(index + 1), argument, -1, copies)
            }
            status = sqlite3_step(statement)
            while status == SQLITE_ROW {
                rows.append(
                    (0..<sqlite3_column_count(statement)).map {
                        sqlite3_column_text(statement, $0).map { String(cString: $0) } ?? ""
                    })
                status = sqlite3_step(statement)
            }
        }
        guard status == SQLITE_DONE else {
            throw ExtensionWire.HostCallError.failure(message: "SQLite: \(String(cString: sqlite3_errmsg(database)))")
        }
        return rows
    }

    /// Nil when Safari never made the file. An unreadable one means macOS keeps it from Tinycast.
    private func readable(_ path: String) throws -> URL? {
        let file = home.appending(path: path)
        let descriptor = open(file.path, O_RDONLY)
        guard descriptor < 0 else {
            close(descriptor)
            return file
        }
        guard errno == ENOENT else { throw NeedsFullDiskAccess() }
        return nil
    }
}
