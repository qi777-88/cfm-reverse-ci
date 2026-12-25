import SwiftUI

struct AnalyzerView: View {
    @EnvironmentObject var store: ThemeStore
    @State private var text = ""
    @State private var accounts: [DataAccount] = []
    @State private var showTutorial = true

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackground()
                ScrollView {
                    VStack(spacing: 14) {
                        tutorialCard
                        inputCard
                        if !accounts.isEmpty { exportBar }
                        ForEach($accounts) { $acc in accountCard($acc) }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("数据分析")
        }
        .onAppear { accounts = SharedStore.loadAccounts() }
        .onChange(of: accounts) { new in SharedStore.saveAccounts(new) }
    }

    private var tutorialCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showTutorial.toggle() }
            } label: {
                HStack {
                    Label("使用教程", systemImage: "book")
                    Spacer()
                    Image(systemName: showTutorial ? "chevron.up" : "chevron.down")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            if showTutorial {
                Text("1. 复制包含账号/密码/链接/区服的整段文本\n2. 粘贴到下方输入框\n3. 点击“识别并保存”自动拆出字段\n4. 列表支持改名、单条导出、批量导出与删除\n5. 在“上号”页选择保存的数据号，填入游戏包名与 URL Scheme 即可拉起")
                    .font(.caption).foregroundStyle(.white.opacity(0.75))
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(AnyShape(RoundedRectangle(cornerRadius: 22, style: .continuous)))
    }

    private var inputCard: some View {
        VStack(spacing: 12) {
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text("粘贴识别文本…").font(.caption).foregroundStyle(.secondary).padding(.top, 10).padding(.leading, 6)
                }
                TextEditor(text: $text)
                    .frame(height: 120)
                    .scrollContentBackground(.hidden)
                    .font(.caption)
            }
            .padding(10)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            Button {
                let found = DataAccountParser.parse(text)
                accounts.append(contentsOf: found)
                text = ""
            } label: {
                Text("识别并保存")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(LinearGradient(colors: [Color(hex: store.theme.accentHex), Color(hex: store.theme.secondaryHex)], startPoint: .leading, endPoint: .trailing), in: store.theme.shape.shape(radius: store.theme.cornerRadius))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .glassCard(AnyShape(RoundedRectangle(cornerRadius: 22, style: .continuous)))
    }

    private var exportBar: some View {
        HStack {
            Text("已保存 \(accounts.count) 条").font(.caption).foregroundStyle(.secondary)
            Spacer()
            ShareLink(item: DataAccountParser.exportJSON(accounts)) {
                Label("批量导出", systemImage: "square.and.arrow.up")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.white.opacity(0.1), in: Capsule())
            }
            Button {
                accounts.removeAll()
            } label: {
                Label("清空", systemImage: "trash")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.red.opacity(0.25), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(.white)
    }

    private func accountCard(_ acc: Binding<DataAccount>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("名称", text: acc.name)
                    .font(.subheadline.weight(.semibold))
                    .textFieldStyle(.plain)
                    .padding(8)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Button {
                    if let idx = accounts.firstIndex(where: { $0.id == acc.wrappedValue.id }) {
                        accounts.remove(at: idx)
                    }
                } label: {
                    Image(systemName: "trash").foregroundStyle(.red)
                }
                .buttonStyle(.plain)
            }
            if let v = acc.wrappedValue.account { field("账号", v) }
            if let v = acc.wrappedValue.password { field("密码", v) }
            if let v = acc.wrappedValue.server { field("区服", v) }
            if let v = acc.wrappedValue.link { field("链接", v) }
            if let v = acc.wrappedValue.token { field("Token", String(v.prefix(28)) + (v.count > 28 ? "…" : "")) }
            ShareLink(item: DataAccountParser.exportJSON([acc.wrappedValue])) {
                Label("导出此条", systemImage: "square.and.arrow.up").font(.caption2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(AnyShape(RoundedRectangle(cornerRadius: 22, style: .continuous)))
    }

    private func field(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top) {
            Text(k).font(.caption).foregroundStyle(.secondary).frame(width: 48, alignment: .leading)
            Text(v).font(.caption).foregroundStyle(.white.opacity(0.9))
            Spacer(minLength: 0)
        }
    }
}
