import Foundation
import Security
import Darwin

extension Notification.Name {
    static let flowsUpdated = Notification.Name("qz.flows.updated")
}

final class ProxyServer {
    static let shared = ProxyServer()
    static let port: UInt16 = 8888

    private(set) var running = false
    private var listenFD: Int32 = -1
    private let acceptQueue = DispatchQueue(label: "com.qingzhou.proxy.accept")
    private let ca = CertAuthority.shared

    func start() {
        guard !running else { return }
        _ = ca.ensureCA()
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = Self.port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let br: Int32 = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard br == 0, listen(fd, 64) == 0 else {
            close(fd)
            return
        }
        listenFD = fd
        running = true
        acceptQueue.async { [weak self] in self?.acceptLoop() }
        BackgroundKeeper.shared.start()
    }

    func stop() {
        running = false
        if listenFD >= 0 {
            shutdown(listenFD, SHUT_RDWR)
            close(listenFD)
            listenFD = -1
        }
    }

    private func acceptLoop() {
        while running {
            var caddr = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let cfd: Int32 = withUnsafeMutablePointer(to: &caddr) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    accept(listenFD, $0, &len)
                }
            }
            if cfd < 0 {
                if !running { break }
                usleep(20_000)
                continue
            }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.handleClient(cfd)
            }
        }
    }

    // CFM anti-detection filter
    private static let blockSubs = ["crashsight", "apm", "beacon", "gcloud", "tss", "tersafe", "tpns", "msdk", "tdm", "enq", "ilink", "report", "monitor", "log.", "gts.qq.com", "atm.", "lbs", "map.qq", "mapapi", "location", "qimei", "qmsp", "tdid", "oaid", "analytics", "stat", "track", "sensor"]
    private static let allowSubs = ["tplay.qq.com", "qq.com", "cfm.qq.com", "game.qq.com", "tencent.com", "weixin.qq.com"]
    private func cfmBlocked(_ host: String) -> Bool {
        let h = host.lowercased()
        if ProxyServer.allowSubs.contains(where: { h.contains($0) }) { return false }
        return ProxyServer.blockSubs.contains(where: { h.contains($0) })
    }

    private func handleClient(_ fd: Int32) {
        defer { close(fd) }
        var tv = timeval(tv_sec: 20, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        guard let head = readHTTPHead(fd),
              let text = String(data: head, encoding: .isoLatin1) else { return }
        let lines = text.components(separatedBy: "\r\n")
        guard let first = lines.first else { return }
        let parts = first.split(separator: " ")
        guard parts.count >= 2 else { return }
        let method = String(parts[0])
        let target = String(parts[1])

        if method.uppercased() == "CONNECT" {
            let hp = target.split(separator: ":")
            let host = String(hp.first ?? "")
            let port: UInt16 = hp.count > 1 ? (UInt16(hp[1]) ?? 443) : 443
            if cfmBlocked(host) {
                let deny = "HTTP/1.1 403 Forbidden\r\n\r\n"
                _ = deny.withCString { send(fd, $0, strlen($0), 0) }
                record(host: host, method: "CONNECT", path: "(blocked)", bytes: 0, scheme: "https", snippet: Data())
                return
            }
            let ok = "HTTP/1.1 200 Connection Established\r\n\r\n"
            _ = ok.withCString { send(fd, $0, strlen($0), 0) }
            serveTLS(clientFD: fd, host: host, port: port)
        } else {
            servePlain(fd: fd, method: method, target: target, head: text, lines: lines)
        }
    }

    // MARK: - TLS interception
    private func serveTLS(clientFD: Int32, host: String, port: UInt16) {
        guard let (leaf, _) = ca.leaf(for: host), let caCert = ca.caCertificate else { return }
        let conn = TLSConn(fd: clientFD)
        guard conn.serverHandshake(leaf: leaf, ca: caCert) else { return }
        guard let raw = conn.readUntilHeaderEnd(), let text = String(data: raw, encoding: .isoLatin1) else { return }
        let lines = text.components(separatedBy: "\r\n")
        guard let first = lines.first else { return }
        let parts = first.split(separator: " ")
        guard parts.count >= 2 else { return }
        let method = String(parts[0])
        let path = String(parts[1])

        let outFD = tcpConnect(host: host, port: port)
        guard outFD >= 0 else { return }
        defer { close(outFD) }
        let upstream = TLSConn(fd: outFD)
        guard upstream.clientHandshake(host: host) else { return }

        upstream.write(rewriteRequest(raw, host: host, port: port))
        let resp = upstream.readToEOF()
        conn.write(resp)
        record(host: host, method: method, path: path, bytes: resp.count, scheme: "https", snippet: resp)
    }

    // MARK: - Plain HTTP
    private func servePlain(fd: Int32, method: String, target: String, head: String, lines: [String]) {
        var host = ""
        var port: UInt16 = 80
        var path = target
        if target.hasPrefix("http://") || target.hasPrefix("https://") {
            if let u = URL(string: target) {
                host = u.host ?? ""
                port = UInt16(u.port ?? 80)
                path = u.path + (u.query.map { "?" + $0 } ?? "")
            }
        } else if let h = lines.first(where: { $0.lowercased().hasPrefix("host:") }) {
            let v = h.dropFirst(5).trimmingCharacters(in: .whitespaces)
            let hp = v.split(separator: ":")
            host = String(hp.first ?? "")
            if hp.count > 1 { port = UInt16(hp[1]) ?? 80 }
        }
        guard !host.isEmpty else { return }

        // 本地证书分发：Safari 访问 http://127.0.0.1:8888/qingzhou-ca 直接下载描述文件
        if (host == "127.0.0.1" || host == "localhost") && path.hasPrefix("/qingzhou-ca") {
            if let data = ca.profileData() {
                var head = "HTTP/1.1 200 OK\r\n"
                head += "Content-Type: application/x-apple-aspen-config\r\n"
                head += "Content-Length: \(data.count)\r\n"
                head += "Content-Disposition: attachment; filename=\"QingzhouCA.mobileconfig\"\r\n"
                head += "Cache-Control: no-store\r\n"
                head += "Connection: close\r\n\r\n"
                writeAll(fd, Data(head.utf8) + data)
            }
            return
        }

        let outFD = tcpConnect(host: host, port: port)
        guard outFD >= 0 else { return }
        defer { close(outFD) }
        let req = rewriteRequest(Data(head.utf8), host: host, port: port)
        writeAll(outFD, req)
        var resp = Data()
        var buf = [UInt8](repeating: 0, count: 16384)
        while true {
            let n = recv(outFD, &buf, buf.count, 0)
            if n <= 0 { break }
            resp.append(contentsOf: buf[0..<n])
        }
        writeAll(fd, resp)
        record(host: host, method: method, path: path, bytes: resp.count, scheme: "http", snippet: resp)
    }

    private func record(host: String, method: String, path: String, bytes: Int, scheme: String, snippet: Data) {
        let body = String(data: snippet.prefix(4096), encoding: .utf8) ?? ""
        let r = FlowRecord(app: scheme, scheme: scheme, host: host, method: method, path: path,
                           bytes: bytes, ts: Date(), snippet: body)
        SharedStore.appendFlow(r)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .flowsUpdated, object: nil)
        }
    }
}

