import Foundation

enum Extension {
    /// Runs the command that Tinycast starts, until it says stop.
    static func run(on tinycast: Tinycast, files: SafariFiles, script: @escaping Browser.Script) async {
        let browser = Browser(tinycast: tinycast, run: script)
        var list: PageList?
        defer { list?.close() }
        for await message in tinycast.messages {
            switch message {
            case .start(let start):
                if let kind = PageList.Kind(rawValue: start.command) {
                    list = PageList(kind, start, files: files, browser: browser)
                    await list?.reload()
                } else {
                    tinycast.send(.finish(.init(hud: await perform(start.command, in: browser))))
                }
            case .event(let event): await list?.handle(event)
            case .stop: return
            case .screen, .reply: break
            }
        }
    }

    /// Returns what to tell the user.
    private static func perform(_ command: String, in browser: Browser) async -> String? {
        do {
            try await browser.allow(opening: command == "new-window")
            if command == "new-window" {
                _ = try browser.run("newWindow", [])
                return nil
            }
            guard let page = try browser.currentPage(), let window = page.place?.window else {
                return "Safari has no page open."
            }
            if command == "close-other-tabs" {
                let closed = Int(try browser.run("closeOtherTabs", [.init(int32: window)]).int32Value)
                return closed > 0 ? "Closed \(closed.tabs)" : "No other tabs to close"
            }
            guard !page.address.isEmpty else { return "Safari has no page open." }
            switch command {
            case "add-to-reading-list":
                _ = try browser.run("addToReadingList", [.init(string: page.address)])
                return "Added to the Reading List"
            case "copy-to-clipboard":
                try await browser.tinycast.call(.copy(text: page.address))
                return "Copied the address"
            case "copy-title-as-link-to-clipboard":
                try await browser.tinycast.call(.copy(text: page.markdown))
                return "Copied the link"
            default: return nil
            }
        } catch {
            return error.explanation
        }
    }
}

extension Error {
    /// Nil when the user closed the list meanwhile, which needs no words.
    var explanation: String? {
        switch self as? ExtensionWire.HostCallError {
        case .applicationUnavailable: "Safari isn't open."
        case .permissionOff: "Tinycast may not control Safari."
        case .failure(let message): message
        default: nil
        }
    }
}

extension Int {
    var tabs: String { self == 1 ? "1 tab" : "\(self) tabs" }
}
