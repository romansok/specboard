import Core
import Foundation
import Network

/// Serves the API to programs on this Mac only. Runs for as long as the app is open.
@MainActor
public final class Server: ObservableObject {
    public enum State: Equatable { case starting, running(URL), failed(String) }

    @Published public private(set) var state = State.starting
    /// Tells local programs where the API is, since the port can change.
    public let connectionFile: URL
    public nonisolated static let usualPort: UInt16 = 4747

    private let router: Router
    private nonisolated let log: Log
    private var listener: NWListener?
    private nonisolated let queue = DispatchQueue(label: "specboard.api")

    public init(store: Store, log: Log = .disabled) {
        self.log = log
        connectionFile = store.fileURL.deletingLastPathComponent().appendingPathComponent("api.json")
        router = Router(store: store)
    }

    public func start(port: UInt16 = usualPort) {
        let parameters = NWParameters.tcp
        // Bound to the loopback address, so other computers can't connect at all.
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port) ?? .any)
        parameters.allowLocalEndpointReuse = true
        do {
            let listener = try NWListener(using: parameters)
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in self?.listenerChanged(to: state, usedPort: port) }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            fail(error)
        }
    }

    private func fail(_ error: Error) {
        listener?.cancel()
        state = .failed(error.localizedDescription)
        log.error("The API is not running", error)
    }

    private func listenerChanged(to new: NWListener.State, usedPort: UInt16) {
        switch new {
        case .ready:
            guard let port = listener?.port?.rawValue, let url = URL(string: "http://127.0.0.1:\(port)/v1") else { return }
            do {
                try writeConnectionFile(url)
                state = .running(url)
                log.info("API running at \(url.absoluteString)")
            } catch {
                fail(error)
            }
        case .failed(let error):
            guard usedPort != 0 else { return fail(error) }
            // Another program has the usual port: take any free one. The connection file says which.
            log.info("Port \(usedPort) is not available, trying another")
            listener?.cancel()
            start(port: 0)
        default: break
        }
    }

    private func writeConnectionFile(_ url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: ["url": url.absoluteString], options: [.prettyPrinted, .withoutEscapingSlashes])
        try data.write(to: connectionFile, options: .atomic)
    }

    // MARK: Connections

    private nonisolated func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        // Frees connections that never finish their request.
        queue.asyncAfter(deadline: .now() + 30) { connection.cancel() }
        receive(connection, Data(), toldToContinue: false)
    }

    private nonisolated func receive(_ connection: NWConnection, _ soFar: Data, toldToContinue: Bool) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [self] chunk, _, ended, error in
            let data = soFar + (chunk ?? Data())
            switch RequestParser.parse(data) {
            case .complete(let request):
                Task { @MainActor in
                    let response = self.router.respond(to: request)
                    // Without the query, which can hold text the person searched for.
                    let entry = "API \(request.method) /\(request.path.joined(separator: "/")): \(response.summary)"
                    if response.status >= 500 { self.log.error(entry) } else { self.log.info(entry) }
                    self.send(response.encoded(), on: connection)
                }
            case .refused(let response):
                log.info("API request refused: \(response.summary)")
                send(response.encoded(), on: connection)
            case .incomplete(let expectsContinue):
                guard !ended, error == nil else { return connection.cancel() }
                if expectsContinue, !toldToContinue {
                    connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .contentProcessed { _ in })
                }
                receive(connection, data, toldToContinue: toldToContinue || expectsContinue)
            }
        }
    }

    private nonisolated func send(_ data: Data, on connection: NWConnection) {
        connection.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
    }
}