// MARK: - Socket helpers
private func writeAll(_ fd: Int32, _ data: Data) {
    guard !data.isEmpty else { return }
    _ = data.withUnsafeBytes { raw -> Int in
        var sent = 0
        let total = data.count
        while sent < total {
            let w = send(fd, raw.baseAddress!.advanced(by: sent), total - sent, 0)
            if w <= 0 {
                if errno == EINTR { continue }
                break
            }
            sent += w
        }
        return sent
    }
}

private func tcpConnect(host: String, port: UInt16) -> Int32 {
    var hints = addrinfo()
    hints.ai_family = AF_INET
    hints.ai_socktype = SOCK_STREAM
    var res: UnsafeMutablePointer<addrinfo>?
    let portStr = String(port)
    guard getaddrinfo(host, portStr, &hints, &res) == 0, let first = res else { return -1 }
    defer { freeaddrinfo(res) }
    var p: UnsafeMutablePointer<addrinfo>? = first
    while let cur = p {
        let fd = socket(cur.pointee.ai_family, cur.pointee.ai_socktype, cur.pointee.ai_protocol)
        if fd >= 0 {
            if connect(fd, cur.pointee.ai_addr, cur.pointee.ai_addrlen) == 0 {
                return fd
            }
            close(fd)
        }
        p = cur.pointee.ai_next
    }
    return -1
}

private func readHTTPHead(_ fd: Int32) -> Data? {
    var data = Data()
    var buf = [UInt8](repeating: 0, count: 4096)
    let marker = Data("\r\n\r\n".utf8)
    while data.count < 131072 {
        let n = recv(fd, &buf, buf.count, 0)
        if n <= 0 { return data.isEmpty ? nil : data }
        data.append(contentsOf: buf[0..<n])
        if data.range(of: marker) != nil { break }
    }
    return data
}

