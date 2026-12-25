import Foundation
import Security

final class CertAuthority {
    static let shared = CertAuthority()

    private let caKeyTag = "com.qingzhou.dataengineering.ca.key"
    private let caCertDefaultsKey = "qz.ca.certder"
    private var leafCache: [String: (SecCertificate, SecKey)] = [:]
    private let lock = NSLock()

    private(set) var caCertificate: SecCertificate?
    private var caKey: SecKey?

    init() {
        if let d = UserDefaults.standard.data(forKey: caCertDefaultsKey),
           let cert = SecCertificateCreateWithData(nil, d as CFData),
           let key = loadKey() {
            caCertificate = cert
            caKey = key
        }
    }

    @discardableResult
    func ensureCA() -> Bool {
        if caCertificate != nil, caKey != nil { return true }
        guard let key = makePermanentKey() else { return false }
        guard let spki = rsaSPKI(key) else { return false }
        let tbs = caTBS(spki: spki, cn: "Qingzhou Data Engineering CA")
        guard let sig = sign(tbs, key: key) else { return false }
        let der = derSeq([tbs, sigAlg(), derBitString(sig)])
        guard let cert = SecCertificateCreateWithData(nil, der as CFData) else { return false }
        UserDefaults.standard.set(der, forKey: caCertDefaultsKey)
        caCertificate = cert
        caKey = key
        return true
    }

    func leaf(for host: String) -> (SecCertificate, SecKey)? {
        lock.lock(); defer { lock.unlock() }
        if let c = leafCache[host] { return c }
        guard ensureCA(), let caKey = caKey else { return nil }
        guard let key = makeEphemeralKey(), let spki = rsaSPKI(key) else { return nil }
        let tbs = leafTBS(spki: spki, host: host)
        guard let sig = sign(tbs, key: caKey) else { return nil }
        let der = derSeq([tbs, sigAlg(), derBitString(sig)])
        guard let cert = SecCertificateCreateWithData(nil, der as CFData) else { return nil }
        leafCache[host] = (cert, key)
        return (cert, key)
    }

    private(set) var lastTrustError: String = ""

    func isTrusted() -> Bool {
        guard ensureCA(), let ca = caCertificate else { return false }
        lastTrustError = ""
        // 1) 直接把 CA 当叶子评估：用户开启完全信任后它成为信任锚，评估通过
        if evalTrust(certs: [ca], policy: SecPolicyCreateBasicX509()) { return true }
        // 2) 再走一次 SSL 链评估（叶证书 + CA）
        if let (leaf, _) = leaf(for: "trust.qingzhou.local") {
            if evalTrust(certs: [leaf, ca], policy: SecPolicyCreateSSL(true, "trust.qingzhou.local" as CFString)) { return true }
        }
        return false
    }

    private func evalTrust(certs: [SecCertificate], policy: SecPolicy) -> Bool {
        var trust: SecTrust?
        let st = SecTrustCreateWithCertificates(certs as CFArray, policy, &trust)
        guard st == errSecSuccess, let trust else { return false }
        var err: CFError?
        if SecTrustEvaluateWithError(trust, &err) { return true }
        if let e = err { lastTrustError = (e as Error).localizedDescription }
        var result = SecTrustResultType.invalid
        SecTrustGetTrustResult(trust, &result)
        if result == .proceed || result == .unspecified { return true }
        return false
    }

