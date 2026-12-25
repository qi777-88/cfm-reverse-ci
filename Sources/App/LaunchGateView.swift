import SwiftUI
import CoreLocation
import CFNetwork
import UIKit

final class OnceFlag {
    private let lock = NSLock()
    private var done = false
    func trySet() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct LaunchGateView: View {
    @EnvironmentObject var store: ThemeStore
    var onEnter: () -> Void

    private enum Phase { case scanning, disclaimer, setup }

    @State private var phase: Phase = .scanning
    @State private var snapshot: DeviceSnapshot?
    @State private var stageIndex = 0
    @State private var caTrusted = false
    @State private var proxyReady = false
    @State private var shareURL: URL?
    @State private var probe = LocationProbe()
    @Environment(\.scenePhase) private var scenePhase

    private let stages = [
        "读取设备型号与系统", "采集屏幕、内存与 CPU", "检查存储与电量",
        "探测网络与出口 IP", "识别签名 / 越狱 / 巨魔", "获取位置与地理信息"
    ]

    var body: some View {
        ZStack {
            AuroraBackground()
            switch phase {
            case .scanning: scanner
            case .disclaimer: disclaimer
            case .setup: setup
            }
        }
        .task {
            refreshChecks()
            if snapshot == nil { await runScan() }
        }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .active { refreshChecks() }
        }
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
            if let url = shareURL {
                ShareSheet(items: [url])
            }
        }
    }

    // MARK: scanning
    private var scanner: some View {
        VStack(spacing: 36) {
            ScanOrb()
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(stages.enumerated()), id: \.offset) { i, text in
                    HStack(spacing: 10) {
                        Image(systemName: i < stageIndex ? "checkmark.circle.fill" : "circle.dotted")
                            .foregroundStyle(i < stageIndex ? Color(hex: store.theme.accentHex) : .white.opacity(0.35))
                        Text(text).font(.subheadline).foregroundStyle(i < stageIndex ? .white : .white.opacity(0.45))
                        Spacer()
                    }
                }
            }
            .padding(22)
            .frame(maxWidth: 320)
            .glassCard(AnyShape(RoundedRectangle(cornerRadius: 24, style: .continuous)))
        }
        .transition(.opacity)
    }

    // MARK: disclaimer
    private var disclaimer: some View {
        VStack(spacing: 24) {
            Image(systemName: "shippingbox.fill")
                .font(.system(size: 44))
                .foregroundStyle(LinearGradient(colors: [Color(hex: store.theme.accentHex), Color(hex: store.theme.secondaryHex)], startPoint: .topLeading, endPoint: .bottomTrailing))
            Text("轻舟数据工程").font(.title.bold()).foregroundStyle(.white)
            VStack(spacing: 10) {
                Text("本软件仅用于内部测试，禁止商业倒卖、牟利。")
                Text("如有内容泄漏或侵权，请联系删除。")
                if let s = snapshot {
                    Text("设备 \(s.modelIdentifier) · \(s.systemName) \(s.systemVersion) · \(s.installType)")
                        .font(.caption).foregroundStyle(.white.opacity(0.55)).padding(.top, 6)
                }
            }
            .font(.callout)
            .multilineTextAlignment(.center)
            .foregroundStyle(.white.opacity(0.85))
            Button {
                withAnimation(.spring(duration: 0.35)) { phase = .setup }
                refreshChecks()
            } label: {
                Text("我已了解")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(
                        LinearGradient(colors: [Color(hex: store.theme.accentHex), Color(hex: store.theme.secondaryHex)], startPoint: .leading, endPoint: .trailing),
                        in: store.theme.shape.shape(radius: 18)
                    )
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 28)
        }
        .padding(28)
        .frame(maxWidth: 380)
        .glassCard(AnyShape(RoundedRectangle(cornerRadius: 30, style: .continuous)))
        .padding(.horizontal, 24)
        .transition(.scale(scale: 0.92).combined(with: .opacity))
    }

    // MARK: setup
    private var setup: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label("抓包环境配置", systemImage: "wand.and.stars")
                    .font(.headline).foregroundStyle(.white)

                checkRow(index: 1,
                         title: "安装并信任根证书",
                         detail: caTrusted ? "已信任" : "点“去 Safari 安装”，在弹窗里点“允许”下载描述文件，再到 设置 → 已下载描述文件 安装，最后到 设置 → 通用 → 关于本机 → 证书信任设置 开启完全信任" + (CertAuthority.shared.lastTrustError.isEmpty ? "" : "（\(CertAuthority.shared.lastTrustError)）"),
                         ok: caTrusted,
                         button: "去 Safari 安装",
                         action: {
                             if let u = URL(string: "http://127.0.0.1:\(ProxyServer.port)/qingzhou-ca") {
                                 UIApplication.shared.open(u)
                             }
                         },
                         secondary: {
                             if let data = CertAuthority.shared.profileData() {
                                 let url = SharedStore.container.appendingPathComponent("QingzhouCA.mobileconfig")
                                 try? data.write(to: url)
                                 shareURL = url
                             }
                         },
                         secondaryTitle: "导出文件")

                checkRow(index: 2,
                         title: "设置 Wi-Fi 代理",
                         detail: "设置 → Wi-Fi → 当前网络 → 配置代理 → 手动：服务器 127.0.0.1，端口 \(ProxyServer.port)",
                         ok: proxyReady,
                         button: "打开 Wi-Fi 设置") {
                    if let u = URL(string: "App-prefs:root=WIFI"), UIApplication.shared.canOpenURL(u) {
                        UIApplication.shared.open(u)
                    } else if let u = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(u)
                    }
                }

                HStack(spacing: 12) {
                    Button {
                        refreshChecks()
                    } label: {
                        Text("刷新检测")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.white.opacity(0.12), in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)

                    Button {
                        guard caTrusted, proxyReady else { return }
                        ProxyServer.shared.start()
                        onEnter()
                    } label: {
                        Text("进入软件")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background((caTrusted && proxyReady)
                                        ? AnyShapeStyle(LinearGradient(colors: [Color(hex: store.theme.accentHex), Color(hex: store.theme.secondaryHex)], startPoint: .leading, endPoint: .trailing))
                                        : AnyShapeStyle(Color.white.opacity(0.15)), in: Capsule())
                            .foregroundStyle(.white.opacity((caTrusted && proxyReady) ? 1 : 0.45))
                    }
                    .buttonStyle(.plain)
                    .disabled(!(caTrusted && proxyReady))
                }
                .padding(.top, 6)

                Text("完成以上两步前，抓包代理不会工作。退出软件后请到 Wi-Fi 设置关闭代理，或重新打开本软件。")
                    .font(.caption2).foregroundStyle(.white.opacity(0.55))
            }
            .padding(22)
            .glassCard(AnyShape(RoundedRectangle(cornerRadius: 28, style: .continuous)))
            .padding(20)
        }
    }

    private func checkRow(index: Int, title: String, detail: String, ok: Bool, button: String, action: @escaping () -> Void, secondary: (() -> Void)? = nil, secondaryTitle: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: ok ? "checkmark.seal.fill" : "\(index).circle.fill")
                    .foregroundStyle(ok ? Color.green : Color(hex: store.theme.accentHex))
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                Spacer()
                Text(ok ? "已就绪" : "待配置")
                    .font(.caption2).foregroundStyle(ok ? .green : .orange)
            }
            Text(detail).font(.caption2).foregroundStyle(.white.opacity(0.6))
            HStack(spacing: 10) {
                Button(action: action) {
                    Text(button)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Color.white.opacity(0.12), in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                if let secondary, let secondaryTitle {
                    Button(action: secondary) {
                        Text(secondaryTitle)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(Color.white.opacity(0.06), in: Capsule())
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func refreshChecks() {
        caTrusted = CertAuthority.shared.isTrusted()
        proxyReady = LaunchGateView.proxyConfigured()
    }

    static func proxyConfigured() -> Bool {
        guard let s = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? NSDictionary,
              let host = s["HTTPProxy"] as? String,
              let port = s["HTTPPort"] as? Int else { return false }
        return host == "127.0.0.1" && port == Int(ProxyServer.port)
    }

    private func runScan() async {
        for i in stages.indices {
            stageIndex = i
            try? await Task.sleep(nanoseconds: 260_000_000)
        }
        let snap = await scanDevice()
        stageIndex = stages.count
        snapshot = snap
        DeviceCache.save(snap)
        withAnimation(.spring(duration: 0.45)) { phase = .disclaimer }
    }

    private func scanDevice() async -> DeviceSnapshot {
        var snap = DeviceProbe.snapshot()
        let flag = OnceFlag()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let finish: (CLLocationCoordinate2D?, String?) -> Void = { coord, addr in
                if let coord {
                    snap.latitude = coord.latitude
                    snap.longitude = coord.longitude
                }
                if let addr { snap.address = addr }
                if flag.trySet() { cont.resume() }
            }
            probe.request { coord, addr in
                DispatchQueue.main.async { finish(coord, addr) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
                if flag.trySet() { cont.resume() }
            }
        }
        return snap
    }
}

struct ScanOrb: View {
    @EnvironmentObject var store: ThemeStore
    @State private var spin = false
    @State private var pulse = false

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.12), lineWidth: 1).frame(width: 168)
            Circle()
                .trim(from: 0, to: 0.72)
                .stroke(LinearGradient(colors: [Color(hex: store.theme.accentHex), Color(hex: store.theme.secondaryHex), .clear], startPoint: .leading, endPoint: .trailing), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .frame(width: 132)
                .rotationEffect(.degrees(spin ? 360 : 0))
                .animation(.linear(duration: 1.8).repeatForever(autoreverses: false), value: spin)
            Circle().fill(Color(hex: store.theme.accentHex).opacity(0.25)).frame(width: 70)
                .scaleEffect(pulse ? 1.15 : 0.85)
                .animation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true), value: pulse)
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(.white)
        }
        .onAppear { spin = true; pulse = true }
    }
}
