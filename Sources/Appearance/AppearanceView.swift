import SwiftUI

struct AppearanceView: View {
    @EnvironmentObject var store: ThemeStore

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackground()
                ScrollView {
                    VStack(spacing: 14) {
                        colorCard
                        shapeCard
                        tabCard
                        Button("恢复默认") { store.theme = AppTheme() }
                            .font(.footnote.weight(.semibold))
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity)
                            .background(Color.white.opacity(0.1), in: Capsule())
                            .foregroundStyle(.white)
                            .buttonStyle(.plain)
                    }
                    .padding(16)
                }
            }
            .navigationTitle("外观")
        }
    }

    private var colorCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("配色", systemImage: "paintpalette").font(.headline)
            ColorPicker("主色", selection: colorBinding(\.accentHex), supportsOpacity: false)
            ColorPicker("辅色", selection: colorBinding(\.secondaryHex), supportsOpacity: false)
            Toggle("液态玻璃", isOn: $store.theme.glass)
        }
        .font(.subheadline)
        .foregroundStyle(.white)
        .padding(18)
        .glassCard(AnyShape(RoundedRectangle(cornerRadius: 22, style: .continuous)))
    }

    private var shapeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("按钮形状", systemImage: "square.on.circle").font(.headline)
            Picker("形状", selection: $store.theme.shape) {
                ForEach(ButtonShapeKind.allCases) { s in
                    Text(s.label).tag(s)
                }
            }
            .pickerStyle(.segmented)
            HStack {
                Text("圆角按钮")
                Slider(value: $store.theme.cornerRadius, in: 0...36, step: 1)
                    .disabled(store.theme.shape != .rounded)
                Text("\(Int(store.theme.cornerRadius))")
                    .font(.caption.monospacedDigit())
                    .frame(width: 30)
            }
            .font(.caption)
            .foregroundStyle(.white.opacity(store.theme.shape == .rounded ? 1 : 0.4))
            Text("仅“圆角”形状的按钮生效，卡片与页面圆角保持独立。")
                .font(.caption2).foregroundStyle(.white.opacity(0.5))
        }
        .padding(18)
        .glassCard(AnyShape(RoundedRectangle(cornerRadius: 22, style: .continuous)))
    }

    private var tabCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("页面与按键", systemImage: "square.grid.2x2").font(.headline)
            ForEach($store.theme.tabs) { $tab in
                HStack(spacing: 10) {
                    Image(systemName: tab.icon).frame(width: 26).foregroundStyle(Color(hex: store.theme.accentHex))
                    TextField("名称", text: $tab.title)
                        .textFieldStyle(.plain)
                        .font(.caption)
                        .padding(8)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    TextField("SF Symbol", text: $tab.icon)
                        .textFieldStyle(.plain)
                        .font(.caption2)
                        .padding(8)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .frame(width: 110)
                }
            }
        }
        .padding(18)
        .glassCard(AnyShape(RoundedRectangle(cornerRadius: 22, style: .continuous)))
    }

    private func colorBinding(_ keyPath: WritableKeyPath<AppTheme, String>) -> Binding<Color> {
        Binding(
            get: { Color(hex: store.theme[keyPath: keyPath]) },
            set: { store.theme[keyPath: keyPath] = $0.hexString }
        )
    }
}
