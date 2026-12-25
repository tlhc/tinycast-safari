import Carbon
import Foundation

/// Safari itself, through its scripting interface.
struct Browser {
    typealias Script = (_ handler: String, _ arguments: [NSAppleEventDescriptor]) throws -> NSAppleEventDescriptor

    static let bundleID = "com.apple.Safari"

    let tinycast: Tinycast
    let run: Script

    /// Makes sure Tinycast may control Safari, which macOS asks the user about once.
    /// Unless this may open Safari, it fails when Safari isn't running.
    func allow(opening: Bool) async throws {
        do {
            try await tinycast.call(.automationTarget(bundleID: Self.bundleID, requestPermission: opening))
        } catch ExtensionWire.HostCallError.permissionOff where !opening {
            try await tinycast.call(.automationTarget(bundleID: Self.bundleID, requestPermission: true))
        }
    }

    func tabs() throws -> [Entry] {
        try run("listTabs", []).items.flatMap { window -> [Entry] in
            guard let id = window.atIndex(1)?.int32Value, let addresses = window.atIndex(2)?.items,
                let titles = window.atIndex(3)?.items
            else { return [] }
            return zip(addresses, titles).enumerated().map { index, tab in
                let place = Entry.Place(window: id, position: Int32(index + 1), count: Int32(titles.count))
                let address = tab.0.text
                return Entry(
                    id: "tab \(id) \(index + 1) \(address)", section: "This Mac", title: tab.1.text,
                    address: address, place: place)
            }
        }
    }

    /// The tab in front, and the window it is in.
    func currentPage() throws -> Entry? {
        let page = try run("currentPage", [])
        guard let window = page.atIndex(1)?.int32Value else { return nil }
        return Entry(
            id: "", section: "", title: page.atIndex(3)?.text ?? "", address: page.atIndex(2)?.text ?? "",
            place: .init(window: window, position: 0, count: 0))
    }

    /// Both are false when the tab is no longer at its place or shows another page.
    func show(_ tab: Entry, at place: Entry.Place) throws -> Bool {
        try run(
            "showTab", [.init(int32: place.window), .init(int32: place.position), .init(string: tab.address)]
        ).booleanValue
    }

    /// Also false when the window has gained or lost tabs: another tab with the same page may have moved up.
    func close(_ tab: Entry, at place: Entry.Place) throws -> Bool {
        try run(
            "closeTab",
            [
                .init(int32: place.window), .init(int32: place.position), .init(string: tab.address),
                .init(int32: place.count),
            ]
        ).booleanValue
    }

    /// Runs the handlers below. Text reaches them as arguments, so none of it can turn into code.
    static func execute(
        _ handler: String, _ arguments: [NSAppleEventDescriptor]
    ) throws -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kASAppleScriptSuite), eventID: AEEventID(kASSubroutineEvent),
            targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
        let list = NSAppleEventDescriptor.list()
        for argument in arguments { list.insert(argument, at: 0) }  // 0 appends.
        event.setParam(.init(string: handler.lowercased()), forKeyword: AEKeyword(keyASSubroutineName))
        event.setParam(list, forKeyword: AEKeyword(keyDirectObject))
        var error: NSDictionary?
        let result = script.executeAppleEvent(event, error: &error)
        if let error {
            let message = error[NSAppleScript.errorMessage] as? String ?? "Safari didn't answer."
            throw ExtensionWire.HostCallError.failure(message: message)
        }
        return result
    }

    static let script = NSAppleScript(
        source: """
            on listTabs()
                set found to {}
                tell application id "\(bundleID)"
                    repeat with w in windows
                        -- Settings and other windows have no tabs.
                        try
                            set end of found to {id of w, URL of every tab of w, name of every tab of w}
                        end try
                    end repeat
                end tell
                return found
            end listTabs

            on currentPage()
                tell application id "\(bundleID)"
                    repeat with w in windows
                        try
                            set t to current tab of w
                            return {id of w, URL of t, name of t}
                        end try
                    end repeat
                end tell
                return {}
            end currentPage

            on findTab(windowID, position, address)
                if application id "\(bundleID)" is not running then return missing value
                tell application id "\(bundleID)"
                    try
                        set t to tab position of window id windowID
                        set found to URL of t
                        if found is missing value then set found to ""
                        considering case
                            if found is address then return t
                        end considering
                    end try
                end tell
                return missing value
            end findTab

            on showTab(windowID, position, address)
                set t to findTab(windowID, position, address)
                if t is missing value then return false
                tell application id "\(bundleID)"
                    set w to window id windowID
                    if miniaturized of w then set miniaturized of w to false
                    set current tab of w to t
                    set index of w to 1
                    activate
                end tell
                return true
            end showTab

            on closeTab(windowID, position, address, total)
                set t to findTab(windowID, position, address)
                if t is missing value then return false
                tell application id "\(bundleID)"
                    if (count of tabs of window id windowID) is not total then return false
                    close t
                end tell
                return true
            end closeTab

            on closeOtherTabs(windowID)
                tell application id "\(bundleID)"
                    set w to window id windowID
                    set kept to index of current tab of w
                    set total to count of tabs of w
                    if total > 1 then close (every tab of w whose index is not kept)
                    return total - 1
                end tell
            end closeOtherTabs

            on openPage(address)
                tell application id "\(bundleID)"
                    open location address
                    activate
                end tell
            end openPage

            on openWindow(address)
                tell application id "\(bundleID)"
                    make new document with properties {URL:address}
                    activate
                end tell
            end openWindow

            on newWindow()
                tell application id "\(bundleID)"
                    make new document
                    activate
                end tell
            end newWindow

            on searchWeb(terms)
                set opened to false
                tell application id "\(bundleID)"
                    -- Without a tab of its own, the search would replace the page in front.
                    repeat with w in windows
                        try
                            tell w to set current tab to (make new tab)
                            set index of w to 1
                            set opened to true
                            exit repeat
                        end try
                    end repeat
                    if not opened then make new document
                    search the web in current tab of window 1 for terms
                    activate
                end tell
            end searchWeb

            on addToReadingList(address)
                tell application id "\(bundleID)" to add reading list item address
            end addToReadingList
            """)!
}

extension NSAppleEventDescriptor {
    fileprivate var items: [NSAppleEventDescriptor] {
        numberOfItems > 0 ? (1...numberOfItems).compactMap(atIndex) : []
    }

    /// Empty for `missing value`, which a new tab has as its address.
    fileprivate var text: String {
        descriptorType == typeType ? "" : stringValue ?? ""
    }
}
