import Foundation

/// The screen of a command that lists pages.
final class PageList {
    enum Kind: String {
        case tabs = "cloud-tabs"
        case everything = "search-all"
        case history = "search-history"
        case bookmarks = "search-bookmarks"
        case readingList = "reading-list"

        var placeholder: String {
            switch self {
            case .tabs: "Search tabs"
            case .everything: "Search tabs, bookmarks and history"
            case .history: "Search history"
            case .bookmarks: "Search bookmarks"
            case .readingList: "Search the Reading List"
            }
        }
    }

    private enum Verb: String {
        case show, open, openWindow, copyAddress, copyTitle, copyLink, close, searchWeb, openPermissions, reload
    }

    private typealias Item = ExtensionUI.List.Item

    private let kind: Kind
    private let start: ExtensionWire.Start
    private let files: SafariFiles
    private let browser: Browser
    private let icons: SiteIcons
    private var tinycast: Tinycast { browser.tinycast }

    private var tabs: [Entry] = []
    private var saved: [Entry] = []
    private var problems: [Item] = []
    private var query = ""
    private var folder = ""
    /// Everything shown so far: an action can come from the list before the last search.
    private var shown: [String: Entry] = [:]

    init(_ kind: Kind, _ start: ExtensionWire.Start, files: SafariFiles, browser: Browser) {
        self.kind = kind
        self.start = start
        self.files = files
        self.browser = browser
        icons = SiteIcons(files: files, dataFolder: start.dataFolder)
    }

    func close() { icons.clear() }

    // MARK: - Reading

    func reload() async {
        problems = []
        if kind == .tabs || kind == .everything {
            tabs = await localTabs()
            if start.preferences["icloud-tabs"] == .bool(true) {
                tabs += read(into: &problems) { try files.cloudTabs() }
            }
        }
        switch kind {
        case .everything, .bookmarks: saved = read(into: &problems) { try files.bookmarks() }
        case .readingList:
            saved = read(into: &problems) {
                try files.readingList(grouped: isOn("group-by-status"), hidesRead: isOn("hide-read"))
            }
        case .tabs, .history: break
        }
        render()
    }

    private func localTabs() async -> [Entry] {
        do {
            try await browser.allow(opening: false)
            return try browser.tabs()
        } catch ExtensionWire.HostCallError.applicationUnavailable {
            return []
        } catch ExtensionWire.HostCallError.permissionOff {
            problems.append(
                problem(
                    "Tinycast may not control Safari", "Allow it in System Settings > Privacy & Security > Automation",
                    []))
        } catch {
            problems.append(problem("Couldn't read the open tabs", error.explanation ?? "\(error)", []))
        }
        return []
    }

    /// What can't be read gets a row of its own, so the rest stays usable.
    private func read(into problems: inout [Item], _ source: () throws -> [Entry]) -> [Entry] {
        do {
            return try source()
        } catch {
            let row =
                error is SafariFiles.NeedsFullDiskAccess
                ? problem(
                    "Tinycast needs Full Disk Access", "macOS keeps Safari's data from it",
                    [action(.openPermissions, "Open Permissions", "lock.shield")])
                : problem("Couldn't read Safari's data", error.explanation ?? "\(error)", [])
            if !problems.contains(row) { problems.append(row) }
            return []
        }
    }

    private func isOn(_ preference: String) -> Bool { start.commandPreferences?[preference] == .bool(true) }

    // MARK: - Showing

    private func render() {
        var problems = problems
        let searches = query.contains { !$0.isWhitespace }
        var found: [(title: String, entries: [Entry])]
        switch kind {
        case .tabs: found = grouped(tabs)
        case .bookmarks, .readingList: found = grouped(saved.filter { folder.isEmpty || $0.section == folder })
        case .history: found = grouped(read(into: &problems) { try files.history(matching: query) }, matched: true)
        case .everything:
            let open = tabs.matching(query)
            found = [("Open Tabs", open)]
            if searches {
                let visits = read(into: &problems) { try files.history(matching: query) }
                found = [
                    ("Open Tabs", Array(open.prefix(6))), ("Bookmarks", Array(saved.matching(query).prefix(6))),
                    ("History", Array(visits.prefix(8))),
                ]
            }
        }
        icons.find(for: found.flatMap(\.entries))
        var sections = found.filter { !$0.entries.isEmpty }.map { title, entries in
            ExtensionUI.List.Section(
                title: title, subtitle: kind == .tabs ? entries.count.tabs : nil, items: entries.map(item))
        }
        if searches && (kind == .tabs || kind == .everything) { sections.append(.init(items: [webSearch])) }
        if !problems.isEmpty { sections.append(.init(items: problems)) }
        tinycast.render(
            .init(sections: sections, handlesSearch: true, searchPlaceholder: kind.placeholder, filter: folders))
    }

    /// Sections keep the order they have without a search.
    private func grouped(_ entries: [Entry], matched: Bool = false) -> [(title: String, entries: [Entry])] {
        let sections = Dictionary(grouping: matched ? entries : entries.matching(query), by: \.section)
        var titles: [String] = []
        for entry in entries where !titles.contains(entry.section) { titles.append(entry.section) }
        return titles.map { ($0, sections[$0] ?? []) }
    }

