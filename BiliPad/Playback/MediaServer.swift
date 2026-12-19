import Foundation
import Network

final class MediaServer: Sendable {
    private let listener: NWListener
    private let store: FragmentStore
    private let key = UUID().uuidString
    private let queue = DispatchQueue(label: "BiliPad.HLS")

    init(_ dash: DASH, quality: Int?, speed: @escaping @Sendable (Double) -> Void) throws {
        let config = NWParameters.tcp
        config.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: config)
        store = FragmentStore(dash: dash, quality: quality, speed: speed)
    }

    func start() async throws -> URL {
        let (states, continuation) = AsyncStream<NWListener.State>.makeStream()
        listener.stateUpdateHandler = { continuation.yield($0) }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            connection.start(queue: queue)
            receive(connection, previous: Data())
        }
        listener.start(queue: queue)
        defer { continuation.finish() }
        for await state in states {
            switch state {
            case .ready:
                guard let port = listener.port else { throw URLError(.cannotConnectToHost) }
                return URL(string: "http://127.0.0.1:\(port)/\(key)/master.m3u8")!
            case .failed(let error), .waiting(let error): throw error
            case .cancelled: throw CancellationError()
            default: break
            }
        }
        throw CancellationError()
    }

    deinit { listener.cancel() }

    private func receive(_ connection: NWConnection, previous: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] bytes, _, complete, error in
            guard let self, let bytes, error == nil else { connection.cancel(); return }
            let data = previous + bytes
            let request = String(decoding: data, as: UTF8.self)
            guard request.contains("\r\n\r\n") else {
                if complete || data.count >= 8192 { connection.cancel() }
                else { receive(connection, previous: data) }
                return
            }
            let fields = request.split(separator: " ", maxSplits: 2)
            let prefix = "/\(key)/"
            guard fields.count == 3, fields[0] == "GET" || fields[0] == "HEAD", fields[1].hasPrefix(prefix)
            else { connection.cancel(); return }
            let path = String(fields[1].dropFirst(prefix.count))
            let task = Task { [store] in
                let response: (String, Data)
                do {
                    let body = try await store.resolve(path)
                    let type = path.hasSuffix(".m3u8") ? "application/vnd.apple.mpegurl" : path.hasPrefix("audio/") ? "audio/mp4" : "video/mp4"
                    response = ("200 OK\r\nContent-Type: \(type)", body)
                } catch {
                    response = ("502 Bad Gateway", Data())
                }
                let header = "HTTP/1.1 \(response.0)\r\nContent-Length: \(response.1.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
                var reply = Data(header.utf8)
                if fields[0] == "GET" { reply.append(response.1) }
                connection.send(content: reply, completion: .contentProcessed { _ in connection.cancel() })
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .failed, .cancelled: task.cancel()
                default: break
                }
            }
        }
    }
}

private actor FragmentStore {
    private let session: URLSession
    private let tracks: [String: DASHTrack]
    private let master: String
    private var indexes: [String: MediaIndex] = [:]
    private let speed: @Sendable (Double) -> Void

    init(dash: DASH, quality: Int?, speed: @escaping @Sendable (Double) -> Void) {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 30
        session = URLSession(configuration: config)
        var tracks = ["audio": dash.audio]
        for track in dash.videos { tracks[String(track.id)] = track }
        self.tracks = tracks
        self.master = dash.master(quality: quality)
        self.speed = speed
    }

    deinit { session.invalidateAndCancel() }

    func resolve(_ path: String) async throws -> Data {
        if path == "master.m3u8" { return Data(master.utf8) }
        if path.hasSuffix(".m3u8") {
            let key = String(path.dropLast(5))
            guard let track = tracks[key] else { throw URLError(.badURL) }
            if let index = indexes[key] { return Data(index.playlist(key).utf8) }
            let data = try await track.fetch(track.index, session: session)
            let index = try MediaIndex(data: data, offset: track.index.lowerBound)
            indexes[key] = index
            return Data(index.playlist(key).utf8)
        }
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count == 2, let track = tracks[parts[0]] else { throw URLError(.badURL) }
        if parts[1] == "init.mp4" { return try await track.fetch(track.initialization, session: session) }
        guard let index = indexes[parts[0]], parts[1].hasSuffix(".m4s"),
              let n = Int(parts[1].dropLast(4)), index.fragments.indices.contains(n) else { throw URLError(.badURL) }
        let clock = ContinuousClock.now
        let data = try await track.fetch(index.fragments[n].range, session: session)
        let elapsed = (ContinuousClock.now - clock).components
        if track.width > 0 && data.count > 32_768 {
            let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) * 1e-18
            speed(Double(data.count) * 8 / max(0.01, seconds))
        }
        return data
    }
}
