import SwiftUI

struct AuroraBackground: View {
    @EnvironmentObject var store: ThemeStore

    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let phase = Float((sin(t * 0.35) + 1) / 2)
            let a = Color(hex: store.theme.accentHex)
            let b = Color(hex: store.theme.secondaryHex)

            if #available(iOS 18.0, *) {
                MeshGradient(width: 3, height: 3,
                    points: [
                        [0, 0], [0.25 + phase * 0.5, 0], [1, 0],
                        [0, 0.4], [0.5, 0.3 + phase * 0.4], [1, 0.6],
                        [0, 1], [0.7 - phase * 0.4, 1], [1, 1]
                    ],
                    colors: [a.opacity(0.55), b.opacity(0.25), .black,
                             b.opacity(0.3), a.opacity(0.2), .black,
                             .black, a.opacity(0.25), b.opacity(0.4)])
                .background(.black)
            } else {
                LinearGradient(colors: [a.opacity(0.35), b.opacity(0.2), .black],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .ignoresSafeArea()
    }
}
