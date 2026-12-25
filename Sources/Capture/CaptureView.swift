import SwiftUI
import CFNetwork

struct CaptureView: View {
    @EnvironmentObject var store: ThemeStore
    @State private var flows: [FlowRecord] = []
    @State private var filter = ""
    @State private var selected: FlowRecord?
    @State private var running = false
    @State private var proxyReady = false
    @State private var caTrusted = false

    private var filtered: [FlowRecord] {
        let list = flows.reversed()
        guard !filter.isEmpty else { return Array(list) }
        return list.filter {
            $0.host.localizedCaseInsensitiveContains(filter) ||
            $0.path.localizedCaseInsensitiveContains(filter) ||
            $0.method.localizedCaseInsensitiveContains(filter)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackground()
                ScrollView {
                    VStack(spacing: 14) {
                        statusCard
                        tutorialCard
                        if !flows.isEmpty { filterBar }
                        if filtered.isEmpty { emptyCard } else { flowList }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("抓包")
            .onAppear { reload() }
            .onReceive(NotificationCenter.default.publisher(for: .flowsUpdated)) { _ in reload() }
            .sheet(item: $selected) { f in detail(f) }
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(running ? "本地代理运行中" : "本地代理已停止",
                      systemImage: running ? "wave.3.right.circle.fill" : "wave.3.right.circle")
                    .font(.headline)
                    .foregroundStyle(running ? Color(hex: store.theme.accentHex) : .white.opacity(0.8))
                Spacer()
                Toggle("", isOn: Binding(get: { running }, set: { on in
                    if on { ProxyServer.shared.start(); BackgroundKeeper.shared.start() }
                    else { ProxyServer.shared.stop() }
                    running = ProxyServer.shared.running
                })).labelsHidden()
            }
            infoLine("监听地址", "127.0.0.1:\(ProxyServer.port)")
            infoLine("Wi-Fi 代理", proxyReady ? "已指向本机代理" : "未配置")
            infoLine("根证书", caTrusted ? "已安装并信任" : "未安装或未信任")
            Text("抓包数据写入共享容器 flows.jsonl，仅保留最近 300 条。")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(18)
        .glassCard(AnyShape(RoundedRectangle(cornerRadius: 24, style: .continuous)))
    }

    private var tutorialCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("本地抓包教程", systemImage: "book").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            Text("""
            1. 在启动页导出证书并安装描述文件，再到 设置 → 通用 → 关于本机 → 证书信任设置 打开完全信任
            2. 设置 → Wi-Fi → 当前网络 → 配置代理 → 手动：服务器 127.0.0.1，端口 \(ProxyServer.port)
            3. 回到本页确认“本地代理运行中”，打开目标 App 产生流量
            4. 流量会实时出现在下方列表，点开可查看响应片段，长按可复制
            5. 退出软件前请把 Wi-Fi 代理改回“关闭”，否则其他 App 的网络会指向已停止的代理
            """)
                .font(.caption2).foregroundStyle(.white.opacity(0.72))
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(AnyShape(RoundedRectangle(cornerRadius: 22, style: .continuous)))
    }

    private var filterBar: some View {
        HStack(spacing: 10) {
            TextField("按域名 / 路径 / 方法过滤", text: $filter)
                .textFieldStyle(.plain)
                .font(.caption)
                .padding(10)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Button {
                SharedStore.clearFlows()
                flows = []
            } label: {
                Image(systemName: "trash").foregroundStyle(.red).padding(10)
            }
            .buttonStyle(.plain)
        }
    }

    private var emptyCard: some View {
        Text("暂无流量记录")
            .font(.footnote).foregroundStyle(.secondary)
            .padding(24).frame(maxWidth: .infinity)
            .glassCard(AnyShape(RoundedRectangle(cornerRadius: 20, style: .continuous)))
    }

    private var flowList: some View {
        ForEach(filtered) { f in
            Button {
                selected = f
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(f.method).font(.caption.bold()).foregroundStyle(Color(hex: store.theme.accentHex))
                        Text(f.host).font(.caption).lineLimit(1).foregroundStyle(.white)
                        Spacer()
                        Text("\(f.bytes)B").font(.caption2).foregroundStyle(.secondary)
                    }
                    Text(f.path).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    Text(f.ts.formatted(date: .omitted, time: .standard))
                        .font(.caption2).foregroundStyle(.white.opacity(0.35))
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(AnyShape(RoundedRectangle(cornerRadius: 18, style: .continuous)))
            }
            .buttonStyle(.plain)
        }
    }

    private func detail(_ f: FlowRecord) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    infoLine("域名", f.host)
                    infoLine("方法", f.method)
                    infoLine("路径", f.path)
                    infoLine("大小", "\(f.bytes) 字节")
                    infoLine("协议", f.scheme)
                    infoLine("时间", f.ts.formatted(date: .abbreviated, time: .standard))
                    Text("响应片段").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(f.snippet.isEmpty ? "（无文本内容）" : f.snippet)
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    ShareLink(item: "\(f.method) \(f.host)\(f.path)\n\n\(f.snippet)") {
                        Label("分享记录", systemImage: "square.and.arrow.up").font(.caption)
                    }
                }
                .padding(18)
            }
            .navigationTitle("流量详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { selected = nil }
                }
            }
        }
    }

    private func infoLine(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top) {
            Text(k).font(.caption).foregroundStyle(.white.opacity(0.55)).frame(width: 76, alignment: .leading)
            Text(v).font(.caption).foregroundStyle(.white)
            Spacer(minLength: 0)
        }
    }

    private func reload() {
        flows = Array(SharedStore.loadFlows().suffix(300))
        running = ProxyServer.shared.running
        caTrusted = CertAuthority.shared.isTrusted()
        proxyReady = LaunchGateView.proxyConfigured()
    }
}
