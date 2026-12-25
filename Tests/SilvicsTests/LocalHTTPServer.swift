import Foundation
import Network

/// 单测用的本机回环 HTTP 服务器。只监听 127.0.0.1 的随机端口，不出公网。
///
/// 给 `ClipWebCapture` 的真实渲染测试和隔离快照视图用：页面、样式表、图片、字体全部由它回。
final class LocalHTTPServer: @unchecked Sendable {

    struct Route {
        var status: Int = 200
        var contentType: String = "text/html; charset=utf-8"
        var headers: [String: String] = [:]
        var body: Data = Data()
        /// 收到请求后既不回响应头也不回正文，用来测超时与取消。
        var stalls: Bool = false

        static func html(_ text: String, status: Int = 200) -> Route {
            Route(status: status, contentType: "text/html; charset=utf-8", body: Data(text.utf8))
        }

        static func css(_ text: String) -> Route {
            Route(contentType: "text/css; charset=utf-8", body: Data(text.utf8))
        }

        static func redirect(to path: String) -> Route {
            Route(status: 302, contentType: "text/plain", headers: ["Location": path], body: Data())
        }

        static func bytes(_ data: Data, contentType: String) -> Route {
            Route(contentType: contentType, body: data)
        }
    }

    private let queue = DispatchQueue(label: "silvics.tests.local-http")
    private var listener: NWListener?
    private var routes: [String: Route]
    private var recorded: [String] = []
    private var connections: [NWConnection] = []
    private var stopped = false

    private(set) var port: UInt16 = 0

    init(routes: [String: Route]) {
        self.routes = routes
    }

    var baseURL: String { "http://127.0.0.1:\(port)" }

    func url(_ path: String) -> URL {
        URL(string: "http://127.0.0.1:\(port)\(path)")!
    }

    /// 收到过的请求路径（不含查询串），按到达顺序。
    var requests: [String] {
        queue.sync { recorded }
    }

    func requestCount(_ path: String) -> Int {
        queue.sync { recorded.filter { $0 == path }.count }
    }

    func start() async throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host("127.0.0.1"), port: .any)
        let listener = try NWListener(using: params)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let box = ResumeBox()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if box.claim() {
                        continuation.resume(returning: listener.port?.rawValue ?? 0)
                    }
                case .failed(let error):
                    if box.claim() {
                        continuation.resume(throwing: error)
                    }
                default:
                    break
                }
            }
            listener.start(queue: self.queue)
        }
        self.port = port
    }

    /// 让「只续一次」在并发的状态回调之间成立。
    private final class ResumeBox: @unchecked Sendable {
        private let lock = NSLock()
        private var resumed = false

        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if resumed { return false }
            resumed = true
            return true
        }
    }

    func stop() {
        queue.sync {
            stopped = true
            listener?.cancel()
            listener = nil
            connections.forEach { $0.cancel() }
            connections.removeAll()
        }
    }

    // MARK: - 连接

    private func accept(_ connection: NWConnection) {
        queue.async { [weak self] in
            guard let self, !self.stopped else {
                connection.cancel()
                return
            }
            self.connections.append(connection)
            connection.start(queue: self.queue)
            self.receive(on: connection, buffer: Data())
        }
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            var collected = buffer
            if let data { collected.append(data) }
            let terminator = Data("\r\n\r\n".utf8)
            if let range = collected.range(of: terminator) {
                let head = String(decoding: collected[..<range.lowerBound], as: UTF8.self)
                self.respond(to: connection, requestHead: head)
                return
            }
            if isComplete || error != nil || collected.count > 65536 {
                connection.cancel()
                return
            }
            self.receive(on: connection, buffer: collected)
        }
    }

    private func respond(to connection: NWConnection, requestHead: String) {
        let line = requestHead.split(separator: "\r\n").first.map(String.init) ?? ""
        let parts = line.split(separator: " ")
        let target = parts.count >= 2 ? String(parts[1]) : "/"
        let path = target.split(separator: "?").first.map(String.init) ?? target
        recorded.append(path)

        guard let route = routes[path] else {
            send(connection, status: 404, reason: "Not Found", headers: [:], contentType: "text/plain", body: Data("not found".utf8))
            return
        }
        if route.stalls { return }
        send(
            connection,
            status: route.status,
            reason: route.status == 302 ? "Found" : "OK",
            headers: route.headers,
            contentType: route.contentType,
            body: route.body
        )
    }

    private func send(
        _ connection: NWConnection,
        status: Int,
        reason: String,
        headers: [String: String],
        contentType: String,
        body: Data
    ) {
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        for (name, value) in headers {
            head += "\(name): \(value)\r\n"
        }
        head += "Content-Type: \(contentType)\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Cache-Control: no-store\r\n"
        head += "Connection: close\r\n\r\n"
        var payload = Data(head.utf8)
        payload.append(body)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