    private var folders: ExtensionUI.Filter? {
        guard kind == .bookmarks else { return nil }
        var names: [String] = []
        for entry in saved where !names.contains(entry.section) { names.append(entry.section) }
        return .init(
            title: "Folder", options: [.init(id: "", title: "All Folders")] + names.map { .init(id: $0, title: $0) })
    }

    private func item(_ entry: Entry) -> Item {
        // An address can be megabytes long. It is the title of a page without one, and every action repeats the ID.
        let id = "\(entry.id.hashValue)"
        let title = String(entry.name.unicodeScalars.prefix(1000))
        shown[id] = entry
        var accessories: [ExtensionUI.List.Accessory] = entry.host.isEmpty ? [] : [.text(entry.host)]
        if kind == .readingList, let date = entry.date { accessories.append(.date(date)) }
        return .init(
            id: id, title: title, image: icons.image(for: entry), accessories: accessories,
            actions: actions(for: entry, id))
    }

    private func actions(for entry: Entry, _ id: String) -> [ExtensionUI.Action] {
        var actions =
            entry.place != nil
            ? [action(.show, "Switch to Tab", "macwindow", on: id)]
            : [
                action(.open, "Open in Safari", "safari", on: id),
                action(.openWindow, "Open in New Window", "macwindow.badge.plus", on: id),
            ]
        if !entry.address.isEmpty {
            actions += [
                action(.copyAddress, "Copy Address", "doc.on.doc", on: id, ".", [.option, .command]),
                action(.copyTitle, "Copy Title", "doc.on.doc", on: id, ".", [.shift, .command]),
                action(.copyLink, "Copy as Markdown Link", "link", on: id, ".", [.control, .command]),
            ]
        }
        if entry.place != nil {
            actions.append(action(.close, "Close Tab", "xmark", on: id, "x", [.control]))
        }
        return actions + [action(.reload, "Reload", "arrow.clockwise", "r", [.command])]
    }

    private var webSearch: Item {
        .init(
            id: "web", title: "Search the Web for “\(query)”", image: .symbol("magnifyingglass"),
            actions: [action(.searchWeb, "Search in Safari", "magnifyingglass", on: query)])
    }

    private func problem(_ title: String, _ advice: String, _ actions: [ExtensionUI.Action]) -> Item {
        .init(
            id: title, title: title, subtitle: advice, image: .symbol("exclamationmark.triangle"),
            actions: actions + [action(.reload, "Try Again", "arrow.clockwise", "r", [.command])])
    }

    private func action(
        _ verb: Verb, _ title: String, _ symbol: String, on subject: String? = nil, _ key: String? = nil,
        _ modifiers: [ExtensionUI.Shortcut.Modifier] = []
    ) -> ExtensionUI.Action {
        .init(
            id: subject.map { "\(verb.rawValue) \($0)" } ?? verb.rawValue, title: title, image: .symbol(symbol),
            shortcut: key.map { .init(key: $0, modifiers: modifiers) })
    }

    // MARK: - Acting

    func handle(_ event: ExtensionWire.Event) async {
        switch event.input {
        case .search(let text, let filter):
            guard text != query || (filter ?? "") != folder else { return }
            query = text
            folder = filter ?? ""
            render()
        case .action(let id):
            let parts = id.split(separator: " ", maxSplits: 1).map(String.init)
            guard let verb = parts.first.flatMap(Verb.init) else { return }
            do {
                try await perform(verb, on: parts.count > 1 ? parts[1] : "")
            } catch {
                if let explanation = error.explanation { _ = try? await tinycast.call(.showHUD(explanation)) }
            }
        case .loadImage(let id, let site?):
            tinycast.send(.image(.init(id: id, screenToken: event.screenToken, path: icons.picture(of: site))))
        default: break
        }
    }

    private func perform(_ verb: Verb, on subject: String) async throws {
        switch verb {
        case .reload: return await reload()
        case .openPermissions:
            try await tinycast.call(.openPermissionSettings)
            return
        case .searchWeb: return try await openSafari("searchWeb", subject)
        default: break
        }
        guard let entry = shown[subject] else { return }
        switch verb {
        case .show:
            guard let place = entry.place else { return }
            try await tinycast.call(.closePalette)
            if try !browser.show(entry, at: place) { try await tinycast.call(.showHUD("That tab has moved or closed.")) }
        case .close:
            guard let place = entry.place else { return }
            if try !browser.close(entry, at: place) { try await tinycast.call(.showHUD("That tab has moved or closed.")) }
            await reload()
        case .open: try await openSafari("openPage", entry.address)
        case .openWindow: try await openSafari("openWindow", entry.address)
        case .copyAddress: try await copy(entry.address, "the address")
        case .copyTitle: try await copy(entry.name, "the title")
        case .copyLink: try await copy(entry.markdown, "the link")
        case .reload, .openPermissions, .searchWeb: break
        }
    }

    /// Asks first, because Tinycast answers no more questions once the palette is closed.
    private func openSafari(_ handler: String, _ text: String) async throws {
        try await browser.allow(opening: true)
        try await tinycast.call(.closePalette)
        _ = try browser.run(handler, [.init(string: text)])
    }

    private func copy(_ text: String, _ what: String) async throws {
        try await tinycast.call(.copy(text: text))
        try await tinycast.call(.closePalette)
        try await tinycast.call(.showHUD("Copied \(what)"))
    }
}
