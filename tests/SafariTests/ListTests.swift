import Foundation
import ImageIO
import Testing

@testable import Safari

@Suite(.serialized) struct ListTests {
    private let windows: [(id: Int32, tabs: [FakeSafari.Tab])] = [
        (7, [("Tinycast", "https://tinycast.example.org/a"), (nil, nil)]),
        (9, [("Docs", "https://docs.example.org/")]),
    ]

    @Test func tabsOfThisMacComeBeforeOtherDevices() async throws {
        let home = try SafariHome()
        let tinycast = FakeTinycast(FakeSafari(windows), home: home.url)
        try tinycast.start("cloud-tabs", ["icloud-tabs": .bool(true)])
        try tinycast.allowSafari()
        let list = try tinycast.list()
        #expect(list.sections.map(\.title) == ["This Mac", "Phone"])
        #expect(list.sections.map(\.subtitle) == ["3 tabs", "2 tabs"])
        #expect(
            list.items.map(\.title) == [
                "Tinycast", "Untitled", "Docs", "Swift Forums", "https://untitled.example.org/page",
            ])
        #expect(list.items.first?.accessories == [.text("tinycast.example.org")])
        #expect(list.handlesSearch)
        #expect(Set(list.items.map(\.id)).count == list.items.count)
    }

    @Test func otherDevicesCanBeLeftOut() async throws {
        let home = try SafariHome()
        let tinycast = FakeTinycast(FakeSafari(windows), home: home.url)
        try tinycast.start("cloud-tabs", ["icloud-tabs": .bool(false)])
        try tinycast.allowSafari()
        #expect(try tinycast.list().sections.map(\.title) == ["This Mac"])
    }

    @Test func searchingOffersTheWebLast() async throws {
        let tinycast = FakeTinycast(FakeSafari(windows))
        try tinycast.start("cloud-tabs")
        try tinycast.allowSafari()
        _ = try tinycast.list()
        let found = try tinycast.search("docs")
        #expect(found.items.map(\.title) == ["Docs", "Search the Web for “docs”"])
        #expect(try tinycast.search("  ").items.count == 3)
        let nothing = try tinycast.search("say \"hi\"")
        try tinycast.act("Search in Safari", on: nothing.items.first)
        try tinycast.allowSafari(asking: true)
        try tinycast.expect(.closePalette)
        try tinycast.send(.stop(.init(reason: .closed)))
        try await tinycast.settle { $0.safari.log.last == "searchWeb say \"hi\"" }
    }

    @Test func searchingKeepsTheOrderOfTheDevices() async throws {
        let home = try SafariHome()
        let tinycast = FakeTinycast(FakeSafari([(1, [("News", "https://forums.example.org/")])]), home: home.url)
        try tinycast.start("cloud-tabs", ["icloud-tabs": .bool(true)])
        try tinycast.allowSafari()
        _ = try tinycast.list()
        #expect(try tinycast.search("forums").items.map(\.title) == ["News", "Swift Forums", "Search the Web for “forums”"])
    }

    @Test func returnBeforeTheSearchIsShownActsOnWhatWasShown() async throws {
        let tinycast = FakeTinycast(FakeSafari(windows))
        try tinycast.start("cloud-tabs")
        try tinycast.allowSafari()
        let before = try tinycast.list()
        #expect(try tinycast.search("docs").item("Tinycast") == nil)
        try tinycast.act("Switch to Tab", on: before.item("Tinycast"))
        try tinycast.expect(.closePalette)
        try await tinycast.settle { $0.safari.log.last == "showTab 7 1 https://tinycast.example.org/a" }
    }

    @Test func returnSwitchesToTheVeryTab() async throws {
        let tinycast = FakeTinycast(FakeSafari(windows))
        try tinycast.start("cloud-tabs")
        try tinycast.allowSafari()
        let list = try tinycast.list()
        #expect(list.items.first?.actions.first?.title == "Switch to Tab")
        try tinycast.act("Switch to Tab", on: list.item("Docs"))
        try tinycast.expect(.closePalette)
        try await tinycast.settle { $0.safari.log.last == "showTab 9 1 https://docs.example.org/" }
    }

    @Test func aTabThatMovedIsReported() async throws {
        let tinycast = FakeTinycast(FakeSafari(windows, refuses: true))
        try tinycast.start("cloud-tabs")
        try tinycast.allowSafari()
        let list = try tinycast.list()
        try tinycast.act("Switch to Tab", on: list.item("Docs"))
        try tinycast.expect(.closePalette)
        try tinycast.expect(.showHUD("That tab has moved or closed."))
    }

    @Test func closingATabListsTheRestAgain() async throws {
        let tinycast = FakeTinycast(FakeSafari(windows))
        try tinycast.start("cloud-tabs")
        try tinycast.allowSafari()
        let list = try tinycast.list()
        try tinycast.act("Close Tab", on: list.item("Tinycast"))
        try tinycast.allowSafari()
        _ = try tinycast.list()
        #expect(tinycast.safari.log == ["listTabs", "closeTab 7 1 https://tinycast.example.org/a 2", "listTabs"])
    }

    /// Tinycast takes no message over 8 MB, and a row repeats its ID in every action.
    @Test func aHugeAddressStaysOutOfTheList() async throws {
        let address = "data:image/png;base64," + String(repeating: "A", count: 200_000)
        let tinycast = FakeTinycast(FakeSafari([(7, [(nil, address)])]))
        try tinycast.start("cloud-tabs")
        try tinycast.allowSafari()
        let list = try tinycast.list()
        #expect(try JSONEncoder().encode(list).count < 10_000)
        try tinycast.act("Copy Address", on: list.items.first)
        try tinycast.expect(.copy(text: address))
    }

    @Test func aSearchFindsPagesThatDidNotFit() async throws {
        let filler = String(repeating: "x", count: 900)
        let tabs: [FakeSafari.Tab] = (1...5000).map { ("Page \($0) \(filler)", "https://example.org/\($0)") }
        let tinycast = FakeTinycast(FakeSafari([(7, tabs)]))
        try tinycast.start("cloud-tabs")
        try tinycast.allowSafari()
        #expect(try tinycast.list().items.count == 2500)
        #expect(try tinycast.search("Page 4999").items.first?.title == "Page 4999 \(filler)")
    }

    @Test func foldersThatDoNotFitCanBeChosen() async throws {
        let home = try SafariHome(folders: 2000)
        let tinycast = FakeTinycast(home: home.url)
        try tinycast.start("search-bookmarks")
        let list = try tinycast.list()
        #expect((500...1500).contains(list.sections.count))
        #expect(!list.items.contains { $0.title.contains("\u{FFFD}") })
        let last = try tinycast.search("", filter: "Folder 1999")
        #expect(last.items.map { $0.title.prefix(4) } == ["1999"])
    }

    @Test func aPageOpensInSafariOrAWindowOfItsOwn() async throws {
        let home = try SafariHome()
        for (title, call) in [("Open in Safari", "openPage"), ("Open in New Window", "openWindow")] {
            let tinycast = FakeTinycast(home: home.url)
            try tinycast.start("search-bookmarks")
            let list = try tinycast.list()
            #expect(list.items.first?.actions.first?.title == "Open in Safari")
            try tinycast.act(title, on: list.item("Swift"))
            try tinycast.allowSafari(asking: true)
            try tinycast.expect(.closePalette)
            try await tinycast.settle { $0.safari.log == ["\(call) https://swift.example.org/"] }
        }
    }

    @Test(arguments: [
        ("Copy Address", "https://tinycast.example.org/a", "Copied the address"),
        ("Copy Title", "Tinycast", "Copied the title"),
        ("Copy as Markdown Link", "[Tinycast](https://tinycast.example.org/a)", "Copied the link"),
    ])
    func copies(title: String, text: String, hud: String) async throws {
        let tinycast = FakeTinycast(FakeSafari(windows))
        try tinycast.start("cloud-tabs")
        try tinycast.allowSafari()
        try tinycast.act(title, on: try tinycast.list().items.first)
        try tinycast.expect(.copy(text: text))
        try tinycast.expect(.closePalette)
        try tinycast.expect(.showHUD(hud))
    }

    @Test func permissionIsAskedForOnlyWhileSafariRuns() async throws {
        let tinycast = FakeTinycast(FakeSafari(windows))
        try tinycast.start("cloud-tabs")
        let question = ExtensionWire.HostCall.automationTarget(bundleID: "com.apple.Safari", requestPermission: false)
        try tinycast.expect(question, reply: .failure(.applicationUnavailable))
        #expect(try tinycast.list().items.isEmpty)
        #expect(tinycast.safari.log.isEmpty)
    }

    @Test func aRefusedPermissionCanBeGrantedLater() async throws {
        let tinycast = FakeTinycast(FakeSafari(windows))
        try tinycast.start("cloud-tabs")
        func refuse(_ asking: Bool) throws {
            try tinycast.expect(
                .automationTarget(bundleID: "com.apple.Safari", requestPermission: asking),
                reply: .failure(.permissionOff))
        }
        try refuse(false)
        try refuse(true)
        let list = try tinycast.list()
        #expect(list.items.map(\.title) == ["Tinycast may not control Safari"])
        try tinycast.act("Try Again", on: list.items.first)
        try tinycast.allowSafari()
        #expect(try tinycast.list().items.count == 3)
    }

    @Test func missingDiskAccessKeepsLocalTabs() async throws {
        let home = try SafariHome()
        let database = home.url.appending(path: "Library/Containers/com.apple.Safari/Data/Library/Safari/CloudTabs.db")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: database.path)
        let tinycast = FakeTinycast(FakeSafari(windows), home: home.url)
        try tinycast.start("cloud-tabs", ["icloud-tabs": .bool(true)])
        try tinycast.allowSafari()
        let list = try tinycast.list()
        #expect(list.items.count == 4)
        #expect(list.items.last?.title == "Tinycast needs Full Disk Access")
        try tinycast.act("Open Permissions", on: list.items.last)
        try tinycast.expect(.openPermissionSettings)
    }

    @Test func historyIsNewestFirstByDay() async throws {
        let home = try SafariHome()
        let tinycast = FakeTinycast(home: home.url)
        try tinycast.start("search-history")
        let list = try tinycast.list()
        #expect(list.items.map(\.title) == ["https://b.example.org/", "Release Notes", "Long Ago"])
        #expect(list.sections.count >= 2)
        #expect(list.sections.first?.title == "Today" || list.sections.first?.title == "Yesterday")
    }

    @Test func historyMatchesEveryWordLiterally() async throws {
        let home = try SafariHome()
        let tinycast = FakeTinycast(home: home.url)
        try tinycast.start("search-history")
        _ = try tinycast.list()
        #expect(try tinycast.search("notes A.EXAMPLE").items.map(\.title) == ["Release Notes"])
        #expect(try tinycast.search("notes b.example").items.isEmpty)
        #expect(try tinycast.search("%25_d").items.map(\.title) == ["Release Notes"])
        #expect(try tinycast.search("a_example").items.isEmpty)
        #expect(try tinycast.search("' OR 1=1 --").items.isEmpty)
    }

    @Test func bookmarksAreGroupedByFolder() async throws {
        let home = try SafariHome()
        let tinycast = FakeTinycast(home: home.url)
        try tinycast.start("search-bookmarks")
        let list = try tinycast.list()
        #expect(list.sections.map(\.title) == ["Favorites", "Tools", "Bookmarks"])
        #expect(list.items.map(\.title) == ["Swift", "中文论坛", "https://loose.example.org/", "Same Address"])
        #expect(Set(list.items.map(\.id)).count == 4)
        #expect(list.filter?.groups.flatMap(\.options).map(\.title) == ["All Folders", "Favorites", "Tools", "Bookmarks"])
        #expect(try tinycast.search("", filter: "Tools").items.map(\.title) == ["中文论坛"])
        #expect(try tinycast.search("swift", filter: "").items.map(\.title) == ["Swift"])
    }

    @Test(arguments: [true, false]) func iconsComeFromSafarisCache(stops: Bool) async throws {
        let home = try SafariHome()
        let tinycast = FakeTinycast(home: home.url)
        try tinycast.start("search-bookmarks")
        let list = try tinycast.list()
        #expect(list.item("中文论坛")?.image == .symbol("globe"))
        #expect(list.item("https://loose.example.org/")?.image == .symbol("globe"))
        guard case .deferred(let key)? = list.item("Swift")?.image?.source else {
            Issue.record("No icon: \(String(describing: list.item("Swift")?.image))")
            return
        }
        let (id, screen) = (UUID(), UUID())
        try tinycast.send(.event(.init(revision: 1, input: .loadImage(id: id, key: key), screenToken: screen)))
        guard case .image(let reply) = try tinycast.receive() else { throw CocoaError(.coderReadCorrupt) }
        #expect(reply.id == id && reply.screenToken == screen)
        let picture = home.url.appending(path: "data").appending(path: try #require(reply.path))
        let source = try #require(CGImageSourceCreateWithURL(picture as CFURL, nil))
        #expect(CGImageSourceGetType(source) as String? == "public.png")
        #expect(CGImageSourceCreateImageAtIndex(source, 0, nil)?.width == 32)

        // The pictures tell which sites were visited, so they don't outlive the list.
        if stops { try tinycast.send(.stop(.init(reason: .closed))) } else { try tinycast.hangUp() }
        try await tinycast.settle { _ in !FileManager.default.fileExists(atPath: picture.path) }
    }

    @Test func theReadingListSeparatesUnread() async throws {
        let home = try SafariHome()
        let tinycast = FakeTinycast(home: home.url)
        try tinycast.start("reading-list", for: ["group-by-status": .bool(true)])
        let list = try tinycast.list()
        #expect(list.sections.map(\.title) == ["Unread", "Read"])
        #expect(list.items.map(\.title) == ["Unread Today", "Unread Last Week", "Read Last Year"])

        let hiding = FakeTinycast(home: home.url)
        try hiding.start("reading-list", for: ["hide-read": .bool(true)])
        let unread = try hiding.list()
        #expect(unread.sections.map(\.title) == ["Reading List"])
        #expect(unread.items.map(\.title) == ["Unread Today", "Unread Last Week"])
    }

    @Test func searchingEverythingShowsAFewOfEach() async throws {
        let home = try SafariHome()
        let many = (1...9).map { FakeSafari.Tab("Example \($0)", "https://many.example.org/\($0)") }
        let tinycast = FakeTinycast(FakeSafari([(1, many)]), home: home.url)
        try tinycast.start("search-all")
        try tinycast.allowSafari()
        let list = try tinycast.list()
        #expect(list.sections.map(\.title) == ["Open Tabs"])
        #expect(list.items.count == 9)
        let found = try tinycast.search("example.org")
        #expect(found.sections.map(\.title) == ["Open Tabs", "Bookmarks", "History", nil])
        #expect(found.sections.map(\.items.count) == [6, 4, 3, 1])
    }
}

@Test(.timeLimit(.minutes(1))) func aCallThatCannotBeSentFails() async throws {
    let (input, output) = (Pipe(), Pipe())
    let tinycast = Tinycast(input: input.fileHandleForReading, output: output.fileHandleForWriting)
    let huge = String(repeating: "x", count: ExtensionWire.maximumFrameBytes)
    await #expect(throws: (any Error).self) { try await tinycast.call(.copy(text: huge)) }
    try input.fileHandleForWriting.close()
}

extension FakeTinycast {
    /// Waits for something that answers with no message.
    func settle(_ condition: (FakeTinycast) -> Bool) async throws {
        for _ in 0..<200 where !condition(self) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition(self), "\(safari.log)")
    }
}
