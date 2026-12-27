import AppKit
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
///
/// Ağ işi kendi seri kuyruğunda (``ApprovalSocket``) yürür; MainActor'a yalnız
/// istek, düşme ve dinleyici durumu gelir. Dinleyici düşerse artan beklemeyle
/// yeniden kurulur; uyanışta soket kaybolmuşsa hemen.
@MainActor
public final class ApprovalServer {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    /// Soket yolu. Kanca betiği de aynı yolu kullanır.
    public nonisolated static var socketURL: URL {
        EdgelarkPaths.applicationSupport.appendingPathComponent("agent.sock")
    }

    /// Yeniden kurma denemeleri arasındaki en uzun bekleme (sn).
    nonisolated static let maximumRestartDelay: TimeInterval = 60

    /// `attempt`. yeniden kurma denemesinden önceki bekleme: 1, 2, 4 … 60 sn.
    nonisolated static func restartDelay(attempt: Int) -> TimeInterval {
        min(maximumRestartDelay, pow(2, Double(max(0, min(attempt, 16)))))
    }

    /// Yeni istek geldi. Kapanış, kararla çağrılmalıdır (bir kez).
    public var onRequest: ((PermissionRequestPayload, UUID, @escaping @MainActor (ApprovalDecision) -> Void) -> Void)?
    /// İstemci karar beklemeden ayrıldı.
    public var onCancel: ((UUID) -> Void)?

    /// Dinleyici hazır ve bağlantı kabul ediyor mu?
    public private(set) var isListening = false

    private let socketURL: URL
    private let socket: ApprovalSocket
    /// `start()` çağrıldı, `stop()` çağrılmadı: düşen dinleyici yeniden kurulur.
    private var wantsListening = false
    private var restartAttempt = 0
    private var restartTask: Task<Void, Never>?
    private var wakeObserver: (any NSObjectProtocol)?

    public init(socketURL: URL = ApprovalServer.socketURL) {
        self.socketURL = socketURL
        self.socket = ApprovalSocket(socketURL: socketURL)
        // Olaylar ana kuyruğa **sırayla** taşınır: bir isteğin düşmesi, isteğin
        // kendisinden önce işlenmesin.
        socket.onEvent = { [weak self] event in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.handle(event) }
            }
        }
    }

    public func start() {
        guard !wantsListening else { return }
        wantsListening = true
        restartAttempt = 0
        observeWake()
        socket.start()
    }

    public func stop() {
        wantsListening = false
        restartTask?.cancel()
        restartTask = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        isListening = false
        socket.stop()
    }

    // MARK: Dinleyici durumu

    private func handle(_ event: ApprovalSocket.Event) {
        switch event {
        case .ready:
            isListening = true
            restartAttempt = 0
            EdgelarkLog.ui.info("Approval socket listening")
        case .failed(let reason):
            isListening = false
            EdgelarkLog.ui.error("Approval socket went down: \(reason, privacy: .public)")
            scheduleRestart()
        case .request(let payload, let id):
            deliver(payload, id: id)
        case .dropped(let id):
            onCancel?(id)
        }
    }

    /// Düşen dinleyiciyi artan beklemeyle yeniden kurar. Kurulamadığı sürece
    /// kanca betiği bağlanamaz ve sessizce çıkar; soru terminalde sorulur.
    private func scheduleRestart() {
        guard wantsListening, restartTask == nil else { return }
        let delay = Self.restartDelay(attempt: restartAttempt)
        restartAttempt += 1
        restartTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.restartTask = nil
            guard self.wantsListening else { return }
            EdgelarkLog.ui.info("Rebuilding approval socket")
            self.socket.restart()
        }
    }

    /// Uyanıştan sonra: dinleyici düşmüşse ya da soket dosyası kaybolmuşsa
    /// beklemeden yeniden kurulur.
    func handleWake() {
        guard wantsListening else { return }
        let socketMissing = !FileManager.default.fileExists(atPath: socketURL.path)
        guard !isListening || socketMissing else { return }
        restartTask?.cancel()
        restartTask = nil
        restartAttempt = 0
        isListening = false
        EdgelarkLog.ui.info("Wake: rebuilding approval socket")
        socket.restart()
    }

    private func observeWake() {
        guard wakeObserver == nil else { return }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleWake() }
        }
    }

    // MARK: İstek

    private func deliver(_ payload: PermissionRequestPayload, id: UUID) {
        let socket = socket
        guard let onRequest else {
            // Dinleyen yok: karar vermeyiz, terminal sorar.
            socket.respond(to: id, status: "200 OK", body: ApprovalDecision.passToTerminal.responseBody)
            return
        }
        var answered = false
        onRequest(payload, id) { decision in
            guard !answered else { return }
            answered = true
            socket.respond(to: id, status: "200 OK", body: decision.responseBody)
        }
    }
}

// MARK: - Soket

