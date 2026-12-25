import SwiftUI

enum ButtonShapeKind: String, Codable, CaseIterable, Identifiable {
    case capsule, rounded, circle, rect
    var id: String { rawValue }
    var label: String {
        switch self {
        case .capsule: return "胶囊"
        case .rounded: return "圆角"
        case .circle: return "圆形"
        case .rect: return "直角"
        }
    }
    func shape(radius: CGFloat) -> AnyShape {
        switch self {
        case .capsule: return AnyShape(Capsule())
        case .rounded: return AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        case .circle: return AnyShape(Circle())
        case .rect: return AnyShape(Rectangle())
        }
    }
}

struct TabSpec: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var icon: String
}

struct AppTheme: Codable, Equatable {
    var accentHex: String = "#2E7CF6"
    var secondaryHex: String = "#7C5CFF"
    var shape: ButtonShapeKind = .rounded
    var cornerRadius: Double = 18
    var glass: Bool = true
    var tabs: [TabSpec] = [
        TabSpec(id: "capture", title: "抓包", icon: "dot.radiowaves.left.and.right"),
        TabSpec(id: "apps", title: "应用", icon: "square.grid.2x2"),
        TabSpec(id: "analyzer", title: "分析", icon: "text.viewfinder"),
        TabSpec(id: "launcher", title: "上号", icon: "arrow.up.forward.app"),
        TabSpec(id: "device", title: "本机", icon: "iphone.gen3"),
        TabSpec(id: "appearance", title: "外观", icon: "paintpalette")
    ]
}

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        self.init(red: Double((v >> 16) & 0xFF) / 255,
                  green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255)
    }
    var hexString: String {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

final class ThemeStore: ObservableObject {
    @Published var theme: AppTheme { didSet { save() } }
    private let key = "qz.theme.v1"

    init() {
        if let d = UserDefaults.standard.data(forKey: key),
           let t = try? JSONDecoder().decode(AppTheme.self, from: d) {
            theme = t
        } else {
            theme = AppTheme()
        }
        for def in AppTheme().tabs where !theme.tabs.contains(where: { $0.id == def.id }) {
            theme.tabs.append(def)
        }
        save()
    }

    private func save() {
        if let d = try? JSONEncoder().encode(theme) {
            UserDefaults.standard.set(d, forKey: key)
        }
    }
}

struct GlassCard: ViewModifier {
    var shape: AnyShape
    func body(content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.stroke(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
            .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
    }
}

extension View {
    func glassCard(_ s: AnyShape) -> some View { modifier(GlassCard(shape: s)) }
}
