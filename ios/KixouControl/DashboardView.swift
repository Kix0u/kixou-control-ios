import SwiftUI

struct DashboardView: View {
    @EnvironmentObject var api: KixouAPI
    @State private var gpuWatts: Double = 115

    var body: some View {
        NavigationStack {
            List {
                Section("Profils de puissance") {
                    HStack(spacing: 10) {
                        ProfileButton(title: "ULTRA-ECO", color: .green, active: api.snapshot.profile == "ULTRA_ECO") {
                            Task { await api.setProfile("ULTRA_ECO") }
                        }
                        ProfileButton(title: "LIGHT-ECO", color: .orange, active: api.snapshot.profile == "LIGHT_ECO") {
                            Task { await api.setProfile("LIGHT_ECO") }
                        }
                        ProfileButton(title: "STOCK", color: .blue, active: api.snapshot.profile == "STOCK_GAMING" || api.snapshot.profile == "STOCK") {
                            Task { await api.setProfile("STOCK_GAMING") }
                        }
                    }
                    Toggle("Mode Nuit Silencieux", isOn: Binding(
                        get: { api.nightActive },
                        set: { val in Task { await api.toggleNightMode(val) } }
                    ))
                }

                Section("Télémétrie en direct") {
                    LabeledContent("CPU", value: String(format: "%.0f°C • %.1f W • %.0f%%", api.snapshot.cpu_temp_c ?? 0, api.snapshot.cpu_power_w ?? 0, api.snapshot.cpu_usage_pct ?? 0))
                    LabeledContent("GPU", value: String(format: "%.0f°C • %.1f W", api.snapshot.gpu_temp_c ?? 0, api.snapshot.gpu_power_w ?? 0))
                    LabeledContent("RAM", value: String(format: "%.1f / %.0f Go", api.snapshot.ram_used_gb ?? 0, api.snapshot.ram_total_gb ?? 0))
                    LabeledContent("Hotspot", value: String(format: "%.1f Mbps • %d clients", api.snapshot.hotspot_total_mbps ?? 0, api.snapshot.active_clients_count ?? 0))
                }

                Section("Limite GPU (TDP)") {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Plafond GPU : \(Int(gpuWatts)) W")
                            Spacer()
                            Button("Appliquer") { Task { await api.setGpuLimit(watts: Int(gpuWatts)) } }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                        }
                        Slider(value: $gpuWatts, in: 60...180, step: 5)
                    }
                    Button("Réinitialiser les limites Stock", role: .destructive) {
                        Task { await api.resetLimits() }
                    }
                }

                if let s = api.savings {
                    Section("Économies estimées (0.25 €/kWh)") {
                        LabeledContent("Puissance économisée", value: String(format: "%.1f W", s.saved_w))
                        LabeledContent("Par jour", value: String(format: "%.2f kWh (%.2f €)", s.saved_kwh_day, s.saved_eur_day))
                        LabeledContent("Par mois", value: String(format: "%.2f €", s.saved_eur_month))
                    }
                }
            }
            .navigationTitle("Kixou Control")
            .task { await api.fetchNightStatus() }
        }
    }
}

struct ProfileButton: View {
    let title: String
    let color: Color
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.bold())
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(active ? color : color.opacity(0.2))
                .foregroundColor(active ? .white : color)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }
}