/// ``ApprovalServer``'ın ağ tarafı. Bütün durumu kendi seri kuyruğunda yaşar;
/// dışarıya yalnız ``Event`` verir.
nonisolated final class ApprovalSocket: @unchecked Sendable {
    enum Event: Sendable {
        case ready
        case failed(String)
        case request(PermissionRequestPayload, UUID)
        case dropped(UUID)
    }

    /// `start()`'tan önce bir kez atanır.
    var onEvent: (@Sendable (Event) -> Void)?

    private let socketURL: URL
    private let queue = DispatchQueue(label: "com.hamzacakmak.edgelark.approvals", qos: .userInitiated)
    // Aşağıdakilere yalnız `queue` üzerinden dokunulur.
    private var listener: NWListener?
    private var connections: [UUID: NWConnection] = [:]

    init(socketURL: URL) {
        self.socketURL = socketURL
    }

    func start() {
        queue.async { self.startListener() }
    }

    /// Dinleyiciyi baştan kurar. Açık bağlantılar (bekleyen istekler) etkilenmez.
    func restart() {
        queue.async {
            self.listener?.cancel()
            self.listener = nil
            self.startListener()
        }
    }

    /// Eşzamanlı: döndüğünde dinleyici kapalı, soket dosyası silinmiştir.
    func stop() {
        queue.sync {
            listener?.cancel()
            listener = nil
            connections.values.forEach { $0.cancel() }
            connections.removeAll()
            try? FileManager.default.removeItem(at: socketURL)
        }
    }

    func respond(to id: UUID, status: String, body: Data) {
        queue.async { self.send(on: id, status: status, body: body) }
    }

    // MARK: Dinleyici

    private func startListener() {
        guard listener == nil else { return }
        // Önceki çalışmadan kalan soket dosyası bağlanmayı engeller.
        try? FileManager.default.removeItem(at: socketURL)
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .unix(path: socketURL.path)
        let created: NWListener
        do {
            created = try NWListener(using: parameters)
        } catch {
            onEvent?(.failed(error.localizedDescription))
            return
        }
        created.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        created.stateUpdateHandler = { [weak self, weak created] state in
            guard let self, let created else { return }
            self.listenerStateChanged(state, of: created)
        }
        listener = created
        created.start(queue: queue)
    }

    private func listenerStateChanged(_ state: NWListener.State, of source: NWListener) {
        // Yeniden kurulumdan önceki dinleyicinin geç gelen durumları yok sayılır.
        guard source === listener else { return }
        switch state {
        case .ready:
            // Soket yalnız kullanıcıya açık olsun.
            chmod(socketURL.path, 0o600)
            onEvent?(.ready)
        case .failed(let error), .waiting(let error):
            // Unix soketinde ağ yolu beklenmez; `waiting` de kendiliğinden düzelmez.
            source.cancel()
            listener = nil
            onEvent?(.failed(error.localizedDescription))
        default:
            break
        }
    }

    // MARK: Bağlantı

    private func accept(_ connection: NWConnection) {
        let id = UUID()
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.dropped(id)
            default:
                break
            }
        }
        connection.start(queue: queue)
        receive(on: connection, id: id, buffer: Data())
    }

    private func receive(on connection: NWConnection, id: UUID, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if buffer.count > 4 * 1024 * 1024 {
                self.send(on: id, status: "413 Payload Too Large", body: Data())
                return
            }
            switch HTTPRequestParser.parse(buffer) {
            case .complete(let request):
                self.handle(request, on: connection, id: id)
            case .incomplete where !isComplete && error == nil:
                self.receive(on: connection, id: id, buffer: buffer)
            case .incomplete, .invalid:
                self.send(on: id, status: "400 Bad Request", body: Data())
            }
        }
    }

    private func handle(_ request: HTTPRequestParser.Request, on connection: NWConnection, id: UUID) {
        guard request.method == "POST", request.path == "/v1/permission" else {
            send(on: id, status: "404 Not Found", body: Data())
            return
        }
        guard let payload = try? JSONDecoder().decode(PermissionRequestPayload.self, from: request.body) else {
            // Tanımadığımız biçim: karar vermeyiz, terminal sorar.
            send(on: id, status: "200 OK", body: ApprovalDecision.passToTerminal.responseBody)
            return
        }
        watchForHangup(connection, id: id)
        onEvent?(.request(payload, id))
    }

    /// İstek okundu; istemci kapanırsa (EOF) haber alabilmek için bir okuma daha bekletilir.
    private func watchForHangup(_ connection: NWConnection, id: UUID) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] _, _, isComplete, error in
            guard let self, self.connections[id] != nil else { return }
            if isComplete || error != nil {
                connection.cancel()
            } else {
                self.watchForHangup(connection, id: id)
            }
        }
    }

    private func send(on id: UUID, status: String, body: Data) {
        guard let connection = connections.removeValue(forKey: id) else { return }
        var head = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        if body.isEmpty { head = head.replacingOccurrences(of: "Content-Type: application/json\r\n", with: "") }
        var data = Data(head.utf8)
        data.append(body)
        connection.send(content: data, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func dropped(_ id: UUID) {
        guard connections.removeValue(forKey: id) != nil else { return }
        onEvent?(.dropped(id))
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
