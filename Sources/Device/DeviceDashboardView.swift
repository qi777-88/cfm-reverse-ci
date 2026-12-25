import SwiftUI

enum DeviceCache {
    private static let key = "qz.device.snapshot.v1"
    static func save(_ s: DeviceSnapshot) {
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: key) }
    }
    static func load() -> DeviceSnapshot? {
        guard let d = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(DeviceSnapshot.self, from: d)
    }
}

struct DeviceDashboardView: View {
    @EnvironmentObject var store: ThemeStore
    @State private var snap: DeviceSnapshot?

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackground()
                ScrollView {
                    VStack(spacing: 16) {
                        header
                        if let s = snap {
                            gauges(s)
                            networkCard(s)
                            securityCard(s)
                            systemCard(s)
                        } else {
                            ProgressView().tint(.white).padding(60)
                        }
                    }
                    .padding(18)
                }
            }
            .navigationTitle("本机")
            .onAppear { snap = DeviceCache.load() ?? DeviceProbe.snapshot() }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(snap?.deviceName ?? "本机").font(.title2.bold())
            HStack(spacing: 8) {
                if let s = snap {
                    badge(s.installType, color: Color(hex: store.theme.accentHex))
                    badge(s.modelIdentifier, color: .white.opacity(0.18))
                }
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .glassCard(AnyShape(RoundedRectangle(cornerRadius: 26, style: .continuous)))
    }

    private func gauges(_ s: DeviceSnapshot) -> some View {
        HStack(spacing: 14) {
            gauge("电量", Double(max(s.batteryLevel, 0)), 100, "\(s.batteryLevel)%")
            gauge("存储", s.storageTotalGB - s.storageFreeGB, s.storageTotalGB, String(format: "%.0fG 可用", s.storageFreeGB))
            gauge("内存", Double(s.physicalMemoryMB) / 1024, 16, "\(s.physicalMemoryMB) MB")
        }
    }

    private func gauge(_ title: String, _ value: Double, _ total: Double, _ label: String) -> some View {
        VStack(spacing: 10) {
            Gauge(value: min(value, total), in: 0...max(total, 1)) {
                Text(title)
            } currentValueLabel: {
                Text(label).font(.caption2).minimumScaleFactor(0.6)
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(Color(hex: store.theme.accentHex))
            .frame(height: 74)
            Text(title).font(.caption).foregroundStyle(.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .glassCard(AnyShape(RoundedRectangle(cornerRadius: 22, style: .continuous)))
    }

    private func networkCard(_ s: DeviceSnapshot) -> some View {
        card("网络与位置", icon: "wifi") {
            row("Wi-Fi", s.wifiSSID)
            row("IPv4", s.ipv4)
            row("IPv6", s.ipv6.isEmpty ? "-" : String(s.ipv6.prefix(28)))
            row("时区", s.timezone)
            row("语言", s.language)
            if let lat = s.latitude, let lon = s.longitude {
                row("坐标", String(format: "%.4f, %.4f", lat, lon))
            }
            if let addr = s.address { row("位置", addr) }
        }
    }

    private func securityCard(_ s: DeviceSnapshot) -> some View {
        card("环境与签名", icon: "checkmark.shield") {
            row("安装类型", s.installType)
            row("签名", s.signature)
            row("越狱", s.isJailbroken ? "检测到特征路径" : "未检测到")
            row("巨魔", s.isTrollStore ? "检测到 TrollStore" : "未检测到")
        }
    }

    private func systemCard(_ s: DeviceSnapshot) -> some View {
        card("系统与硬件", icon: "cpu") {
            row("系统版本", "\(s.systemName) \(s.systemVersion) (\(s.build))")
            row("机型标识", s.modelIdentifier)
            row("分辨率", "\(s.screenSize) @\(Int(s.screenScale))x")
            row("CPU", "\(s.cpuCount) 核")
            row("电池状态", "\(s.batteryState) · 低电量模式 \(s.lowPowerMode ? "开" : "关")")
            row("热状态", s.thermalState)
            row("运行时长", s.uptime)
            row("区域", s.locale)
            row("扫描时间", s.scannedAt.formatted(date: .abbreviated, time: .shortened))
        }
    }

    private func card<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon).font(.headline).foregroundStyle(Color(hex: store.theme.accentHex))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .glassCard(AnyShape(RoundedRectangle(cornerRadius: 24, style: .continuous)))
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top) {
            Text(k).font(.caption).foregroundStyle(.white.opacity(0.55)).frame(width: 76, alignment: .leading)
            Text(v).font(.caption).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text).font(.caption2.weight(.semibold))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(color.opacity(0.3), in: Capsule())
            .foregroundStyle(.white)
    }
}
