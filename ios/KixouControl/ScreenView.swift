import SwiftUI
import UIKit
import Foundation

struct ScreenView: View {
    @EnvironmentObject var api: KixouAPI
    @Environment(\.scenePhase) private var scenePhase

    @State private var monitorIndex = 1
    @State private var quality = "medium"
    @State private var textToSend = ""
    @State private var command = ""
    @State private var lastDrag: CGSize = .zero
    @State private var showAddApp = false
    @State private var newAppName = ""
    @State private var newAppPath = ""
    @State private var didLoad = false
    @State private var showFullscreen = false

    private let keyChips: [(String, String)] = [
        ("Entrée", "enter"), ("Échap", "esc"), ("Tab", "tab"),
        ("Espace", "space"), ("Retour", "backspace"),
        ("Alt+F4", "alt_f4"), ("Win+D", "win_d")
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                screenCard
                trackpadCard
                keyboardCard
                displayCard
                appsCard
                terminalCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .background(KixouBackground())
        .navigationTitle("Écran & Apps")
        .navigationBarTitleDisplayMode(.large)
        .refreshable { await loadAll() }
        .task {
            if !didLoad {
                didLoad = true
                await loadAll()
            }
            if !api.isStreamingScreen { startStream() }
        }
        .onChange(of: monitorIndex) { _, _ in configureStream() }
        .onChange(of: quality) { _, _ in configureStream() }
        .onChange(of: scenePhase) { _, phase in
            // iOS suspends the socket in the background: restart cleanly when
            // the user comes back instead of showing a frozen last frame.
            if phase == .background {
                api.stopScreenStream()
            } else if phase == .active && !api.isStreamingScreen {
                startStream()
            }
        }
        .onDisappear {
            // A fullScreenCover keeps the stream alive; leaving the screen stops it.
            if !showFullscreen { api.stopScreenStream() }
        }
        .sheet(isPresented: $showAddApp) {
            addAppSheet
                .presentationDetents([.medium])
        }
        .fullScreenCover(isPresented: $showFullscreen) {
            ScreenFullscreenView(api: api, monitor: streamMonitor)
        }
    }

    private var streamMonitor: Int { max(0, monitorIndex) }

    /// Index 0 is the combined virtual desktop ("Tous"), 1..n the physical
    /// screens. The server clamps out-of-range values defensively.
    private var monitorChoices: [Int] {
        let indices = Array(api.monitors.indices)
        return indices.isEmpty ? [1] : indices
    }

    private func loadAll() async {
        await api.fetchMonitors()
        await api.fetchApps()
    }

    private func startStream() {
        api.startScreenStream(monitor: streamMonitor, quality: quality, fps: 8)
    }

    private func configureStream() {
        if api.isStreamingScreen {
            api.configureScreenStream(monitor: streamMonitor, quality: quality)
        } else {
            startStream()
        }
    }

    // MARK: - Screen

    private var screenBadge: String {
        guard api.isStreamingScreen else { return api.screenImage == nil ? "NO FRAME" : "PAUSE" }
        if api.screenFallbackActive { return "CAPTURE" }
        return api.screenStreamFPS >= 1
            ? String(format: "%.0f FPS", api.screenStreamFPS)
            : "LIVE"
    }

