import Foundation
import Synchronization

/// The pipe to Tinycast. A reply resumes the call that waits for it; the rest arrives on `messages`.
nonisolated final class Tinycast: Sendable {
    private struct State {
        var revision = 0
        var lastRequest = 0
        var isClosed = false
        var waiting: [Int: CheckedContinuation<ExtensionWire.Value?, any Error>] = [:]
    }

    /// Ends when Tinycast closes the pipe.
    let messages: AsyncStream<ExtensionWire.ToExtension>
    private let output: FileHandle
    private let state = Mutex(State())

    init(input: FileHandle, output: FileHandle) {
        self.output = output
        let (messages, arrived) = AsyncStream.makeStream(of: ExtensionWire.ToExtension.self)
        self.messages = messages
        Thread.detachNewThread { [self] in
            do {
                while let message = try PipeFraming.read(
                    ExtensionWire.ToExtension.self, from: input, maximum: ExtensionWire.maximumFrameBytes)
                {
                    if case .reply(let reply) = message {
                        let call = state.withLock { $0.waiting.removeValue(forKey: reply.id) }
                        call?.resume(with: reply.result.mapError { $0 as any Error })
                    } else {
                        arrived.yield(message)
                    }
                }
            } catch {
                log("Couldn't read a message: \(error)")
            }
            let waiting = state.withLock { state in
                state.isClosed = true
                defer { state.waiting = [:] }
                return state.waiting.values
            }
            waiting.forEach { $0.resume(throwing: CancellationError()) }
            arrived.finish()
        }
    }

    /// A list that is too big for one message loses its end.
    func render(_ list: ExtensionUI.List) {
        // Written under the lock, so revisions reach Tinycast in order.
        state.withLock { state in
            state.revision += 1
            var list = list
            while write(.render(.init(revision: state.revision, ui: .list(list)))) == .tooBig, list.loseHalf() {}
        }
    }

    func send(_ message: ExtensionWire.ToMainApp) {
        state.withLock { _ in _ = write(message) }
    }

    @discardableResult
    func call(_ call: ExtensionWire.HostCall) async throws -> ExtensionWire.Value? {
        try await withCheckedThrowingContinuation { waiter in
            state.withLock { state in
                let id = state.lastRequest + 1
                guard !state.isClosed, write(.request(.init(id: id, call: call))) == .sent else {
                    return waiter.resume(throwing: CancellationError())
                }
                state.lastRequest = id
                state.waiting[id] = waiter
            }
        }
    }

    private enum Outcome { case sent, tooBig, failed }

    @discardableResult
    private func write(_ message: ExtensionWire.ToMainApp) -> Outcome {
        do {
            try PipeFraming.write(message, to: output, maximum: ExtensionWire.maximumFrameBytes)
            return .sent
        } catch {
            log("Couldn't send a message: \(error)")
            return (error as? CocoaError)?.code == .coderInvalidValue ? .tooBig : .failed
        }
    }

    /// Tinycast Dev shows stderr under Settings > Extensions > Live Logs.
    private func log(_ text: String) {
        try? FileHandle.standardError.write(contentsOf: Data("\(text)\n".utf8))
    }
}

nonisolated extension ExtensionUI.List {
    /// Drops the second half of the rows. False when there are none.
    fileprivate mutating func loseHalf() -> Bool {
        let count = sections.reduce(0) { $0 + $1.items.count }
        var left = count / 2
        for index in sections.indices {
            sections[index].items.removeLast(max(0, sections[index].items.count - left))
            left -= sections[index].items.count
        }
        sections.removeAll(where: \.items.isEmpty)
        return count > 0
    }
}
