// SPDX-License-Identifier: GPL-3.0-only
// GestaltMoon — profils de configuration (eliyaabouei-cloud, GNU GPL v3),
// écran natif Kixou Aurora : interrupteurs de restriction « allow* »
// (UserSettings.plist) et drapeaux de supervision (CloudConfigurationDetails.plist).

import SwiftUI

@MainActor
final class GMProfileModel: ObservableObject {
    @Published var userOptions: [ProfileOption] = []
    @Published var cloudOptions: [ProfileOption] = []
    @Published var userError: String?
    @Published var cloudError: String?
    @Published var busy = false
    @Published var message: String?
    @Published var loaded = false
    @Published var userHasBackup = false
    @Published var cloudHasBackup = false

    private var userBaseline: [String: Bool] = [:]
    private var cloudBaseline: [String: Bool] = [:]

    private let log: (String) -> Void = { TweakLogStore.shared.log("[gm-profiles] " + $0) }

    func load(force: Bool = false) async {
        guard force || !loaded else { return }
        guard !busy else { return }
        busy = true
        let result: (user: Result<[ProfileOption], Error>, cloud: Result<[ProfileOption], Error>) = await Task.detached(priority: .userInitiated) {
            (Result { try ProfileStore.options(.userSettings) }, Result { try ProfileStore.options(.cloudConfig) })
        }.value
        busy = false
        switch result.user {
        case .success(let options):
            userOptions = options
            userError = nil
            userBaseline = Dictionary(uniqueKeysWithValues: options.map { ($0.key, $0.value) })
        case .failure(let error):
            userOptions = []
            userError = error.localizedDescription
        }
        switch result.cloud {
        case .success(let options):
            cloudOptions = options
            cloudError = nil
            cloudBaseline = Dictionary(uniqueKeysWithValues: options.map { ($0.key, $0.value) })
        case .failure(let error):
            cloudOptions = []
            cloudError = error.localizedDescription
        }
        userHasBackup = ProfileStore.hasBackup(.userSettings)
        cloudHasBackup = ProfileStore.hasBackup(.cloudConfig)
        loaded = true
    }

    func changedKeys(_ file: ProfileFile) -> [String: Bool] {
        let options = file == .userSettings ? userOptions : cloudOptions
        let baseline = file == .userSettings ? userBaseline : cloudBaseline
        var changes: [String: Bool] = [:]
        for option in options where baseline[option.key] != option.value {
            changes[option.key] = option.value
        }
        return changes
    }

    func isDirty(_ file: ProfileFile) -> Bool {
        !changedKeys(file).isEmpty
    }

    func apply(_ file: ProfileFile) async {
        let changes = changedKeys(file)
        guard !busy, !changes.isEmpty else { return }
        busy = true
        message = nil
        let log = self.log
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do {
                try ProfileStore.apply(file, changes: changes, log: log)
                return .success(())
            } catch {
                return .failure(error)
            }
        }.value
        busy = false
        switch result {
        case .success:
            if file == .userSettings {
                userBaseline = Dictionary(uniqueKeysWithValues: userOptions.map { ($0.key, $0.value) })
            } else {
                cloudBaseline = Dictionary(uniqueKeysWithValues: cloudOptions.map { ($0.key, $0.value) })
            }
            userHasBackup = ProfileStore.hasBackup(.userSettings)
            cloudHasBackup = ProfileStore.hasBackup(.cloudConfig)
            KixouHaptics.success()
            message = file.needsReboot
                ? T("%@ modification(s) écrite(s). UserSettings.plist n'est relu qu'après un redémarrage complet de l'appareil.", String(describing: changes.count))
                : T("%@ modification(s) écrite(s). Un respring peut être nécessaire.", String(describing: changes.count))
        case .failure(let error):
            KixouHaptics.error()
            message = T("Échec : %@", String(describing: error.localizedDescription))
        }
    }

    func restore(_ file: ProfileFile) async {
        guard !busy else { return }
        busy = true
        message = nil
        let log = self.log
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do {
                try ProfileStore.restore(file, log: log)
                return .success(())
            } catch {
                return .failure(error)
            }
        }.value
        busy = false
        switch result {
        case .success:
            KixouHaptics.success()
            message = T("%@ restauré depuis la sauvegarde.", String(describing: file.rawValue))
            await load(force: true)
        case .failure(let error):
            KixouHaptics.error()
            message = T("Échec : %@", String(describing: error.localizedDescription))
        }
    }
}

