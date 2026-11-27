import SwiftUI

struct AppsTerminalView: View {
    @EnvironmentObject var api: KixouAPI
    @State private var command = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Terminal rapide (PC)") {
                    HStack {
                        TextField("Commande PowerShell...", text: $command)
                            .textInputAutocapitalization(.never)
                        Button("Exécuter") {
                            let cmd = command
                            guard !cmd.isEmpty else { return }
                            Task { await api.runTerminal(cmd) }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    if !api.terminalOutput.isEmpty {
                        Text(api.terminalOutput)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                }

                Section("Applications") {
                    Button("Actualiser les apps") { Task { await api.fetchApps() } }
                    ForEach(api.apps) { app in
                        HStack {
                            Text(app.name)
                            Spacer()
                            if app.running == true {
                                Button("Tuer", role: .destructive) { Task { await api.killApp(app.id) } }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            } else {
                                Button("Lancer") { Task { await api.launchApp(app.id) } }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                            }
                        }
                    }
                }

                Section("Processus & Bloatware") {
                    HStack {
                        Button("Réduire Bloat") { Task { await api.shedBloat() } }
                            .buttonStyle(.bordered)
                        Spacer()
                        Button("Restaurer") { Task { await api.restoreBloat() } }
                            .buttonStyle(.bordered)
                    }
                    ForEach(api.processes.prefix(15)) { proc in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(proc.name).font(.subheadline)
                                Text(String(format: "PID %d • %.1f%% CPU • %.0f Mo", proc.pid, proc.cpu_percent ?? 0, proc.memory_mb ?? 0))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Kill", role: .destructive) { Task { await api.killProcess(pid: proc.pid) } }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }
            }
            .navigationTitle("Apps & Processus")
            .task {
                await api.fetchApps()
                await api.fetchProcesses()
            }
        }
    }
}
