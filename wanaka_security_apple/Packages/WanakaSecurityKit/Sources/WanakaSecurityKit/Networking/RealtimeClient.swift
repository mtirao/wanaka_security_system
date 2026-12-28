import Foundation

public enum RealtimeConnectionState: Sendable, Equatable {
    case disconnected
    case connecting
    case connected
}

/// Resilient WebSocket client connecting to `/api/wanaka/ws?token=<jwt>` with automatic
/// exponential-backoff reconnect (1s -> 30s).
public actor RealtimeClient {
    private let session: URLSession
    private var listenTask: Task<Void, Never>?
    private var activeSocket: URLSessionWebSocketTask?
    private let decoder: JSONDecoder

    public init(session: URLSession = .shared) {
        self.session = session
        self.decoder = WanakaDateCoding.makeDecoder()
    }

    public func start(
        baseURL: URL,
        token: String,
        onStateChange: @escaping @Sendable (RealtimeConnectionState) async -> Void,
        onEvent: @escaping @Sendable (RealtimeEvent) async -> Void
    ) {
        stop()
        guard let wsURL = WanakaDateCoding.makeWebSocketURL(baseURL: baseURL, token: token) else {
            return
        }

        let urlSession = self.session
        let jsonDecoder = self.decoder

        listenTask = Task {
            var backoffSeconds: UInt64 = 1

            while !Task.isCancelled {
                await onStateChange(.connecting)
                let socket = urlSession.webSocketTask(with: wsURL)
                self.setActiveSocket(socket)
                socket.resume()

                do {
                    while !Task.isCancelled {
                        let message = try await socket.receive()
                        backoffSeconds = 1
                        let data: Data
                        switch message {
                        case .string(let text):
                            data = Data(text.utf8)
                        case .data(let raw):
                            data = raw
                        @unknown default:
                            continue
                        }
                        if let event = try? jsonDecoder.decode(RealtimeEvent.self, from: data) {
                            if case .connected = event {
                                await onStateChange(.connected)
                            }
                            await onEvent(event)
                        }
                    }
                } catch {
                    socket.cancel(with: .goingAway, reason: nil)
                }

                self.setActiveSocket(nil)
                await onStateChange(.disconnected)

                if Task.isCancelled { break }
                try? await Task.sleep(for: .seconds(backoffSeconds))
                backoffSeconds = min(30, backoffSeconds * 2)
            }
        }
    }

    public func stop() {
        listenTask?.cancel()
        listenTask = nil
        activeSocket?.cancel(with: .normalClosure, reason: nil)
        activeSocket = nil
    }

    private func setActiveSocket(_ socket: URLSessionWebSocketTask?) {
        self.activeSocket = socket
    }
}