struct ProfileTweaksView: View {
    @StateObject private var model = GMProfileModel()
    @State private var showRespring = false

    var body: some View {
        List {
            Section {
                Text(T("Modifie les interrupteurs booléens des profils de configuration Apple : restrictions « allow* » dans UserSettings.plist et drapeaux de supervision dans CloudConfigurationDetails.plist. Les originaux sont sauvegardés avant la première écriture."))
                    .font(.footnote)
                    .foregroundStyle(KixouTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if model.busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(T("Traitement…"))
                            .font(.subheadline)
                            .foregroundStyle(KixouTheme.secondary)
                    }
                }
                Button {
                    showRespring = true
                } label: {
                    Label(GMText("Refresh SpringBoard"), systemImage: "arrow.clockwise")
                }
            }

            fileSection(.userSettings)
            fileSection(.cloudConfig)

            if !KITRuntime.isSupported() {
                Section {
                    KITNotice(text: T("worse_query est corrigé sur cette version d'iOS : les écritures système ne fonctionneront pas."), tone: .red)
                }
            }
        }
        .navigationTitle(GMText("Configuration Profiles"))
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showRespring) { NeoSpringView() }
        .kitAlert(GMText("Configuration Profiles"), message: $model.message)
        .task { await model.load() }
        .refreshable { await model.load(force: true) }
    }

    @ViewBuilder
    private func fileSection(_ file: ProfileFile) -> some View {
        let error = file == .userSettings ? model.userError : model.cloudError
        let hasBackup = file == .userSettings ? model.userHasBackup : model.cloudHasBackup
        let options = file == .userSettings ? model.userOptions : model.cloudOptions
        Section {
            if let error {
                KITNotice(text: error, tone: .orange, icon: "info.circle.fill")
                Button {
                    Task { await model.load(force: true) }
                } label: {
                    Label(GMText("Reload"), systemImage: "arrow.clockwise")
                }
            } else if options.isEmpty {
                EmptyStateRow(text: T("Aucun interrupteur booléen dans %@.", String(describing: file.rawValue)))
            } else {
                ForEach(file == .userSettings ? $model.userOptions : $model.cloudOptions) { $option in
                    Toggle(isOn: $option.value) {
                        Text(option.key)
                            .font(.caption.monospaced())
                            .foregroundStyle(KixouTheme.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .tint(KixouTheme.accent)
                }
                Button {
                    KixouHaptics.tap()
                    Task { await model.apply(file) }
                } label: {
                    Label(T("Appliquer"), systemImage: "checkmark.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(KixouTheme.green)
                .disabled(model.busy || !model.isDirty(file))

                Button {
                    Task { await model.restore(file) }
                } label: {
                    Label(T("Restaurer l'original"), systemImage: "arrow.uturn.backward")
                }
                .disabled(model.busy || !hasBackup)
            }
        } header: {
            HStack(spacing: 6) {
                Text(file.title)
                Spacer(minLength: 4)
                if model.isDirty(file) {
                    TechBadge(text: T("MODIFIÉ"), tone: .orange)
                } else {
                    TechBadge(text: file.needsReboot ? T("REDÉMARRAGE") : "RESPRING", tone: .neutral)
                }
            }
        } footer: {
            Text(T("%@ · %@ dans le groupe système configurationprofiles.%@", String(describing: file.subtitle), String(describing: file.rawValue), String(describing: file.needsReboot ? T(" UserSettings est relu après un redémarrage complet.") : T(" CloudConfigurationDetails est relu par les services de configuration."))))
        }
    }
}
