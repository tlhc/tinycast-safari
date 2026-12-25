import Foundation
import Synchronization
import Testing

@testable import Safari

/// Tinycast's end of the pipe, with the extension running at the other.
final class FakeTinycast: Sendable {
    let safari: FakeSafari
    let home: URL
    private let toExtension = Pipe()
    private let fromExtension = Pipe()
    private let running: Task<Void, Never>

    init(_ safari: FakeSafari = FakeSafari(), home: URL = .nowhere) {
        self.safari = safari
        self.home = home
        let input = toExtension.fileHandleForReading
        let output = fromExtension.fileHandleForWriting
        running = Task { @MainActor in
            await Extension.run(
                on: Tinycast(input: input, output: output), files: SafariFiles(home: home),
                script: { try safari.run($0, $1) })
        }
    }

    deinit { running.cancel() }

    func start(
        _ command: String, _ preferences: [String: ExtensionWire.Value] = [:],
        for own: [String: ExtensionWire.Value] = [:]
    ) throws {
        try send(
            .start(
                .init(
                    api: .current, command: command, reason: .user, preferences: preferences,
                    dataFolder: home.appending(path: "data"), locale: "en-US", appearance: .dark,
                    commandPreferences: own)))
    }

    func send(_ message: ExtensionWire.ToExtension) throws {
        try PipeFraming.write(
            message, to: toExtension.fileHandleForWriting, maximum: ExtensionWire.maximumFrameBytes)
    }

    /// As when Tinycast crashes.
    func hangUp() throws { try toExtension.fileHandleForWriting.close() }

    func search(_ text: String, filter: String? = nil) throws -> ExtensionUI.List {
        try send(.event(.init(revision: 1, input: .search(text: text, filterID: filter))))
        return try list()
    }

    func act(_ title: String, on item: ExtensionUI.List.Item?) throws {
        let actions = try #require(item).actions
        let action = try #require(actions.first { $0.title == title }, "No action \(title) in \(actions.map(\.title))")
        try send(.event(.init(revision: 1, input: .action(action.id))))
    }

    /// Fails after five seconds instead of waiting forever.
    func receive() throws -> ExtensionWire.ToMainApp {
        let handle = fromExtension.fileHandleForReading
        var ready = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
        try #require(poll(&ready, 1, 5000) == 1, "Nothing arrived in 5 seconds")
        return try #require(
            try PipeFraming.read(
                ExtensionWire.ToMainApp.self, from: handle, maximum: ExtensionWire.maximumFrameBytes))
    }

    func list() throws -> ExtensionUI.List {
        let message = try receive()
        guard case .render(let render) = message, case .list(let list) = render.ui else {
            Issue.record("Expected a list, got \(message)")
            throw CocoaError(.coderReadCorrupt)
        }
        return list
    }

    func expect(
        _ call: ExtensionWire.HostCall,
        reply: Result<ExtensionWire.Value?, ExtensionWire.HostCallError> = .success(nil)
    ) throws {
        let message = try receive()
        guard case .request(let request) = message else {
            Issue.record("Expected \(call), got \(message)")
            throw CocoaError(.coderReadCorrupt)
        }
        #expect(request.call == call)
        try send(.reply(.init(id: request.id, result: reply)))
    }

    /// Answers the question whether Tinycast may control Safari.
    func allowSafari(asking: Bool = false) throws {
        try expect(.automationTarget(bundleID: "com.apple.Safari", requestPermission: asking))
    }

    func expectFinish(_ hud: String?) throws {
        let message = try receive()
        guard case .finish(let finish) = message else {
            Issue.record("Expected the end, got \(message)")
            throw CocoaError(.coderReadCorrupt)
        }
        #expect(finish.hud == hud)
    }
}

/// Answers the script's handlers from a list of windows and notes what was asked.
final class FakeSafari: Sendable {
    typealias Tab = (title: String?, address: String?)

    private let windows: [(id: Int32, tabs: [Tab])]
    private let refuses: Bool
    private let calls = Mutex<[String]>([])

    init(_ windows: [(id: Int32, tabs: [Tab])] = [], refuses: Bool = false) {
        self.windows = windows
        self.refuses = refuses
    }

    var log: [String] { calls.withLock { $0 } }

    @MainActor func run(_ handler: String, _ arguments: [NSAppleEventDescriptor]) throws -> NSAppleEventDescriptor {
        calls.withLock { $0.append(([handler] + arguments.map { $0.stringValue ?? "?" }).joined(separator: " ")) }
        func text(_ value: String?) -> NSAppleEventDescriptor {
            value.map(NSAppleEventDescriptor.init(string:)) ?? .init(typeCode: 0x6D73_6E67)  // missing value
        }
        func list(_ items: [NSAppleEventDescriptor]) -> NSAppleEventDescriptor {
            let list = NSAppleEventDescriptor.list()
            for item in items { list.insert(item, at: 0) }
            return list
        }
        switch handler {
        case "listTabs":
            return list(
                windows.map { window in
                    list([.init(int32: window.id), list(window.tabs.map { text($0.address) }), list(window.tabs.map { text($0.title) })])
                })
        case "currentPage":
            guard let window = windows.first, let tab = window.tabs.first else { return list([]) }
            return list([.init(int32: window.id), text(tab.address), text(tab.title)])
        case "closeOtherTabs": return .init(int32: Int32((windows.first?.tabs.count ?? 1) - 1))
        default: return .init(boolean: !refuses)
        }
    }
}

extension URL {
    static let nowhere = URL(filePath: "/nonexistent")
}

extension ExtensionUI.List {
    var items: [Item] { sections.flatMap(\.items) }
    func item(_ title: String) -> Item? { items.first { $0.title == title } }
}
