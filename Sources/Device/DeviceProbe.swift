import UIKit
import Foundation
import CoreLocation
import SystemConfiguration.CaptiveNetwork
import Darwin

struct DeviceSnapshot: Codable, Equatable {
    var deviceName = ""
    var modelIdentifier = ""
    var systemName = ""
    var systemVersion = ""
    var build = ""
    var screenSize = ""
    var screenScale: CGFloat = 0
    var physicalMemoryMB = 0
    var cpuCount = 0
    var storageTotalGB = 0.0
    var storageFreeGB = 0.0
    var batteryLevel = -1
    var batteryState = ""
    var lowPowerMode = false
    var thermalState = ""
    var uptime = ""
    var locale = ""
    var timezone = ""
    var language = ""
    var wifiSSID = "-"
    var ipv4 = "-"
    var ipv6 = "-"
    var carrier = "-"
    var installType = ""
    var signature = ""
    var isJailbroken = false
    var isTrollStore = false
    var latitude: Double?
    var longitude: Double?
    var address: String?
    var scannedAt = Date()
}

enum DeviceProbe {
    static let jailbreakPaths = [
        "/Applications/Cydia.app", "/Applications/Sileo.app", "/Applications/Zebra.app",
        "/Library/MobileSubstrate", "/usr/sbin/sshd", "/usr/bin/ssh", "/bin/bash",
        "/etc/apt", "/var/jb", "/private/var/jb"
    ]

    static func snapshot() -> DeviceSnapshot {
        var s = DeviceSnapshot()
        let dev = UIDevice.current
        dev.isBatteryMonitoringEnabled = true

        s.deviceName = dev.name
        s.modelIdentifier = modelIdentifier()
        s.systemName = dev.systemName
        s.systemVersion = dev.systemVersion
        s.build = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "-"

        let screen = UIScreen.main
        let px = screen.bounds.size
        s.screenSize = "\(Int(px.width * screen.scale))×\(Int(px.height * screen.scale))"
        s.screenScale = screen.scale

        s.physicalMemoryMB = Int(ProcessInfo.processInfo.physicalMemory / 1_048_576)
        s.cpuCount = ProcessInfo.processInfo.processorCount
        let (total, free) = storage()
        s.storageTotalGB = total
        s.storageFreeGB = free

        s.batteryLevel = dev.batteryLevel < 0 ? -1 : Int(dev.batteryLevel * 100)
        switch dev.batteryState {
        case .charging: s.batteryState = "充电中"
        case .full: s.batteryState = "已充满"
        case .unplugged: s.batteryState = "使用电池"
        default: s.batteryState = "未知"
        }
        s.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: s.thermalState = "正常"
        case .fair: s.thermalState = "偏热"
        case .serious: s.thermalState = "过热"
        case .critical: s.thermalState = "严重过热"
        @unknown default: s.thermalState = "未知"
        }
        let up = ProcessInfo.processInfo.systemUptime
        s.uptime = String(format: "%d 天 %02d:%02d",
                          Int(up / 86400),
                          Int(up.truncatingRemainder(dividingBy: 86400) / 3600),
                          Int(up.truncatingRemainder(dividingBy: 3600) / 60))

        s.locale = Locale.current.identifier
        s.timezone = TimeZone.current.identifier
        s.language = Locale.preferredLanguages.first ?? "-"
        s.wifiSSID = ssid()
        let (v4, v6) = ipAddresses()
        s.ipv4 = v4
        s.ipv6 = v6
        s.carrier = carrierName()

        let (type, sig, jb, troll) = security()
        s.installType = type
        s.signature = sig
        s.isJailbroken = jb
        s.isTrollStore = troll
        s.scannedAt = Date()
        return s
    }

    static func modelIdentifier() -> String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            let end = bytes.firstIndex(of: 0) ?? bytes.count
            return String(decoding: bytes[..<end], as: UTF8.self)
        }
    }

    static func storage() -> (Double, Double) {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let v = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        let total = Double(v?.volumeTotalCapacity ?? 0) / 1_073_741_824
        let free = Double(v?.volumeAvailableCapacityForImportantUsage ?? 0) / 1_073_741_824
        return (total, free)
    }

    static func ssid() -> String {
        guard let ifs = CNCopySupportedInterfaces() as? [String] else { return "-" }
        for name in ifs {
            if let info = CNCopyCurrentNetworkInfo(name as CFString) as? [String: Any],
               let ssid = info[kCNNetworkInfoKeySSID as String] as? String { return ssid }
        }
        return "-"
    }

    static func ipAddresses() -> (String, String) {
        var v4 = "-", v6 = "-"
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return (v4, v6) }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(ptr.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
                  let addr = ptr.pointee.ifa_addr else { continue }
            let name = String(cString: ptr.pointee.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("pdp_ip") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: host)
                if addr.pointee.sa_family == UInt8(AF_INET) { v4 = ip }
                if addr.pointee.sa_family == UInt8(AF_INET6) { v6 = ip }
            }
        }
        return (v4, v6)
    }

    static func carrierName() -> String {
        #if targetEnvironment(simulator)
        return "Simulator"
        #else
        return "-"
        #endif
    }

    static func security() -> (String, String, Bool, Bool) {
        var jb = jailbreakPaths.contains { FileManager.default.fileExists(atPath: $0) }
        if let u = URL(string: "cydia://"), UIApplication.shared.canOpenURL(u) { jb = true }

        let troll = FileManager.default.fileExists(atPath: "/var/mobile/Library/Preferences/com.opa334.TrollStore.plist")
            || InstalledAppsProvider.load().contains { $0.id == "com.opa334.TrollStore" }

        #if targetEnvironment(simulator)
        return ("模拟器", "Xcode Simulator", jb, troll)
        #endif
        if jb { return ("越狱", "越狱环境", jb, troll) }
        if troll { return ("巨魔", "TrollStore 安装", jb, troll) }

        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else {
            return ("App Store", "App Store 分发", jb, troll)
        }
        let text = String(decoding: data, as: UTF8.self)
        func value(_ key: String) -> String? {
            guard let r = text.range(of: "<key>\(key)</key>") else { return nil }
            let tail = text[r.upperBound...]
            guard let start = tail.firstIndex(of: "<") else { return nil }
            let inner = tail[start...].dropFirst()
            guard let end = inner.firstIndex(of: "<") else { return nil }
            return String(inner[..<end])
        }
        let taskAllow = value("get-task-allow") == "true"
        let enterprise = text.contains("<key>ProvisionsAllDevices</key>")
        let team = value("TeamIdentifier") ?? "-"
        if taskAllow { return ("自签", "开发签名 Team \(team)", jb, troll) }
        if enterprise { return ("企业签名", "In-House Team \(team)", jb, troll) }
        return ("自签", "Ad Hoc Team \(team)", jb, troll)
    }
}
