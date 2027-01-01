import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case today, vitals, train, body
    var id: String { rawValue }
    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var icon: String {
        switch self {
        case .today: return "sun.horizon"
        case .vitals: return "waveform.path.ecg"
        case .train: return "dumbbell"
        case .body: return "figure.stand"
        }
    }
}

struct FloatingTabs: View {
    @Binding var tab: AppTab
    let recording: Bool
    @Namespace private var space
    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { t in
                Button { withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) { tab = t } } label: {
                    VStack(spacing: 4) {
                        Image(systemName: t.icon).font(.system(size: 18, weight: .medium)).symbolVariant(tab == t ? .fill : .none)
                            .symbolEffect(.bounce, value: tab == t)
                            .overlay(alignment: .topTrailing) { if recording && t == .train { StatusDot(color: Glow.coral, active: true).offset(x: 9, y: -4) } }
                        Text(t.title).font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(tab == t ? Glow.text : Glow.soft)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background { if tab == t { Capsule().fill(Glow.teal.opacity(0.18)).overlay(Capsule().strokeBorder(Glow.teal.opacity(0.5))).matchedGeometryEffect(id: "tab", in: space) } }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain).accessibilityAddTraits(tab == t ? .isSelected : [])
            }
        }
        .padding(5).background(.ultraThinMaterial, in: Capsule()).overlay(Capsule().strokeBorder(Glow.line))
        .shadow(color: .black.opacity(0.4), radius: 18, y: 8).padding(.horizontal, 22)
        .sensoryFeedback(.selection, trigger: tab)
    }
}
