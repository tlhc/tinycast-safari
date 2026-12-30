import AppKit
import Foundation
import Testing

@testable import Safari

@Suite(.serialized) struct CommandTests {
    private let window: [(id: Int32, tabs: [FakeSafari.Tab])] = [
        (7, [("Notes [draft]", "https://notes.example.org/"), ("Other", "https://other.example.org/")])
    ]

    @Test(arguments: [
        ("copy-to-clipboard", "https://notes.example.org/", "Copied the address"),
        ("copy-title-as-link-to-clipboard", #"[Notes \[draft\]](https://notes.example.org/)"#, "Copied the link"),
    ])
    func copiesTheCurrentTab(command: String, text: String, hud: String) async throws {
        let tinycast = FakeTinycast(FakeSafari(window))
        try tinycast.start(command)
        try tinycast.allowSafari()
        try tinycast.expect(.copy(text: text))
        try tinycast.expectFinish(hud)
    }

    @Test func addsTheCurrentTabToTheReadingList() async throws {
        let tinycast = FakeTinycast(FakeSafari(window))
        try tinycast.start("add-to-reading-list")
        try tinycast.allowSafari()
        try tinycast.expectFinish("Added to the Reading List")
        #expect(tinycast.safari.log == ["currentPage", "addToReadingList https://notes.example.org/"])
    }

    @Test func closesTheOtherTabsOfTheWindowItLookedAt() async throws {
        let tinycast = FakeTinycast(FakeSafari(window))
        try tinycast.start("close-other-tabs")
        try tinycast.allowSafari()
        try tinycast.expectFinish("Closed 1 tab")
        #expect(tinycast.safari.log == ["currentPage", "closeOtherTabs 7"])
    }

    @Test func anEmptyTabInFrontCanStayAlone() async throws {
        let window = FakeSafari([(3, [(nil, nil), ("Other", "https://other.example.org/")])])
        for (command, hud) in [("close-other-tabs", "Closed 1 tab"), ("copy-to-clipboard", "Safari has no page open.")] {
            let tinycast = FakeTinycast(window)
            try tinycast.start(command)
            try tinycast.allowSafari()
            try tinycast.expectFinish(hud)
        }
    }

    @Test func aNewWindowStartsSafari() async throws {
        let tinycast = FakeTinycast()
        try tinycast.start("new-window")
        try tinycast.allowSafari(asking: true)
        try tinycast.expectFinish(nil)
        #expect(tinycast.safari.log == ["newWindow"])
    }

    @Test func withoutAWindowThereIsNothingToCopy() async throws {
        let tinycast = FakeTinycast()
        try tinycast.start("copy-to-clipboard")
        try tinycast.allowSafari()
        try tinycast.expectFinish("Safari has no page open.")
    }

    @Test func withoutSafariItIsNotStarted() async throws {
        let tinycast = FakeTinycast()
        try tinycast.start("copy-to-clipboard")
        try tinycast.expect(
            .automationTarget(bundleID: "com.apple.Safari", requestPermission: false),
            reply: .failure(.applicationUnavailable))
        try tinycast.expectFinish("Safari isn't open.")
        #expect(tinycast.safari.log.isEmpty)
    }

    @Test func theManifestIsValidAndEveryCommandExists() async throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let manifest = try ExtensionManifest.validated(from: Data(contentsOf: root.appending(path: "extension.json")))
        let symbol = try #require(manifest.icon.symbol)
        #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil)
        for command in manifest.commands {
            let tinycast = FakeTinycast(FakeSafari(window))
            try tinycast.start(command.name)
            var message = try tinycast.receive()
            var copies = false
            while case .request(let request) = message {
                if case .copy = request.call { copies = true }
                try tinycast.send(.reply(.init(id: request.id, result: .success(nil))))
                message = try tinycast.receive()
            }
            switch message {
            case .render: #expect(command.mode == .view, "\(command.name)")
            case .finish:
                let acts = tinycast.safari.log.contains { !["listTabs", "currentPage"].contains($0) }
                #expect(command.mode == .noView && (copies || acts), "\(command.name) does nothing")
            default: Issue.record("\(command.name) answered \(message)")
            }
        }
    }

    @Test @MainActor func theScriptCompiles() {
        var error: NSDictionary?
        let compiles = Browser.script.compileAndReturnError(&error)
        #expect(compiles, "\(error ?? [:])")
    }
}
