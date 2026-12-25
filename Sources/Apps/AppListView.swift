import SwiftUI

struct AppListView: View {
    @EnvironmentObject var store: ThemeStore
    @State private var apps: [InstalledApp] = []
    @State private var query = ""
    @State private var loading = false
    @State private var diag: [String] = []

    private var filtered: [InstalledApp] {
        guard !query.isEmpty else { return apps }
        return apps.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackground()
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if filtered.isEmpty && !loading {
                            emptyCard
                        }
                        ForEach(filtered) { app in
                            row(app)
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("应用")
            .searchable(text: $query, prompt: "搜索应用 / 包名")
            .onAppear { load() }
            .refreshable { load() }
        }
    }

    private var emptyCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "square.grid.2x2").font(.largeTitle)
            Text("未读取到应用列表").font(.headline)
            Text("此功能依赖系统私有接口，需在侧载 / TrollStore / 越狱环境运行")
                .font(.caption).multilineTextAlignment(.center).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(diag, id: \.self) { line in
                    Text(line).font(.caption2.monospaced()).foregroundStyle(.secondary)
                }
            }
            .padding(.top, 6)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .glassCard(AnyShape(RoundedRectangle(cornerRadius: 22, style: .continuous)))
    }

    private func row(_ app: InstalledApp) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: store.theme.accentHex), Color(hex: store.theme.secondaryHex)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 42, height: 42)
                .overlay(Text(String(app.name.prefix(1))).font(.headline).foregroundStyle(.white))
            VStack(alignment: .leading, spacing: 3) {
                Text(app.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(app.id).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text("v\(app.version)").font(.caption2.monospaced())
                if app.isSystem {
                    Text("系统").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .glassCard(AnyShape(RoundedRectangle(cornerRadius: 20, style: .continuous)))
    }

    private func load() {
        loading = true
        apps = InstalledAppsProvider.load()
        diag = InstalledAppsProvider.diagnostics
        loading = false
    }
}
