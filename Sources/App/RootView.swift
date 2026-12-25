import SwiftUI

struct RootView: View {
    @EnvironmentObject var store: ThemeStore
    @State private var selection = "capture"

    var body: some View {
        ZStack {
            AuroraBackground()
            VStack(spacing: 0) {
                page(selection)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                customTabBar
            }
        }
    }

    @ViewBuilder private func page(_ id: String) -> some View {
        switch id {
        case "capture":    CaptureView()
        case "apps":       AppListView()
        case "analyzer":   AnalyzerView()
        case "launcher":   LauncherView()
        case "device":     DeviceDashboardView()
        default:           AppearanceView()
        }
    }

    private var customTabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(store.theme.tabs) { tab in
                    Button {
                        withAnimation(.spring(duration: 0.25)) { selection = tab.id }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: tab.icon)
                            Text(tab.title)
                        }
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .foregroundStyle(selection == tab.id ? .white : .white.opacity(0.6))
                        .background(
                            store.theme.shape.shape(radius: store.theme.cornerRadius)
                                .fill(selection == tab.id
                                      ? AnyShapeStyle(LinearGradient(colors: [Color(hex: store.theme.accentHex), Color(hex: store.theme.secondaryHex)], startPoint: .leading, endPoint: .trailing))
                                      : AnyShapeStyle(Color.white.opacity(0.08)))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }
}
