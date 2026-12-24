import Core
import Foundation
import Network

/// Serves the API to programs on this Mac only. Runs for as long as the app is open.
@MainActor
public final class Server: ObservableObject {
    public enum State: Equatable { case starting, running(URL), failed(String) }

    @Published public private(set) var state = State.starting
    public let accessKey: String
    /// Tells local programs where the API is and which key to use. Only this user can read it.
    public let connectionFile: URL
    public nonisolated static let usualPort: UInt16 = 4747

    private let router: Router
    private var listener: NWListener?
    private nonisolated let queue = DispatchQueue(label: "specboard.api")

    public init(store: Store) {
        connectionFile = store.fileURL.deletingLastPathComponent().appendingPathComponent("api.json")
        let saved = (try? Data(contentsOf: connectionFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: String]
        // The key stays the same between launches, so programs that saved it keep working.
        accessKey = saved?["key"].flatMap { $0.count >= 32 ? $0 : nil }
            ?? (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
        router = Router(store: store, accessKey: accessKey)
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
            state = .failed(error.localizedDescription)
        }
    }

    private func listenerChanged(to new: NWListener.State, usedPort: UInt16) {
        switch new {
        case .ready:
            guard let port = listener?.port?.rawValue, let url = URL(string: "http://127.0.0.1:\(port)/v1") else { return }
            do {
                try writeConnectionFile(url)
                state = .running(url)
            } catch {
                listener?.cancel()
                state = .failed(error.localizedDescription)
            }
        case .failed(let error):
            listener?.cancel()
            // Another program has the usual port: take any free one. The connection file says which.
            if usedPort != 0 { start(port: 0) } else { state = .failed(error.localizedDescription) }
        default: break
        }
    }

    private func writeConnectionFile(_ url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: ["url": url.absoluteString, "key": accessKey],
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        guard FileManager.default.createFile(atPath: connectionFile.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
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
                    let bytes = self.router.respond(to: request).encoded()
                    self.send(bytes, on: connection)
                }
            case .refused(let response):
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
