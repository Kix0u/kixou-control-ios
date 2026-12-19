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
    @State private var showAddApp = false
    @State private var newAppName = ""
    @State private var newAppPath = ""
    @State private var didLoad = false
    @State private var showFullscreen = false
    @State private var hardwareKeyboard = false

    private let keyChips: [(String, String)] = [
        ("Entrée", "enter"), ("Échap", "esc"), ("Tab", "tab"),
        ("Espace", "space"), ("Retour", "backspace"),
        ("Alt+F4", "alt_f4"), ("Win+D", "win_d")
    ]

    var body: some View {
        List {
            screenSection
            actionsSection
            trackpadSection
            keyboardSection
            displaySection
            appsSection
            terminalSection
        }
        .navigationTitle("Écran & Apps")
        .navigationBarTitleDisplayMode(.inline)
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

    private var screenSection: some View {
        Section {
            videoSurface
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)

            Picker("Moniteur", selection: $monitorIndex) {
                ForEach(monitorChoices, id: \.self) { index in
                    Text(index == 0 ? "Tous" : "Écran \(index)").tag(index)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Qualité")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Qualité", selection: $quality) {
                    Text("Basse").tag("low")
                    Text("Moyenne").tag("medium")
                    Text("Haute").tag("high")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            Toggle("Qualité adaptative selon le débit", isOn: $api.adaptiveQuality)

            if api.screenFallbackActive {
                Label("Repli capture HTTP : le WebSocket est bloqué sur ce réseau.",
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.orange)
            }
        } header: {
            HStack {
                Text("Écran distant")
                Spacer()
                TechBadge(text: screenBadge,
                          tone: api.isStreamingScreen ? .green : (api.screenImage == nil ? .orange : .neutral))
            }
        } footer: {
            Text("Touchez l'image pour cliquer à cet endroit sur le PC. Appui long : clic droit.")
        }
    }

    private var videoSurface: some View {
        ZStack {
            Color(.secondarySystemGroupedBackground)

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
                                    // instead of the whole area, otherwise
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
                        .simultaneousGesture(
                            LongPressGesture(minimumDuration: 0.5)
                                .onEnded { _ in
                                    KixouHaptics.tap()
                                    Task { await api.mouseButton("right", action: "click") }
                                }
                        )
                }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "display.trianglebadge.exclamationmark")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text(api.isStreamingScreen ? "Connexion au flux…"
                         : (api.screenStreamError == nil ? "Flux en pause." : "Flux indisponible."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let error = api.screenStreamError {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(KixouTheme.orange)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 18)
                    }
                }
            }
        }
        .frame(height: 220)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if api.screenImage != nil {
                Button {
                    KixouHaptics.tap()
                    showFullscreen = true
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.black.opacity(0.55), in: Circle())
                }
                .buttonStyle(.plain)
                .padding(8)
                .accessibilityLabel("Plein écran")
            }
        }
        .padding(.horizontal, 0)
    }

    // MARK: - Actions

    private var actionsSection: some View {
        Section("Actions") {
            Button {
                if api.isStreamingScreen {
                    api.stopScreenStream()
                } else {
                    startStream()
                }
            } label: {
                Label(api.isStreamingScreen ? "Mettre le flux en pause" : "Reprendre le flux",
                      systemImage: api.isStreamingScreen ? "pause.fill" : "play.fill")
            }
            Button {
                Task { await api.peekScreen() }
            } label: {
                Label("Aperçu de 3 secondes", systemImage: "eye")
            }
            Button {
                Task { await api.setScreen(on: false) }
            } label: {
                Label("Éteindre l'écran du PC", systemImage: "moon.fill")
            }
            Button {
                Task { await api.setScreen(on: true) }
            } label: {
                Label("Allumer l'écran du PC", systemImage: "sun.max.fill")
            }
            Button {
                if let text = UIPasteboard.general.string, !text.isEmpty {
                    Task { await api.sendScreenText(text) }
                } else {
                    api.showToast("Presse-papiers vide", tone: .warning)
                }
            } label: {
                Label("Coller le texte du presse-papiers", systemImage: "doc.on.clipboard")
            }
            Button {
                Task { await api.mouseButton("right", action: "click") }
            } label: {
                Label("Clic droit", systemImage: "cursorarrow.rays")
            }
            Button {
                showFullscreen = true
            } label: {
                Label("Plein écran", systemImage: "arrow.up.left.and.arrow.down.right")
            }
        }
    }

    // MARK: - Trackpad

    private var trackpadSection: some View {
        Section {
            ZStack {
                Color(.tertiarySystemFill)
                VStack(spacing: 5) {
                    Image(systemName: "hand.draw")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("1 doigt : curseur · 2 doigts : défilement · appui long : clic droit")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                }
                .allowsHitTesting(false)
                TrackpadSurface(
                    onMove: { dx, dy in
                        Task { await api.moveMouse(dx: dx, dy: dy) }
                    },
                    onClick: { Task { await api.mouseButton("left", action: "click") } },
                    onRightClick: { Task { await api.mouseButton("right", action: "click") } },
                    onScroll: { amount in
                        Task { await api.scrollMouse(amount: amount) }
                    }
                )
            }
            .frame(height: 150)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            .listRowBackground(Color.clear)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8),
                                GridItem(.flexible(), spacing: 8),
                                GridItem(.flexible(), spacing: 8)], spacing: 8) {
                Button {
                    Task { await api.mouseButton("left", action: "click") }
                } label: {
                    Label("Clic G", systemImage: "cursorarrow.click")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button {
                    Task {
                        await api.mouseButton("left", action: "click")
                        await api.mouseButton("left", action: "click")
                    }
                } label: {
                    Label("Double", systemImage: "cursorarrow.click.2")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button {
                    Task { await api.mouseButton("right", action: "click") }
                } label: {
                    Label("Clic D", systemImage: "cursorarrow.rays")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button {
                    Task { await api.scrollMouse(amount: 3) }
                } label: {
                    Label("Molette ↑", systemImage: "chevron.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button {
                    Task { await api.scrollMouse(amount: -3) }
                } label: {
                    Label("Molette ↓", systemImage: "chevron.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.small)
        } header: {
            HStack {
                Text("Trackpad")
                Spacer()
                TechBadge(text: "RELATIF", tone: .purple)
            }
        }
    }

    // MARK: - Keyboard

    private var keyboardSection: some View {
        Section {
            Toggle("Utiliser un clavier Bluetooth ou physique", isOn: $hardwareKeyboard)
                .background(
                    HardwareKeyboardCatcher(
                        isActive: hardwareKeyboard,
                        onKey: { key in Task { await api.sendScreenKey(key) } },
                        onText: { text in Task { await api.sendScreenText(text) } }
                    )
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                )

            if hardwareKeyboard {
                Text("Clavier matériel actif — les touches vont au PC.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(keyChips.indices, id: \.self) { index in
                    Button {
                        Task { await api.sendScreenKey(keyChips[index].1) }
                    } label: {
                        Text(keyChips[index].0)
                            .font(.footnote)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            HStack(spacing: 8) {
                TextField("Texte à taper sur le PC…", text: $textToSend, axis: .vertical)
                    .lineLimit(1...3)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                Button {
                    let text = textToSend
                    guard !text.isEmpty else { return }
                    textToSend = ""
                    Task { await api.sendScreenText(text) }
                } label: {
                    Image(systemName: "paperplane.fill")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel("Envoyer le texte")
            }
        } header: {
            Text("Clavier distant")
        }
    }

    // MARK: - Display

    private var displaySection: some View {
        Section {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8),
                                GridItem(.flexible(), spacing: 8)], spacing: 8) {
                displayButton("Étendre", mode: "extend", icon: "rectangle.split.3x1")
                displayButton("Cloner", mode: "clone", icon: "rectangle.on.rectangle")
                displayButton("Interne", mode: "internal", icon: "laptopcomputer")
                displayButton("Externe", mode: "external", icon: "display")
            }
            .controlSize(.small)

            if api.monitors.isEmpty {
                EmptyStateRow(text: "Aucun moniteur détecté.")
            } else {
                ForEach(api.monitors.indices, id: \.self) { index in
                    MetricRow(label: index == 0 ? "Tous les écrans" : "Moniteur \(index)",
                              value: api.monitors[index].label,
                              tone: .neutral, monospaced: true)
                }
            }
        } header: {
            HStack {
                Text("Topologie d'affichage")
                Spacer()
                Text("\(api.monitors.count) source(s)")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func displayButton(_ title: String, mode: String, icon: String) -> some View {
        Button {
            Task { await api.setDisplayMode(mode) }
        } label: {
            Label(title, systemImage: icon)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
    }

    // MARK: - Apps

    private var appsSection: some View {
        Section {
            Button {
                Task { await api.fetchApps() }
            } label: {
                Label("Actualiser la liste", systemImage: "arrow.clockwise")
            }
            Button {
                showAddApp = true
            } label: {
                Label("Ajouter une application", systemImage: "plus")
            }

            if api.apps.isEmpty {
                EmptyStateRow(text: "Aucune application détectée.")
            } else {
                ForEach(api.apps) { app in
                    appRow(app)
                }
            }
        } header: {
            HStack {
                Text("Lanceur d'applications")
                Spacer()
                TechBadge(text: "\(api.apps.filter { $0.isRunning == true }.count) EN COURS", tone: .green)
            }
        }
    }

    private func appRow(_ app: RemoteAppItem) -> some View {
        let running = app.isRunning ?? false
        return HStack(spacing: 10) {
            Image(systemName: appSymbol(app.icon))
                .font(.body)
                .foregroundStyle(running ? KixouTheme.green : KixouTheme.secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name)
                    .font(.body)
                    .lineLimit(1)
                Text(running ? "RAM \(Fmt.number(app.ramMb, digits: 0)) Mo · PID \(app.pids.first ?? 0)" : "Arrêtée")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if app.isCustom == true {
                Button(role: .destructive) {
                    Task { await api.deleteCustomApp(app.id) }
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Supprimer \(app.name)")
            }
            if running {
                Button("Fermer") {
                    Task { await api.killApp(app.id) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(KixouTheme.red)
            } else {
                Button("Lancer") {
                    Task { await api.launchApp(app.id) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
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

    private var terminalSection: some View {
        Section {
            ScrollView {
                Text(api.terminalOutput)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(KixouTheme.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 170)
            .padding(8)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            HStack(spacing: 8) {
                Menu {
                    if api.terminalHistory.isEmpty {
                        Text("Aucune commande")
                    } else {
                        ForEach(api.terminalHistory.prefix(20), id: \.self) { item in
                            Button(item) { command = item }
                        }
                        Divider()
                        Button("Effacer l'historique", role: .destructive) {
                            api.clearTerminalHistory()
                        }
                    }
                } label: {
                    Label("Historique", systemImage: "clock.arrow.circlepath")
                }

                Menu {
                    if api.terminalFavorites.isEmpty {
                        Text("Aucun favori")
                    } else {
                        ForEach(api.terminalFavorites, id: \.self) { item in
                            Button(item) { command = item }
                        }
                    }
                } label: {
                    Label("Favoris", systemImage: "star")
                }

                Spacer()

                Button {
                    let target = command.trimmingCharacters(in: .whitespacesAndNewlines)
                    api.toggleTerminalFavorite(target.isEmpty ? (api.terminalHistory.first ?? "") : target)
                } label: {
                    Image(systemName: command.isEmpty
                          ? (api.terminalFavorites.contains(api.terminalHistory.first ?? "") ? "star.fill" : "star")
                          : (api.terminalFavorites.contains(command) ? "star.fill" : "star"))
                        .foregroundStyle(KixouTheme.yellow)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Ajouter ou retirer des favoris")
            }

            if !api.terminalFavorites.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(api.terminalFavorites, id: \.self) { item in
                            Button {
                                command = item
                            } label: {
                                Text(item)
                                    .font(.system(.caption, design: .monospaced))
                                    .lineLimit(1)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            HStack(spacing: 8) {
                TextField(api.terminalCwd, text: $command)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.subheadline, design: .monospaced))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { runCommand() }
                Button {
                    runCommand()
                } label: {
                    Image(systemName: "return")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel("Exécuter la commande")
            }

            HStack(spacing: 8) {
                Button {
                    Task { await api.killTerminal() }
                } label: {
                    Label("Interrompre", systemImage: "stop.fill")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(KixouTheme.red)
                Button {
                    api.clearTerminal()
                } label: {
                    Label("Effacer", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Spacer(minLength: 0)
            }
        } header: {
            HStack {
                Text("Terminal PowerShell")
                Spacer()
                TechBadge(text: "PC", tone: .purple)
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
    @State private var zoom: CGFloat = 1
    @State private var lastZoom: CGFloat = 1

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let image = api.screenImage {
                GeometryReader { geo in
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(zoom)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .contentShape(Rectangle())
                        .gesture(
                            SpatialTapGesture()
                                .onEnded { value in
                                    let imageSize = image.size
                                    guard imageSize.width > 0, imageSize.height > 0 else { return }
                                    let scale = min(geo.size.width / imageSize.width,
                                                    geo.size.height / imageSize.height)
                                    let shownWidth = imageSize.width * scale * zoom
                                    let shownHeight = imageSize.height * scale * zoom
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
                        .simultaneousGesture(
                            MagnificationGesture()
                                .onChanged { value in
                                    zoom = min(max(lastZoom * value, 1), 4)
                                }
                                .onEnded { _ in lastZoom = zoom }
                        )
                        .simultaneousGesture(
                            LongPressGesture(minimumDuration: 0.5)
                                .onEnded { _ in
                                    KixouHaptics.tap()
                                    Task { await api.mouseButton("right", action: "click") }
                                }
                        )
                }
                .ignoresSafeArea()
            } else {
                ProgressView()
                    .tint(.white)
                    .scaleEffect(1.3)
            }

            VStack {
                HStack {
                    if zoom > 1.01 {
                        Button {
                            withAnimation(.snappy) {
                                zoom = 1
                                lastZoom = 1
                            }
                        } label: {
                            Text(String(format: "%.1f×", zoom))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .frame(height: 34)
                                .background(Color.black.opacity(0.55), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .padding(16)
                    }
                    Spacer()
                    Button {
                        KixouHaptics.tap()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(Color.black.opacity(0.55), in: Circle())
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

/// Captures a hardware keyboard while the remote-keyboard toggle is on.
/// `UIKey` gives us both printable characters and special key codes.
struct HardwareKeyboardCatcher: UIViewRepresentable {
    var isActive: Bool
    var onKey: (String) -> Void
    var onText: (String) -> Void

    func makeUIView(context: Context) -> KeyCaptureView {
        let view = KeyCaptureView()
        view.onKey = onKey
        view.onText = onText
        return view
    }

    func updateUIView(_ uiView: KeyCaptureView, context: Context) {
        uiView.onKey = onKey
        uiView.onText = onText
        uiView.isActive = isActive
        if isActive {
            DispatchQueue.main.async {
                uiView.becomeFirstResponder()
            }
        } else if uiView.isFirstResponder {
            uiView.resignFirstResponder()
        }
    }
}

final class KeyCaptureView: UIView {
    var isActive = false
    var onKey: ((String) -> Void)?
    var onText: ((String) -> Void)?

    override var canBecomeFirstResponder: Bool { isActive }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard isActive else {
            super.pressesBegan(presses, with: event)
            return
        }
        for press in presses {
            guard let key = press.key else { continue }
            switch key.keyCode {
            case .keyboardReturnOrEnter: onKey?("enter")
            case .keyboardEscape: onKey?("esc")
            case .keyboardTab: onKey?("tab")
            case .keyboardDeleteOrBackspace: onKey?("backspace")
            case .keyboardUpArrow: onKey?("up")
            case .keyboardDownArrow: onKey?("down")
            case .keyboardLeftArrow: onKey?("left")
            case .keyboardRightArrow: onKey?("right")
            case .keyboardDeleteForward: onKey?("delete")
            case .keyboardHome: onKey?("home")
            case .keyboardEnd: onKey?("end")
            default:
                let characters = key.characters
                if !characters.isEmpty {
                    onText?(characters)
                }
            }
        }
    }
}

/// A real trackpad surface: one-finger drag moves the cursor, two-finger drag
/// scrolls, tap clicks and a long press opens the context menu.
struct TrackpadSurface: UIViewRepresentable {
    var onMove: (Double, Double) -> Void
    var onClick: () -> Void
    var onRightClick: () -> Void
    var onScroll: (Double) -> Void

    func makeUIView(context: Context) -> TrackpadUIView {
        let view = TrackpadUIView()
        configure(view)
        return view
    }

    func updateUIView(_ uiView: TrackpadUIView, context: Context) {
        configure(uiView)
    }

    private func configure(_ view: TrackpadUIView) {
        view.onMove = onMove
        view.onClick = onClick
        view.onRightClick = onRightClick
        view.onScroll = onScroll
    }
}

final class TrackpadUIView: UIView {
    var onMove: ((Double, Double) -> Void)?
    var onClick: (() -> Void)?
    var onRightClick: (() -> Void)?
    var onScroll: ((Double) -> Void)?

    private var lastPoint: CGPoint?
    private var lastScrollY: CGFloat = 0
    private var scrollRemainder: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.minimumNumberOfTouches = 1
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)

        let scroll = UIPanGestureRecognizer(target: self, action: #selector(handleScroll(_:)))
        scroll.minimumNumberOfTouches = 2
        scroll.maximumNumberOfTouches = 2
        addGestureRecognizer(scroll)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        tap.require(toFail: scroll)
        addGestureRecognizer(tap)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.55
        longPress.allowableMovement = 10
        addGestureRecognizer(longPress)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            lastPoint = .zero
        case .changed:
            let translation = gesture.translation(in: self)
            let previous = lastPoint ?? .zero
            let dx = translation.x - previous.x
            let dy = translation.y - previous.y
            lastPoint = translation
            if abs(dx) > 0.4 || abs(dy) > 0.4 {
                onMove?(Double(dx) * 1.6, Double(dy) * 1.6)
            }
        default:
            lastPoint = nil
        }
    }

    @objc private func handleScroll(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            lastScrollY = 0
            scrollRemainder = 0
        case .changed:
            let y = gesture.translation(in: self).y
            scrollRemainder += y - lastScrollY
            lastScrollY = y
            while abs(scrollRemainder) >= 8 {
                let step: Double = scrollRemainder > 0 ? 2 : -2
                onScroll?(step)
                scrollRemainder -= scrollRemainder > 0 ? 8 : -8
            }
        default:
            lastScrollY = 0
            scrollRemainder = 0
        }
    }

    @objc private func handleTap() {
        onClick?()
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        onRightClick?()
    }
}
