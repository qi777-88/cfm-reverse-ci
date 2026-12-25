import SwiftUI

struct LauncherView: View {
    @EnvironmentObject var store: ThemeStore
    @State private var accounts: [DataAccount] = []
    @AppStorage("qz.launcher.scheme") private var scheme = ""
    @AppStorage("qz.launcher.bundle") private var bundleID = ""
    @State private var status = ""

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackground()
                ScrollView {
                    VStack(spacing: 14) {
                        targetCard
                        if accounts.isEmpty {
                            Text("暂无数据号，请先在“分析”页识别并保存")
                                .font(.caption).foregroundStyle(.secondary)
                                .padding(24).frame(maxWidth: .infinity)
                                .glassCard(AnyShape(RoundedRectangle(cornerRadius: 20, style: .continuous)))
                        }
                        ForEach(accounts) { a in accountRow(a) }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("上号器")
        }
        .onAppear { accounts = SharedStore.loadAccounts() }
    }

    private var targetCard: some View {
        VStack(spacing: 10) {
            TextField("目标包名 如 com.xxx.game", text: $bundleID)
                .textFieldStyle(.plain)
                .font(.caption)
                .padding(10)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            TextField("URL Scheme 如 game://", text: $scheme)
                .textFieldStyle(.plain)
                .font(.caption)
                .padding(10)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            if !status.isEmpty {
                Text(status).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .glassCard(AnyShape(RoundedRectangle(cornerRadius: 22, style: .continuous)))
    }

    private func accountRow(_ a: DataAccount) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(a.name).font(.subheadline.weight(.semibold))
            if let v = a.account { Text("账号：\(v)").font(.caption) }
            if let v = a.server { Text("区服：\(v)").font(.caption) }
            if let v = a.link { Text("链接：\(v.prefix(40))").font(.caption).lineLimit(1) }
            Button {
                launch()
            } label: {
                Text("跳转游戏")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color(hex: store.theme.accentHex).opacity(0.85), in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(AnyShape(RoundedRectangle(cornerRadius: 20, style: .continuous)))
    }

    private func launch() {
        let installed = InstalledAppsProvider.load().contains { $0.id == bundleID }
        guard let url = URL(string: scheme), !scheme.isEmpty else {
            status = "Scheme 无效"
            return
        }
        if !bundleID.isEmpty && !installed {
            status = "未检测到目标应用（侧载环境可能读不到应用列表）"
            return
        }
        UIApplication.shared.open(url) { ok in
            status = ok ? "已拉起 \(scheme)" : "拉起失败，请确认 Scheme 已配置"
        }
    }
}