private func rewriteRequest(_ raw: Data, host: String, port: UInt16) -> Data {
    guard let text = String(data: raw, encoding: .isoLatin1) else { return raw }
    let comps = text.components(separatedBy: "\r\n\r\n")
    var lines = (comps.first ?? "").components(separatedBy: "\r\n")
    if let first = lines.first {
        let parts = first.split(separator: " ")
        if parts.count >= 3 {
            var path = String(parts[1])
            if path.hasPrefix("http://") || path.hasPrefix("https://"), let u = URL(string: path) {
                path = u.path + (u.query.map { "?" + $0 } ?? "")
                if path.isEmpty { path = "/" }
            }
            lines[0] = "\(parts[0]) \(path) \(parts[2])"
        }
    }
    lines = lines.filter { !$0.lowercased().hasPrefix("connection:") }
    if let idx = lines.firstIndex(of: "") {
        lines.insert("Connection: close", at: idx)
    } else {
        lines.append("Connection: close")
    }
    let body = comps.dropFirst().joined(separator: "\r\n\r\n")
    let out = lines.joined(separator: "\r\n") + "\r\n\r\n" + body
    return Data(out.data(using: .isoLatin1) ?? Data(out.utf8))
}

// MARK: - SecureTransport connection
private let tlsReadFunc: SSLReadFunc = { connection, data, len in
    let conn = Unmanaged<TLSConn>.fromOpaque(connection).takeUnretainedValue()
    let r = recv(conn.fd, data, len.pointee, 0)
    if r > 0 {
        len.pointee = r
        return errSecSuccess
    }
    if r == 0 {
        len.pointee = 0
        return errSSLClosedGraceful
    }
    len.pointee = 0
    if errno == EAGAIN || errno == EWOULDBLOCK { return errSSLWouldBlock }
    return errSSLClosedAbort
}

private let tlsWriteFunc: SSLWriteFunc = { connection, data, len in
    let conn = Unmanaged<TLSConn>.fromOpaque(connection).takeUnretainedValue()
    var total = 0
    let n = len.pointee
    while total < n {
        let w = send(conn.fd, data.advanced(by: total), n - total, 0)
        if w > 0 { total += w; continue }
        if errno == EINTR { continue }
        len.pointee = total
        if errno == EAGAIN || errno == EWOULDBLOCK { return errSSLWouldBlock }
        return errSSLClosedAbort
    }
    len.pointee = total
    return errSecSuccess
}

final class TLSConn {
    let fd: Int32
    private var ctx: SSLContext?

    init(fd: Int32) { self.fd = fd }

    deinit {
        if let ctx {
            SSLClose(ctx)
        }
    }

    func serverHandshake(leaf: SecCertificate, ca: SecCertificate) -> Bool {
        guard let c = SSLCreateContext(kCFAllocatorDefault, .serverSide, .streamType) else { return false }
        ctx = c
        SSLSetIOFuncs(c, tlsReadFunc, tlsWriteFunc)
        SSLSetConnection(c, Unmanaged.passUnretained(self).toOpaque())
        _ = SSLSetCertificate(c, [leaf, ca] as CFArray)
        var st: OSStatus
        repeat { st = SSLHandshake(c) } while st == errSSLWouldBlock
        return st == errSecSuccess
    }

    func clientHandshake(host: String) -> Bool {
        guard let c = SSLCreateContext(kCFAllocatorDefault, .clientSide, .streamType) else { return false }
        ctx = c
        SSLSetIOFuncs(c, tlsReadFunc, tlsWriteFunc)
        SSLSetConnection(c, Unmanaged.passUnretained(self).toOpaque())
        _ = host.withCString { SSLSetPeerDomainName(c, $0, strlen($0)) }
        SSLSetSessionOption(c, .breakOnServerAuth, true)
        var st: OSStatus
        repeat { st = SSLHandshake(c) } while st == errSSLWouldBlock || st == OSStatus(-9841)
        return st == errSecSuccess
    }

    func readUntilHeaderEnd() -> Data? {
        guard let ctx else { return nil }
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        let marker = Data("\r\n\r\n".utf8)
        while data.count < 131072 {
            var n = 0
            let st = SSLRead(ctx, &buf, buf.count, &n)
            if n > 0 { data.append(contentsOf: buf[0..<n]) }
            if data.range(of: marker) != nil { return data }
            if st != errSecSuccess { return data.isEmpty ? nil : data }
        }
        return data
    }

    func readToEOF(max: Int = 4_000_000) -> Data {
        guard let ctx else { return Data() }
        var out = Data()
        var buf = [UInt8](repeating: 0, count: 16384)
        while out.count < max {
            var n = 0
            let st = SSLRead(ctx, &buf, buf.count, &n)
            if n > 0 { out.append(contentsOf: buf[0..<n]) }
            if st != errSecSuccess { break }
            if n == 0 { break }
        }
        return out
    }

    func write(_ data: Data) {
        guard let ctx, !data.isEmpty else { return }
        var offset = 0
        while offset < data.count {
            var processed = 0
            let chunk = data.subdata(in: offset..<data.count)
            let st: OSStatus = chunk.withUnsafeBytes { raw in
                SSLWrite(ctx, raw.baseAddress, chunk.count, &processed)
            }
            offset += processed
            if st != errSecSuccess { break }
            if processed == 0 { break }
        }
    }
}
