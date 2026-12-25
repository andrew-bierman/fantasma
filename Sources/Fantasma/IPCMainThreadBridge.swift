import Dispatch
import Foundation

/// Runs an IPC request on the main thread while a socket worker waits.
///
/// Queued work is claimed exactly once: either the main thread starts it, or
/// the expired wait withdraws it. A request reported as "not run" therefore
/// never runs later, so a scripted retry cannot apply it twice.
enum IPCMainThreadBridge {
    typealias Scheduler = @Sendable (@escaping @Sendable () -> Void) -> Void

    /// How long a request may sit queued. Together with `finishTimeout` this
    /// stays below the shortest client timeout (5 s) so the client reads the
    /// real answer.
    static let claimTimeout: TimeInterval = 3
    /// Extra wait once the main thread has started the work.
    static let finishTimeout: TimeInterval = 1

    /// - Parameters:
    ///   - notRun: returned when the work was withdrawn before it started.
    ///   - stillRunning: returned when the work started but has not finished.
    static func run(
        claimTimeout: TimeInterval = IPCMainThreadBridge.claimTimeout,
        finishTimeout: TimeInterval = IPCMainThreadBridge.finishTimeout,
        schedule: Scheduler = { work in DispatchQueue.main.async { work() } },
        notRun: IPCResponse,
        stillRunning: IPCResponse,
        work: @escaping @Sendable () -> IPCResponse
    ) -> IPCResponse {
        let ticket = Ticket()
        schedule {
            guard ticket.claim() else { return }
            ticket.finish(work())
        }
        if let response = ticket.wait(claimTimeout) { return response }
        if ticket.withdraw() { return notRun }
        return ticket.wait(finishTimeout) ?? stillRunning
    }

    private final class Ticket: @unchecked Sendable {
        private enum State {
            case queued
            case claimed
            case withdrawn
        }

        private let lock = NSLock()
        private let done = DispatchSemaphore(value: 0)
        private var state = State.queued
        private var response: IPCResponse?

        func claim() -> Bool { leaveQueue(for: .claimed) }

        func withdraw() -> Bool { leaveQueue(for: .withdrawn) }

        func finish(_ result: IPCResponse) {
            lock.lock()
            response = result
            lock.unlock()
            done.signal()
        }

        func wait(_ timeout: TimeInterval) -> IPCResponse? {
            _ = done.wait(timeout: .now() + timeout)
            lock.lock()
            defer { lock.unlock() }
            return response
        }

        private func leaveQueue(for next: State) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard state == .queued else { return false }
            state = next
            return true
        }
    }
}