    private var screenCard: some View {
        KixouCard(title: "Écran distant", icon: "display",
                  badge: screenBadge,
                  badgeTone: api.isStreamingScreen ? .green : (api.screenImage == nil ? .orange : .neutral)) {
            HStack(spacing: 8) {
                Picker("Moniteur", selection: $monitorIndex) {
                    ForEach(monitorChoices, id: \.self) { index in
                        Text(index == 0 ? "Tous" : "Écran \(index)").tag(index)
                    }
                }
                .pickerStyle(.menu)
                .tint(KixouTheme.cyan)

                Spacer()

                Picker("Qualité", selection: $quality) {
                    Text("Basse").tag("low")
                    Text("Moyenne").tag("medium")
                    Text("Haute").tag("high")
                }
                .pickerStyle(.segmented)
                .frame(width: 190)
            }

            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(KixouTheme.cardRaised)

                if let image = api.screenImage {
                    GeometryReader { geo in
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .contentShape(Rectangle())
                            .gesture(
                                SpatialTapGesture()
                                    .onEnded { value in
                                        // Map the tap onto the letterboxed image
                                        // instead of the whole card, otherwise
                                        // clicks drift towards the top-left.
                                        let imageSize = image.size
                                        guard imageSize.width > 0, imageSize.height > 0 else { return }
                                        let scale = min(geo.size.width / imageSize.width,
                                                        geo.size.height / imageSize.height)
                                        let shownWidth = imageSize.width * scale
                                        let shownHeight = imageSize.height * scale
                                        let originX = (geo.size.width - shownWidth) / 2
                                        let originY = (geo.size.height - shownHeight) / 2
                                        let x = (value.location.x - originX) / max(1, shownWidth)
                                        let y = (value.location.y - originY) / max(1, shownHeight)
                                        guard (0...1).contains(x), (0...1).contains(y) else { return }
                                        Task {
                                            await api.clickScreen(xPct: x * 100, yPct: y * 100,
                                                                  monitor: monitorIndex)
                                        }
                                    }
                            )
                    }
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "display.trianglebadge.exclamationmark")
                            .font(.kixou(size: 26, weight: .light))
                            .foregroundStyle(KixouTheme.muted)
                        Text(api.isStreamingScreen ? "Connexion au flux…"
                             : (api.screenStreamError == nil ? "Flux en pause." : "Flux indisponible."))
                            .font(.kixou(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(KixouTheme.muted)
                        if let error = api.screenStreamError {
                            Text(error)
                                .font(.kixou(size: 9, weight: .medium, design: .rounded))
                                .foregroundStyle(KixouTheme.orange)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 18)
                        }
                    }
                }
            }
            .frame(height: 210)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(KixouTheme.stroke, lineWidth: 1)
            )
            .overlay(alignment: .topTrailing) {
                if api.screenImage != nil {
                    Button {
                        KixouHaptics.tap()
                        showFullscreen = true
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.kixou(size: 11, weight: .semibold))
                            .foregroundStyle(.black.opacity(0.85))
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(KixouTheme.cyan.opacity(0.92)))
                    }
                    .buttonStyle(.plain)
                    .padding(8)
                    .accessibilityLabel("Plein écran")
                }
            }

            Text("Touchez l'image pour cliquer à cet endroit sur le PC.")
                .font(.kixou(size: 9, weight: .regular, design: .rounded))
                .foregroundStyle(KixouTheme.muted)

            if api.screenFallbackActive {
                Text("Repli capture HTTP : le WebSocket est bloqué sur ce réseau.")
                    .font(.kixou(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(KixouTheme.orange)
            }

            HStack(spacing: 8) {
                ActionButton(title: api.isStreamingScreen ? "Pause" : "Reprendre",
                             icon: api.isStreamingScreen ? "pause.fill" : "play.fill",
                             tone: .cyan) {
                    if api.isStreamingScreen {
                        api.stopScreenStream()
                    } else {
                        startStream()
                    }
                }
                ActionButton(title: "Peek 3 s", icon: "eye.fill", tone: .purple, filled: false) {
                    Task { await api.peekScreen() }
                }
                ActionButton(title: "Off", icon: "moon.fill", tone: .red, filled: false) {
                    Task { await api.setScreen(on: false) }
                }
                ActionButton(title: "On", icon: "sun.max.fill", tone: .green, filled: false) {
                    Task { await api.setScreen(on: true) }
                }
            }
        }
    }

    // MARK: - Trackpad

    private var trackpadCard: some View {
        KixouCard(title: "Trackpad", icon: "hand.draw.fill", badge: "RELATIF", badgeTone: .purple) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(KixouTheme.cardRaised)
                .overlay(
                    VStack(spacing: 5) {
                        Image(systemName: "hand.draw.fill")
                            .font(.kixou(size: 20, weight: .semibold))
                            .foregroundStyle(KixouTheme.purple)
                        Text("Glissez pour déplacer le curseur")
                            .font(.kixou(size: 9.5, weight: .medium, design: .rounded))
                            .foregroundStyle(KixouTheme.muted)
                    }
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(KixouTheme.stroke, lineWidth: 1)
                )
                .frame(height: 150)
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            let dx = value.translation.width - lastDrag.width
                            let dy = value.translation.height - lastDrag.height
                            lastDrag = value.translation
                            if abs(dx) > 0.4 || abs(dy) > 0.4 {
                                Task { await api.moveMouse(dx: Double(dx) * 1.6, dy: Double(dy) * 1.6) }
                            }
                        }
                        .onEnded { _ in lastDrag = .zero }
                )

            HStack(spacing: 8) {
                ActionButton(title: "Clic G", icon: "cursorarrow.click", tone: .cyan, compact: true) {
                    Task { await api.mouseButton("left", action: "click") }
                }
                ActionButton(title: "Double", icon: "cursorarrow.click.2", tone: .cyan, filled: false, compact: true) {
                    Task {
                        await api.mouseButton("left", action: "click")
                        await api.mouseButton("left", action: "click")
                    }
                }
                ActionButton(title: "Clic D", icon: "cursorarrow.rays", tone: .orange, filled: false, compact: true) {
                    Task { await api.mouseButton("right", action: "click") }
                }
                ActionButton(title: "Molette ↑", icon: "chevron.up", tone: .neutral, filled: false, compact: true) {
                    Task { await api.scrollMouse(amount: 3) }
                }
                ActionButton(title: "Molette ↓", icon: "chevron.down", tone: .neutral, filled: false, compact: true) {
                    Task { await api.scrollMouse(amount: -3) }
                }
            }
        }
    }

    // MARK: - Keyboard

    private var keyboardCard: some View {
        KixouCard(title: "Clavier distant", icon: "keyboard", badge: "SOFT", badgeTone: .cyan) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(keyChips.indices, id: \.self) { index in
                    Button {
                        Task { await api.sendScreenKey(keyChips[index].1) }
                    } label: {
                        Text(keyChips[index].0)
                            .font(.kixou(size: 9.5, weight: .medium, design: .rounded))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(KixouTheme.cardRaised))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(KixouTheme.stroke, lineWidth: 1))
                            .foregroundStyle(KixouTheme.text)
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 8) {
                TextField("Texte à taper sur le PC…", text: $textToSend, axis: .vertical)
                    .lineLimit(1...3)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.kixou(size: 11, weight: .medium, design: .rounded))
                    .padding(9)
                    .background(RoundedRectangle(cornerRadius: 9).fill(KixouTheme.cardRaised))
                Button {
                    let text = textToSend
                    guard !text.isEmpty else { return }
                    textToSend = ""
                    Task { await api.sendScreenText(text) }
                } label: {
                    Image(systemName: "paperplane.fill")
                        .font(.kixou(size: 12, weight: .medium))
                        .foregroundStyle(.black.opacity(0.8))
                        .frame(width: 36, height: 36)
                        .background(RoundedRectangle(cornerRadius: 9).fill(KixouTheme.cyan))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Display

    private var displayCard: some View {
        KixouCard(title: "Topologie d'affichage", icon: "rectangle.3.group",
                  badge: "\(api.monitors.count) SRC", badgeTone: .neutral) {
            HStack(spacing: 8) {
                displayButton("Étendre", mode: "extend", icon: "rectangle.split.3x1")
                displayButton("Cloner", mode: "clone", icon: "rectangle.on.rectangle")
                displayButton("Interne", mode: "internal", icon: "laptopcomputer")
                displayButton("Externe", mode: "external", icon: "display")
            }

            if api.monitors.isEmpty {
                EmptyStateRow(text: "Aucun moniteur détecté.")
            } else {
                VStack(spacing: 4) {
                    ForEach(api.monitors.indices, id: \.self) { index in
                        MetricRow(label: index == 0 ? "Tous les écrans" : "Moniteur \(index)",
                                  value: api.monitors[index].label,
                                  tone: .neutral, monospaced: true)
                    }
                }
            }
        }
    }

    private func displayButton(_ title: String, mode: String, icon: String) -> some View {
        Button {
            Task { await api.setDisplayMode(mode) }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.kixou(size: 13, weight: .semibold))
                Text(title)
                    .font(.kixou(size: 8.5, weight: .medium, design: .rounded))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 9).fill(KixouTheme.cardRaised))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(KixouTheme.stroke, lineWidth: 1))
            .foregroundStyle(KixouTheme.text)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Apps

    private var appsCard: some View {
        KixouCard(title: "Lanceur d'applications", icon: "square.grid.2x2.fill",
                  badge: "\(api.apps.filter { $0.isRunning == true }.count) RUN",
                  badgeTone: .green) {
            HStack(spacing: 8) {
                ActionButton(title: "Actualiser", icon: "arrow.clockwise", tone: .cyan, filled: false, compact: true) {
                    Task { await api.fetchApps() }
                }
                ActionButton(title: "Ajouter une app", icon: "plus", tone: .purple, compact: true) {
                    showAddApp = true
                }
            }

            if api.apps.isEmpty {
                EmptyStateRow(text: "Aucune application détectée.")
            } else {
                VStack(spacing: 7) {
                    ForEach(api.apps) { app in
                        appRow(app)
                    }
                }
            }
        }
    }

    private func appRow(_ app: RemoteAppItem) -> some View {
        let running = app.isRunning ?? false
        return HStack(spacing: 8) {
            Image(systemName: appSymbol(app.icon))
                .font(.kixou(size: 13, weight: .semibold))
                .foregroundStyle(running ? KixouTheme.green : KixouTheme.muted)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name)
                    .font(.kixou(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(KixouTheme.text)
                    .lineLimit(1)
                Text(running ? "RAM \(Fmt.number(app.ramMb, digits: 0)) Mo · PID \(app.pids.first ?? 0)" : "Arrêtée")
                    .font(.kixou(size: 8.5, weight: .medium, design: .rounded))
                    .foregroundStyle(KixouTheme.muted)
            }
            Spacer(minLength: 4)
            if app.isCustom == true {
                Button {
                    Task { await api.deleteCustomApp(app.id) }
                } label: {
                    Image(systemName: "trash")
                        .font(.kixou(size: 9, weight: .medium))
                        .foregroundStyle(KixouTheme.red)
                }
                .buttonStyle(.plain)
            }
            if running {
                MiniButton(title: "Fermer", icon: "xmark", tone: .red) {
                    Task { await api.killApp(app.id) }
                }
            } else {
                MiniButton(title: "Lancer", icon: "play.fill", tone: .green) {
                    Task { await api.launchApp(app.id) }
                }
            }
        }
    }

    private func appSymbol(_ icon: String?) -> String {
        switch (icon ?? "").lowercased() {
        case "chrome", "browser", "globe": return "globe"
        case "steam", "gamepad": return "gamecontroller.fill"
        case "discord", "chat": return "bubble.left.and.bubble.right.fill"
        case "spotify", "music": return "music.note"
        case "code", "vscode": return "chevron.left.forwardslash.chevron.right"
        case "terminal": return "terminal.fill"
        default: return "app.fill"
        }
    }

    private var addAppSheet: some View {
        NavigationStack {
            Form {
                Section("Nouvelle application") {
                    TextField("Nom", text: $newAppName)
                    TextField("Chemin ou commande", text: $newAppPath)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section {
                    Text("Exemple : C:\\Program Files\\MonApp\\app.exe ou une commande shell.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Ajouter une app")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { showAddApp = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Ajouter") {
                        let name = newAppName.trimmingCharacters(in: .whitespacesAndNewlines)
                        let path = newAppPath.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !name.isEmpty, !path.isEmpty else { return }
                        showAddApp = false
                        newAppName = ""
                        newAppPath = ""
                        Task { await api.addCustomApp(name: name, path: path) }
                    }
                }
            }
        }
    }

    // MARK: - Terminal

    private var terminalCard: some View {
        KixouCard(title: "Terminal PowerShell", icon: "terminal.fill",
                  badge: "PC", badgeTone: .purple) {
            ScrollView {
                Text(api.terminalOutput)
                    .font(.kixou(size: 9.5, weight: .regular, design: .monospaced))
                    .foregroundStyle(KixouTheme.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 170)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.45)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(KixouTheme.stroke, lineWidth: 1))

            HStack(spacing: 8) {
                TextField(api.terminalCwd, text: $command)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.kixou(size: 10.5, weight: .medium, design: .monospaced))
                    .padding(9)
                    .background(RoundedRectangle(cornerRadius: 9).fill(KixouTheme.cardRaised))
                    .onSubmit { runCommand() }
                Button {
                    runCommand()
                } label: {
                    Image(systemName: "return")
                        .font(.kixou(size: 12, weight: .medium))
                        .foregroundStyle(.black.opacity(0.8))
                        .frame(width: 36, height: 36)
                        .background(RoundedRectangle(cornerRadius: 9).fill(KixouTheme.purple))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                MiniButton(title: "Interrompre", icon: "stop.fill", tone: .red) {
                    Task { await api.killTerminal() }
                }
                MiniButton(title: "Effacer", icon: "trash", tone: .neutral) {
                    api.clearTerminal()
                }
            }
        }
    }

    private func runCommand() {
        let cmd = command
        guard !cmd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        command = ""
        Task { await api.runTerminal(cmd) }
    }
}

