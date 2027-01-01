import SwiftUI

struct RingView: View {
    @ObservedObject var ring: RingSync
    let device: Device?
    let onSync: () -> Void
    let onHelp: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var detail: String {
        switch ring.link {
        case .idle: return "Your ring saves readings by itself. The app connects when you sync or open live heart rate."
        case .connected: return "Your iPhone is talking to your ring right now."
        case .failed(let why): return why
        case .unpaired: return "Pair your ring to start."
        default: return ring.busy && !ring.status.isEmpty ? ring.status : "Keep your ring close to your phone."
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    ZStack {
                        Circle().fill(Glow.teal.opacity(0.14)).blur(radius: 34)
                        Circle().strokeBorder(LinearGradient(colors: [Glow.hex(0x5b6580), Glow.hex(0xe9eefb), Glow.hex(0x3a4256), Glow.hex(0xaab6d0)],
                                                             startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 20)
                        Circle().inset(by: 20).strokeBorder(Color.black.opacity(0.45), lineWidth: 6)
                        if let pct = ring.battery ?? device?.battery_pct {
                            VStack(spacing: 2) {
                                Text("\(pct)%").font(Glow.number(34)).foregroundStyle(pct < 20 ? Glow.coral : Glow.text)
                                Text("battery").font(.footnote).foregroundStyle(Glow.soft)
                            }
                        }
                    }
                    .frame(width: 176, height: 176).padding(.vertical, 18)
                    VStack(spacing: 8) {
                        HStack(spacing: 10) {
                            StatusDot(color: ring.link.color, active: ring.link.active)
                            Text(ring.link.title(syncedAt: ring.lastSuccessfulSyncAt)).font(.title3.weight(.medium))
                        }
                        Text(detail).font(.subheadline).foregroundStyle(Glow.soft).multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button(action: onSync) {
                        Text(ring.busy ? "Syncing…" : "Sync now").font(.headline).foregroundStyle(Glow.hex(0x0b0f18))
                            .frame(maxWidth: .infinity, minHeight: 54).background(Glow.brand, in: Capsule())
                    }
                    .disabled(ring.busy || ring.link == .unpaired).opacity(ring.busy ? 0.6 : 1).padding(.vertical, 8)

                    VStack(alignment: .leading, spacing: 16) {
                        Text("Always measuring").font(.headline.weight(.medium))
                        ForEach(RingSensor.allCases) { sensor in
                            HStack(spacing: 12) {
                                Image(systemName: sensor.icon).foregroundStyle(Glow.teal).frame(width: 24)
                                Text(sensor.title)
                                Spacer()
                                switch ring.sensors[sensor.rawValue] {
                                case true?: Label("On", systemImage: "checkmark").foregroundStyle(Glow.teal)
                                case false?: Text("Ring refused").foregroundStyle(Glow.coral)
                                case nil: Text("Checked at next sync").foregroundStyle(Glow.soft)
                                }
                            }
                            .font(.subheadline)
                        }
                    }
                    .glowCard()
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Battery").font(.headline.weight(.medium))
                        row("Charge", (ring.battery ?? device?.battery_pct).map { "\($0)%" } ?? "Not read yet")
                        row("Time left", BatteryLog.daysLeft(BatteryLog.load()).map { "About \($0.formatted(.number.precision(.fractionLength(1)))) days" } ?? "Learning from use")
                        if let v = device?.battery_v { row("Voltage", String(format: "%.2f V", v)) }
                        Text("The ring doesn’t report battery wear. If “Time left” from a full charge keeps shrinking, that’s the sign of an ageing battery.")
                            .font(.footnote).foregroundStyle(Glow.soft)
                    }
                    .glowCard()
                    VStack(spacing: 14) {
                        row("Last sync", ring.lastSuccessfulSyncAt.map { TodayView.ago($0) } ?? "Not yet")
                        row("Last background sync", ring.lastBackgroundSyncAt.map { TodayView.ago($0) } ?? "Not yet")
                        row("Serial number", ring.knownSerial ?? device?.serial ?? "Not known yet")
                        row("Firmware", device?.firmware ?? "Not known yet")
                        row("Readings saved", (device?.raw_events ?? device?.total_events)?.formatted() ?? "0")
                    }
                    .glowCard()
                    Button(action: onHelp) {
                        HStack {
                            Label("Pairing key, backup and help", systemImage: "key")
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Glow.soft)
                        }
                        .glowCard()
                    }
                }
                .foregroundStyle(Glow.text).buttonStyle(.plain)
                .padding(.horizontal, 20).padding(.bottom, 28)
            }
            .background(GlowBackground(tint: Glow.teal))
            .navigationTitle("Your ring").navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.tint(Glow.teal) } }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack { Text(label).foregroundStyle(Glow.soft); Spacer(); Text(value).monospacedDigit() }.font(.subheadline)
    }
}
