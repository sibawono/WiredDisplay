import Foundation
import Network
import WDProtocol
import WDSession
import WDTransport
import XCTest

/// P1-155: releasing a dispatch timer that was never resumed traps in
/// libdispatch. The host crashed this way when Wi-Fi closed during a send
/// (switching from Wi-Fi to USB-C).
final class NWFramedConnectionLifecycleTests: XCTestCase {
    private func makeConnection(port: NWEndpoint.Port = 9, onClose: @escaping @Sendable (String) -> Void = { _ in }) -> NWFramedConnection {
        NWFramedConnection(endpoint: .hostPort(host: "127.0.0.1", port: port), sessionID: 1,
                           onFrame: { _, _ in }, onClose: onClose)
    }

    /// `start()` after `close()` drops its dial timer without running it.
    func testStartAfterCloseDoesNotTrap() {
        let connection = makeConnection()
        connection.close("closed before start")
        connection.start()
        XCTAssertTrue(connection.isClosed)
    }

    /// Frames sent while another thread closes the connection: each drain
    /// that loses the race drops its write timer without running it.
    func testCloseDuringSendsDoesNotTrap() throws {
        let listener = try NWListener(using: NWFramedConnection.tcpParameters(), on: .any)
        let ready = expectation(description: "listener ready")
        let accepted = LockedList<NWConnection>()
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.newConnectionHandler = { incoming in
            accepted.append(incoming)
            incoming.start(queue: .global()) // accepts, never reads: the sender backs up
        }
        listener.start(queue: DispatchQueue(label: "test.lifecycle.listener"))
        defer {
            listener.cancel()
            accepted.forEach { $0.cancel() }
        }
        wait(for: [ready], timeout: 5)
        let port = try XCTUnwrap(listener.port)

        for round in 0..<20 {
            let closed = expectation(description: "closed \(round)")
            let connection = makeConnection(port: port) { _ in closed.fulfill() }
            connection.start()
            let payload = [UInt8](repeating: UInt8(round), count: 64 * 1024)
            let senders = DispatchGroup()
            for _ in 0..<4 {
                DispatchQueue.global().async(group: senders) {
                    for _ in 0..<50 { _ = connection.send(.control, payload: [1, 2, 3]) }
                    for _ in 0..<20 { _ = connection.sendVideo(payload, isKeyframe: true, timestampNanos: nil) }
                }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(round % 5)) {
                connection.close("closed during sends")
            }
            senders.wait()
            wait(for: [closed], timeout: 5)
        }
    }
}

private final class LockedList<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [T] = []
    func append(_ item: T) { lock.withLock { items.append(item) } }
    func forEach(_ body: (T) -> Void) { lock.withLock { items }.forEach(body) }
}
