import Network
import XCTest
@testable import Swapper

final class RelaySocketTests: XCTestCase {
    func testSendsHeadersEchoesTextAndReconnectsAfterDisconnect() async throws {
        let server = try await EchoServer()
        defer { server.stop() }
        let socket = RelaySocket(url: server.url)
        socket.request.setValue("Bearer test", forHTTPHeaderField: "Authorization")

        for round in 1...2 {
            let connected = expectation(description: "connected \(round)")
            socket.onConnect = { connected.fulfill() }
            socket.connect()
            socket.connect()
            await fulfillment(of: [connected], timeout: 5)
            XCTAssertTrue(socket.isConnected)

            let written = expectation(description: "written \(round)")
            let echoed = expectation(description: "echoed \(round)")
            socket.onText = { XCTAssertEqual($0, "hello \(round)"); echoed.fulfill() }
            socket.write(string: "hello \(round)") { written.fulfill() }
            await fulfillment(of: [written, echoed], timeout: 5)

            let closed = expectation(description: "closed \(round)")
            socket.onDisconnect = { XCTAssertNil($0); closed.fulfill() }
            socket.disconnect()
            XCTAssertFalse(socket.isConnected)
            socket.disconnect()
            await fulfillment(of: [closed], timeout: 5)
        }
        XCTAssertEqual(server.headers["authorization"], "Bearer test")
        XCTAssertEqual(server.headers["origin"], "ws://127.0.0.1")
    }

    func testServerCloseReportsOneDisconnect() async throws {
        let server = try await EchoServer()
        defer { server.stop() }
        let socket = RelaySocket(url: server.url)
        let connected = expectation(description: "connected")
        let closed = expectation(description: "closed")
        socket.onConnect = { connected.fulfill() }
        socket.onDisconnect = { _ in closed.fulfill() }
        socket.connect()
        await fulfillment(of: [connected], timeout: 5)

        socket.write(string: "close", completion: nil)
        await fulfillment(of: [closed], timeout: 5)
        XCTAssertFalse(socket.isConnected)
    }

    func testRefusedConnectionReportsTheErrorAndCanRetry() async throws {
        let server = try await EchoServer()
        let url = server.url
        server.stop()
        let socket = RelaySocket(url: url)
        socket.onConnect = { XCTFail("Nothing is listening") }

        for attempt in 1...2 {
            let failed = expectation(description: "failed \(attempt)")
            socket.onDisconnect = { XCTAssertNotNil($0); failed.fulfill() }
            socket.connect()
            await fulfillment(of: [failed], timeout: 10)
            XCTAssertFalse(socket.isConnected)
        }
        socket.write(string: "dropped") { XCTFail("Not connected") }
    }
}

private final class EchoServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "relay-socket-tests")
    private var connections = [NWConnection]()
    private let received = Headers()

    private final class Headers: @unchecked Sendable {
        var values = [String: String]()
    }

    var url: URL { URL(string: "ws://127.0.0.1:\(listener.port!.rawValue)")! }
    var headers: [String: String] { queue.sync { received.values } }

    init() async throws {
        let options = NWProtocolWebSocket.Options()
        options.setClientRequestHandler(queue) { [received] _, headers in
            for header in headers { received.values[header.name.lowercased()] = header.value }
            return .init(status: .accept, subprotocol: nil)
        }
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connections.append(connection)
            connection.start(queue: queue)
            read(connection)
        }
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready: ready.resume()
                case .failed(let error): ready.resume(throwing: error)
                default: return
                }
                listener.stateUpdateHandler = nil
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener.cancel()
        queue.sync { connections.forEach { $0.cancel() } }
    }

    private func read(_ connection: NWConnection) {
        connection.receiveMessage { [weak self] data, context, _, error in
            guard let self, let data, let context, error == nil else { return }
            if data == Data("close".utf8) { return connection.cancel() }
            connection.send(content: data, contentContext: context, completion: .idempotent)
            read(connection)
        }
    }
}