/// Immersive remote screen: the live frame fills the device, taps are sent as
/// absolute clicks and the exit control floats above the picture.
struct ScreenFullscreenView: View {
    @ObservedObject var api: KixouAPI
    @Environment(\.dismiss) private var dismiss

    let monitor: Int

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let image = api.screenImage {
                GeometryReader { geo in
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .contentShape(Rectangle())
                        .gesture(
                            SpatialTapGesture()
                                .onEnded { value in
                                    let imageSize = image.size
                                    guard imageSize.width > 0, imageSize.height > 0 else { return }
                                    let scale = min(geo.size.width / imageSize.width,
                                                    geo.size.height / imageSize.height)
                                    let shownWidth = imageSize.width * scale
                                    let shownHeight = imageSize.height * scale
                                    let originX = (geo.size.width - shownWidth) / 2
                                    let originY = (geo.size.height - shownHeight) / 2
                                    let x = (value.location.x - originX) / max(1, shownWidth)
                                    let y = (value.location.y - originY) / max(1, shownHeight)
                                    guard (0...1).contains(x), (0...1).contains(y) else { return }
                                    Task {
                                        await api.clickScreen(xPct: x * 100, yPct: y * 100,
                                                              monitor: monitor)
                                    }
                                }
                        )
                }
                .ignoresSafeArea()
            } else {
                ProgressView()
                    .tint(KixouTheme.cyan)
                    .scaleEffect(1.3)
            }

            VStack {
                HStack {
                    Spacer()
                    Button {
                        KixouHaptics.tap()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.kixou(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(Circle().fill(Color.black.opacity(0.55)))
                            .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Quitter le plein écran")
                    .padding(16)
                }
                Spacer()
            }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
    }
}