    func profileData() -> Data? {
        guard ensureCA(), let cert = caCertificate else { return nil }
        let certDER = SecCertificateCopyData(cert) as Data
        let b64 = certDER.base64EncodedString(options: [.lineLength76Characters, .endLineWithLineFeed])
        let u1 = UUID().uuidString
        let u2 = UUID().uuidString
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>PayloadContent</key>
          <array>
            <dict>
              <key>PayloadCertificateFileName</key><string>QingzhouCA.cer</string>
              <key>PayloadContent</key><data>\(b64)</data>
              <key>PayloadDescription</key><string>轻舟抓包根证书</string>
              <key>PayloadDisplayName</key><string>轻舟根证书</string>
              <key>PayloadIdentifier</key><string>com.qingzhou.ca.\(u2)</string>
              <key>PayloadType</key><string>com.apple.security.root</string>
              <key>PayloadUUID</key><string>\(u2)</string>
              <key>PayloadVersion</key><integer>1</integer>
            </dict>
          </array>
          <key>PayloadDisplayName</key><string>轻舟数据工程 CA</string>
          <key>PayloadIdentifier</key><string>com.qingzhou.profile.\(u1)</string>
          <key>PayloadType</key><string>Configuration</string>
          <key>PayloadUUID</key><string>\(u1)</string>
          <key>PayloadVersion</key><integer>1</integer>
        </dict>
        </plist>
        """
        return xml.data(using: .utf8)
    }
}

// MARK: - Keys
private extension CertAuthority {
    func makePermanentKey() -> SecKey? {
        if let existing = loadKey() { return existing }
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: caKeyTag.data(using: .utf8)!
            ]
        ]
        var err: Unmanaged<CFError>?
        return SecKeyCreateRandomKey(attrs as CFDictionary, &err)
    }

    func makeEphemeralKey() -> SecKey? {
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048
        ]
        var err: Unmanaged<CFError>?
        return SecKeyCreateRandomKey(attrs as CFDictionary, &err)
    }

    func loadKey() -> SecKey? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: caKeyTag.data(using: .utf8)!,
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecReturnRef as String: true
        ]
        var item: CFTypeRef?
        let st = SecItemCopyMatching(q as CFDictionary, &item)
        guard st == errSecSuccess, let item else { return nil }
        return (item as! SecKey)
    }
}

// MARK: - DER
private func derTLV(_ tag: UInt8, _ content: Data) -> Data {
    var out = Data([tag])
    let n = content.count
    if n < 0x80 {
        out.append(UInt8(n))
    } else {
        var len = n
        var bytes: [UInt8] = []
        while len > 0 {
            bytes.insert(UInt8(len & 0xFF), at: 0)
            len >>= 8
        }
        out.append(0x80 | UInt8(bytes.count))
        out.append(contentsOf: bytes)
    }
    out.append(content)
    return out
}

private func derSeq(_ items: [Data]) -> Data { derTLV(0x30, items.reduce(Data(), +)) }
private func derSet(_ items: [Data]) -> Data { derTLV(0x31, items.reduce(Data(), +)) }
private func derInt(_ value: Int) -> Data {
    var bytes: [UInt8] = []
    var x = value
    repeat {
        bytes.insert(UInt8(x & 0xFF), at: 0)
        x >>= 8
    } while x > 0
    if bytes[0] & 0x80 != 0 { bytes.insert(0, at: 0) }
    return derTLV(0x02, Data(bytes))
}
private func derBool(_ b: Bool) -> Data { derTLV(0x01, Data([b ? 0xFF : 0x00])) }
private func derOID(_ bytes: [UInt8]) -> Data { derTLV(0x06, Data(bytes)) }
private func derUTF8(_ s: String) -> Data { derTLV(0x0C, Data(s.utf8)) }
private func derOctetString(_ d: Data) -> Data { derTLV(0x04, d) }
private func derBitString(_ d: Data) -> Data { derTLV(0x03, Data([0x00]) + d) }
private func derNull() -> Data { Data([0x05, 0x00]) }

private let oidSHA256RSA: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x0B]
private let oidRSA: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01]
private let oidCN: [UInt8] = [0x55, 0x04, 0x03]
private let oidBasicConstraints: [UInt8] = [0x55, 0x1D, 0x13]
private let oidKeyUsage: [UInt8] = [0x55, 0x1D, 0x0F]
private let oidExtKeyUsage: [UInt8] = [0x55, 0x1D, 0x25]
private let oidSAN: [UInt8] = [0x55, 0x1D, 0x11]
private let oidServerAuth: [UInt8] = [0x2B, 0x06, 0x01, 0x05, 0x05, 0x07, 0x03, 0x01]

private func sigAlg() -> Data { derSeq([derOID(oidSHA256RSA), derNull()]) }

private func name(_ cn: String) -> Data {
    derSeq([derSet([derSeq([derOID(oidCN), derUTF8(cn)])])])
}

private func utcTime(_ date: Date) -> Data {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(identifier: "UTC")
    f.dateFormat = "yyMMddHHmmss'Z'"
    return derTLV(0x17, Data(f.string(from: date).utf8))
}

private func rsaSPKI(_ key: SecKey) -> Data? {
    guard let pub = SecKeyCopyPublicKey(key) else { return nil }
    guard let pkcs1 = SecKeyCopyExternalRepresentation(pub, nil) as Data? else { return nil }
    let alg = derSeq([derOID(oidRSA), derNull()])
    return derSeq([alg, derBitString(pkcs1)])
}

private func sign(_ data: Data, key: SecKey) -> Data? {
    var err: Unmanaged<CFError>?
    guard let sig = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, data as CFData, &err) else { return nil }
    return sig as Data
}

private func caTBS(spki: Data, cn: String) -> Data {
    let now = Date()
    let validity = derSeq([utcTime(now.addingTimeInterval(-86400)), utcTime(now.addingTimeInterval(3650 * 86400))])
    let bc = derSeq([derOID(oidBasicConstraints), derOctetString(derSeq([derBool(true), derInt(0)]))])
    let ku = derSeq([derOID(oidKeyUsage), derOctetString(derTLV(0x03, Data([0x01, 0x06])))])
    let exts = derTLV(0xA3, derSeq([bc, ku]))
    return derSeq([
        derTLV(0xA0, derInt(2)),
        derInt(Int.random(in: 1...Int(Int32.max / 2))),
        sigAlg(),
        name(cn),
        validity,
        name(cn),
        spki,
        exts
    ])
}

private func leafTBS(spki: Data, host: String) -> Data {
    let now = Date()
    let validity = derSeq([utcTime(now.addingTimeInterval(-86400)), utcTime(now.addingTimeInterval(825 * 86400))])
    let bc = derSeq([derOID(oidBasicConstraints), derOctetString(derSeq([derBool(false)]))])
    let ku = derSeq([derOID(oidKeyUsage), derOctetString(derTLV(0x03, Data([0x05, 0xA0])))])
    let eku = derSeq([derOID(oidExtKeyUsage), derOctetString(derSeq([derOID(oidServerAuth)]))])
    let san = derSeq([derOID(oidSAN), derOctetString(derSeq([derTLV(0x82, Data(host.utf8))]))])
    let exts = derTLV(0xA3, derSeq([bc, ku, eku, san]))
    return derSeq([
        derTLV(0xA0, derInt(2)),
        derInt(Int.random(in: 1...Int(Int32.max / 2))),
        sigAlg(),
        name("Qingzhou Data Engineering CA"),
        validity,
        name(host),
        spki,
        exts
    ])
}
