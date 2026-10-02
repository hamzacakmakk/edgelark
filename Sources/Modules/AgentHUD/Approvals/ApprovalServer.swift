import Foundation
import Network

/// Claude Code'un izin kancasından gelen istekleri dinleyen küçük HTTP sunucusu.
///
/// TCP portu değil **Unix soketi**: dosya kullanıcının kendi dizininde, yalnız
/// ona açık (0600). Port dinleseydik başka bir süreç aynı portu kapıp istekleri
/// karşılayabilir, yani komutlara bizim yerimize "izin ver" diyebilirdi.
///
/// Sözleşme tek uç noktadır: `POST /v1/permission`, gövde Claude Code'un kanca
/// JSON'u. Yanıt kullanıcı karar verene kadar bekletilir (uzun yoklama). Kancayı
/// çalıştıran `curl` kapanırsa (kullanıcı Claude Code'da Esc'e bastı) bağlantı
/// düşer ve istek kuyruktan silinir.
@MainActor
public final class ApprovalServer {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    /// Soket yolu. Kanca betiği de aynı yolu kullanır.
    public nonisolated static var socketURL: URL {
        PerchPaths.applicationSupport.appendingPathComponent("agent.sock")
    }

    /// Yeni istek geldi. Kapanış, kararla çağrılmalıdır (bir kez).
    public var onRequest: ((PermissionRequestPayload, UUID, @escaping @MainActor (ApprovalDecision) -> Void) -> Void)?
    /// İstemci karar beklemeden ayrıldı.
    public var onCancel: ((UUID) -> Void)?

    private var listener: NWListener?
    private var connections: [UUID: NWConnection] = [:]
    private let socketURL: URL

    public init(socketURL: URL = ApprovalServer.socketURL) {
        self.socketURL = socketURL
    }

    public var isListening: Bool { listener != nil }

    public func start() {
        guard listener == nil else { return }
        // Önceki çalışmadan kalan soket dosyası bağlanmayı engeller.
        try? FileManager.default.removeItem(at: socketURL)
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .unix(path: socketURL.path)
        do {
            let listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated { self?.listenerStateChanged(state) }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            PerchLog.ui.error("İzin soketi açılamadı: \(error.localizedDescription, privacy: .public)")
        }
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        connections.values.forEach { $0.cancel() }
        connections.removeAll()
        try? FileManager.default.removeItem(at: socketURL)
    }

    private func listenerStateChanged(_ state: NWListener.State) {
        switch state {
        case .ready:
            // Soket yalnız kullanıcıya açık olsun.
            chmod(socketURL.path, 0o600)
            PerchLog.ui.info("İzin soketi dinleniyor")
        case .failed(let error):
            PerchLog.ui.error("İzin soketi düştü: \(error.localizedDescription, privacy: .public)")
            listener?.cancel()
            listener = nil
        default:
            break
        }
    }

    // MARK: Bağlantı

    private func accept(_ connection: NWConnection) {
        let id = UUID()
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .failed, .cancelled:
                    self?.dropped(id)
                default:
                    break
                }
            }
        }
        connection.start(queue: .main)
        receive(on: connection, id: id, buffer: Data())
    }

    private func receive(on connection: NWConnection, id: UUID, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                var buffer = buffer
                if let data { buffer.append(data) }
                if buffer.count > 4 * 1024 * 1024 {
                    self.respond(on: connection, id: id, status: "413 Payload Too Large", body: Data())
                    return
                }
                switch HTTPRequestParser.parse(buffer) {
                case .complete(let request):
                    self.handle(request, on: connection, id: id)
                case .incomplete where !isComplete && error == nil:
                    self.receive(on: connection, id: id, buffer: buffer)
                case .incomplete, .invalid:
                    self.respond(on: connection, id: id, status: "400 Bad Request", body: Data())
                }
            }
        }
    }

    private func handle(_ request: HTTPRequestParser.Request, on connection: NWConnection, id: UUID) {
        guard request.method == "POST", request.path == "/v1/permission" else {
            respond(on: connection, id: id, status: "404 Not Found", body: Data())
            return
        }
        guard let payload = try? JSONDecoder().decode(PermissionRequestPayload.self, from: request.body) else {
            // Tanımadığımız biçim: karar vermeyiz, terminal sorar.
            respond(on: connection, id: id, status: "200 OK", body: ApprovalDecision.passToTerminal.responseBody)
            return
        }
        watchForHangup(connection, id: id)
        var answered = false
        onRequest?(payload, id) { [weak self] decision in
            guard !answered else { return }
            answered = true
            self?.respond(on: connection, id: id, status: "200 OK", body: decision.responseBody)
        }
    }

    /// İstek okundu; istemci kapanırsa (EOF) haber alabilmek için bir okuma daha bekletilir.
    private func watchForHangup(_ connection: NWConnection, id: UUID) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] _, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, self.connections[id] != nil else { return }
                if isComplete || error != nil {
                    connection.cancel()
                } else {
                    self.watchForHangup(connection, id: id)
                }
            }
        }
    }

    private func respond(on connection: NWConnection, id: UUID, status: String, body: Data) {
        guard connections[id] != nil else { return }
        var head = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        if body.isEmpty { head = head.replacingOccurrences(of: "Content-Type: application/json\r\n", with: "") }
        var data = Data(head.utf8)
        data.append(body)
        connections[id] = nil
        connection.send(content: data, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func dropped(_ id: UUID) {
        guard connections.removeValue(forKey: id) != nil else { return }
        onCancel?(id)
    }
}

// MARK: - HTTP ayrıştırma

/// Yalnız ihtiyacımız kadar HTTP/1.1: istek satırı, `Content-Length`, gövde.
nonisolated enum HTTPRequestParser {
    struct Request: Equatable {
        let method: String
        let path: String
        let body: Data
    }

    enum Result: Equatable {
        case complete(Request)
        case incomplete
        case invalid
    }

    static func parse(_ data: Data) -> Result {
        let separator = Data("\r\n\r\n".utf8)
        guard let range = data.range(of: separator) else { return .incomplete }
        guard let head = String(data: data[data.startIndex..<range.lowerBound], encoding: .utf8) else { return .invalid }
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ") ?? []
        guard parts.count >= 2 else { return .invalid }
        var length = 0
        for line in lines.dropFirst() {
            let pair = line.split(separator: ":", maxSplits: 1)
            if pair.count == 2, pair[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                length = Int(pair[1].trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }
        let bodyStart = range.upperBound
        guard data.distance(from: bodyStart, to: data.endIndex) >= length else { return .incomplete }
        let body = data[bodyStart..<data.index(bodyStart, offsetBy: length)]
        return .complete(Request(method: String(parts[0]), path: String(parts[1]), body: Data(body)))
    }
}
