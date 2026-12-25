import CryptoKit
import Foundation
import ImageIO

/// A home folder with made-up Safari data in the layout Safari uses.
final class SafariHome: Sendable {
    let url = URL.temporaryDirectory.appending(path: "safari-\(UUID().uuidString)")

    /// `folders` more of them have a single bookmark each, with a title of 4000 bytes.
    init(folders: Int = 0) throws {
        try FileManager.default.createDirectory(
            at: url.appending(path: "data"), withIntermediateDirectories: true)
        let thisMac = (Host.current().localizedName ?? "").replacing("'", with: "''")
        try database(
            "Library/Containers/com.apple.Safari/Data/Library/Safari/CloudTabs.db",
            """
            CREATE TABLE cloud_tab_devices (device_uuid TEXT PRIMARY KEY NOT NULL, device_name TEXT);
            CREATE TABLE cloud_tabs (tab_uuid TEXT PRIMARY KEY NOT NULL, device_uuid TEXT NOT NULL, title TEXT, url TEXT NOT NULL);
            INSERT INTO cloud_tab_devices VALUES ('d1', 'Phone'), ('d2', '\(thisMac)');
            INSERT INTO cloud_tabs VALUES
              ('t1', 'd1', 'Swift Forums', 'https://forums.example.org/'),
              ('t2', 'd1', NULL, 'https://untitled.example.org/page'),
              ('t3', 'd2', 'Open here already', 'https://here.example.org/');
            """)
        let now = Date.now.timeIntervalSinceReferenceDate
        try database(
            "Library/Safari/History.db",
            """
            CREATE TABLE history_items (id INTEGER PRIMARY KEY, url TEXT NOT NULL UNIQUE);
            CREATE TABLE history_visits (id INTEGER PRIMARY KEY, history_item INTEGER NOT NULL, visit_time REAL NOT NULL, title TEXT, redirect_destination INTEGER);
            INSERT INTO history_items VALUES
              (1, 'https://a.example.org/100%25_done'), (2, 'https://b.example.org/'), (3, 'https://c.example.org/moved'),
              (4, 'https://d.example.org/old');
            INSERT INTO history_visits VALUES
              (1, 1, \(now - 60), 'Release Notes', NULL),
              (2, 1, \(now - 90000), 'An Older Title', NULL),
              (3, 2, \(now - 30), NULL, NULL),
              (4, 3, \(now - 10), 'Redirect', 3),
              (5, 4, \(now - 40 * 86400), 'Long Ago', NULL);
            """)
        try database(
            "Library/Safari/Favicon Cache/favicons.db",
            """
            CREATE TABLE page_url (url TEXT NOT NULL UNIQUE, uuid TEXT NOT NULL);
            INSERT INTO page_url VALUES
              ('https://swift.example.org/blog', 'u1'), ('https://forum.example.org.evil.example.com/', 'u1'),
              ('https://loose.example.org/', 'missing');
            """)
        try icon(sizes: [16, 32, 16], for: "u1")
        let more = (0..<folders).map { number -> [String: Any] in
            let title = "\(number) " + String(repeating: "\u{1F600}", count: 1000)
            return ["Title": "Folder \(number)", "Children": [leaf("f\(number)", title, "https://example.org/")]]
        }
        let bookmarks: [String: Any] = [
            "Title": "",
            "Children": [
                ["Title": "History", "WebBookmarkType": "WebBookmarkTypeProxy", "WebBookmarkUUID": "p"],
                [
                    "Title": "BookmarksBar",
                    "Children": [
                        leaf("b1", "Swift", "https://swift.example.org/"),
                        ["Title": "Tools", "Children": [leaf("b2", "中文论坛", "https://forum.example.org/")]],
                        leaf("b3", "Share", "javascript:void(0)"),
                    ],
                ],
                ["Title": "BookmarksMenu", "Children": [[String: Any]]()],
                [
                    "Title": "com.apple.ReadingList",
                    "Children": [
                        reading("r1", "Read Last Year", added: -400, viewed: -399),
                        reading("r2", "Unread Today", added: 0),
                        reading("r3", "Unread Last Week", added: -7),
                    ],
                ],
                // Without an ID of their own.
                leaf(nil, "", "https://loose.example.org/"),
                leaf(nil, "Same Address", "https://loose.example.org/"),
            ] + more,
        ]
        try PropertyListSerialization.data(fromPropertyList: bookmarks, format: .binary, options: 0)
            .write(to: url.appending(path: "Library/Safari/Bookmarks.plist"))
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    /// Safari names the file after the hash of the icon's ID.
    private func icon(sizes: [Int], for id: String) throws {
        let folder = url.appending(path: "Library/Safari/Favicon Cache/favicons")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = Insecure.MD5.hash(data: Data(id.utf8)).map { String(format: "%02X", $0) }.joined()
        guard
            let file = CGImageDestinationCreateWithURL(
                folder.appending(path: name) as CFURL, "com.microsoft.ico" as CFString, sizes.count, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        for size in sizes {
            let context = CGContext(
                data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            guard let image = context?.makeImage() else { throw CocoaError(.fileWriteUnknown) }
            CGImageDestinationAddImage(file, image, nil)
        }
        guard CGImageDestinationFinalize(file) else { throw CocoaError(.fileWriteUnknown) }
    }

    /// In WAL mode and closed again, as Safari leaves its databases when it quits.
    private func database(_ path: String, _ sql: String) throws {
        let file = url.appending(path: path)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let sqlite = Process()
        sqlite.executableURL = URL(filePath: "/usr/bin/sqlite3")
        sqlite.arguments = ["-bail", file.path, "PRAGMA journal_mode=WAL; \(sql)"]
        sqlite.standardOutput = FileHandle.nullDevice
        try sqlite.run()
        sqlite.waitUntilExit()
        guard sqlite.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}

private func leaf(_ id: String?, _ title: String, _ address: String) -> [String: Any] {
    var item: [String: Any] = [
        "WebBookmarkType": "WebBookmarkTypeLeaf", "URLString": address, "URIDictionary": ["title": title],
    ]
    item["WebBookmarkUUID"] = id
    return item
}

private func reading(_ id: String, _ title: String, added: Double, viewed: Double? = nil) -> [String: Any] {
    var item = leaf(id, title, "https://\(id).example.org/")
    var status: [String: Any] = ["DateAdded": Date.now.addingTimeInterval(added * 86400)]
    if let viewed { status["DateLastViewed"] = Date.now.addingTimeInterval(viewed * 86400) }
    item["ReadingList"] = status
    return item
}
