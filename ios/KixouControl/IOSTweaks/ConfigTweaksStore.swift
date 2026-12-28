// SPDX-License-Identifier: GPL-3.0-only
// Lock Screen footnote + supervision from Erosion ConfigView.swift
// (lunginspector, GNU GPL v3), adapted to the Aurora UI.
import Foundation
import SwiftUI
import Combine

@MainActor
final class ConfigTweaksStore: ObservableObject {
    static let profilesPath = "/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.configurationprofiles/Library/ConfigurationProfiles"
    static let sharedConfigPath = profilesPath + "/SharedDeviceConfiguration.plist"
    static let cloudConfigPath = profilesPath + "/CloudConfigurationDetails.plist"

    @Published var footnote = ""
    @Published var supervised = false
    @Published var organizationName = ""
    @Published var loaded = false
    @Published var isBusy = false
    @Published var message: String?
    @Published var shouldRespring = false

    var accessDenied = false

    /// Requests worse_query access to the configuration profiles folder and reads both plists.
    func load() async {
        guard !isBusy else { return }
        isBusy = true
        message = nil
        defer { isBusy = false }
        let profiles = Self.profilesPath
        let shared = Self.sharedConfigPath
        let cloud = Self.cloudConfigPath
        let result: Result<(String, Bool, String), Error> = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            _ = KITAccess.shared.grant(profiles)
            guard KITAccess.shared.grant(profiles) || fm.isReadableFile(atPath: profiles) else {
                return .failure(KITFailure(T("Accès refusé au dossier ConfigurationProfiles. Vérifiez la version d'iOS et la signature de l'App Group.")))
            }
            var footnote = ""
            var supervised = false
            var organization = ""
            if let data = fm.contents(atPath: shared) {
                guard let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
                    return .failure(KITFailure(T("Le fichier SharedDeviceConfiguration.plist est illisible.")))
                }
                footnote = dict["LockScreenFootnote"] as? String ?? ""
            }
            if let data = fm.contents(atPath: cloud) {
                guard let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
                    return .failure(KITFailure(T("Le fichier CloudConfigurationDetails.plist est illisible.")))
                }
                supervised = dict["IsSupervised"] as? Bool ?? false
                organization = dict["OrganizationName"] as? String ?? ""
            }
            return .success((footnote, supervised, organization))
        }.value
        switch result {
        case .success(let values):
            footnote = values.0
            supervised = values.1
            organizationName = values.2
            accessDenied = false
            loaded = true
            TweakLogStore.shared.log(T("[config] configuration lue (footnote=%@, supervision=%@)", String(describing: values.0.isEmpty ? T("vide") : T("définie")), String(describing: values.1)))
        case .failure(let error):
            accessDenied = true
            loaded = false
            message = error.localizedDescription
            TweakLogStore.shared.log(T("[config] lecture échouée : %@", String(describing: error.localizedDescription)))
        }
    }

    /// Writes the Lock Screen footnote and the supervision settings.
    func apply() async {
        guard !isBusy else { return }
        guard footnote.count <= 256, !footnote.contains(where: { $0.isNewline }) else {
            message = T("Utilisez une seule ligne de 256 caractères maximum pour la note d'écran verrouillé.")
            return
        }
        isBusy = true
        message = nil
        defer { isBusy = false }
        let text = footnote
        let isSupervised = supervised
        let org = organizationName
        let profiles = Self.profilesPath
        let shared = Self.sharedConfigPath
        let cloud = Self.cloudConfigPath
        let result: Result<Bool, Error> = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            guard KITAccess.shared.grant(profiles) || fm.isWritableFile(atPath: profiles) else {
                return .failure(KITFailure(T("Accès refusé au dossier ConfigurationProfiles.")))
            }
            do {
                // Footnote file (only created when a footnote is set or the file already exists).
                // Keep every existing key: only LockScreenFootnote is ours.
                if !text.isEmpty || fm.fileExists(atPath: shared) {
                    var footnoteDict: [String: Any] = [:]
                    if let data = fm.contents(atPath: shared) {
                        guard let existing = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
                            throw KITFailure(T("Le fichier SharedDeviceConfiguration.plist est illisible."))
                        }
                        footnoteDict = existing
                    }
                    footnoteDict["LockScreenFootnote"] = text
                    let footnoteData = try PropertyListSerialization.data(fromPropertyList: footnoteDict, format: .binary, options: 0)
                    try footnoteData.write(to: URL(fileURLWithPath: shared), options: .atomic)
                }
                // Cloud configuration: keep every existing key, update supervision.
                var cloudDict: [String: Any] = [:]
                if let data = fm.contents(atPath: cloud) {
                    guard let existing = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
                        throw KITFailure(T("Le fichier CloudConfigurationDetails.plist est illisible."))
                    }
                    cloudDict = existing
                }
                cloudDict["IsSupervised"] = isSupervised
                if isSupervised {
                    cloudDict["OrganizationName"] = org
                } else {
                    cloudDict.removeValue(forKey: "OrganizationName")
                }
                let cloudData = try PropertyListSerialization.data(fromPropertyList: cloudDict, format: .binary, options: 0)
                try cloudData.write(to: URL(fileURLWithPath: cloud), options: .atomic)
                // Readback verification.
                if let check = fm.contents(atPath: cloud),
                   let dict = try PropertyListSerialization.propertyList(from: check, options: [], format: nil) as? [String: Any],
                   (dict["IsSupervised"] as? Bool ?? false) == isSupervised {
                    return .success(true)
                }
                return .failure(KITFailure(T("La vérification après écriture a échoué.")))
            } catch { return .failure(error) }
        }.value
        switch result {
        case .success:
            KixouHaptics.success()
            shouldRespring = true
            message = T("Réglages de configuration appliqués. Si rien ne change, faites un respring ou redémarrez.")
            TweakLogStore.shared.log(T("[config] réglages appliqués (footnote=%@, supervision=%@)", String(describing: text.isEmpty ? T("vide") : T("définie")), String(describing: isSupervised)))
        case .failure(let error):
            message = T("Échec de l'application : %@", String(describing: error.localizedDescription))
            TweakLogStore.shared.log(T("[config] échec : %@", String(describing: error.localizedDescription)))
        }
    }

    /// Removes the footnote and clears supervision (Erosion reset).
    func reset() async {
        guard !isBusy else { return }
        isBusy = true
        message = nil
        defer { isBusy = false }
        let profiles = Self.profilesPath
        let shared = Self.sharedConfigPath
        let cloud = Self.cloudConfigPath
        let result: Result<Bool, Error> = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            guard KITAccess.shared.grant(profiles) || fm.isWritableFile(atPath: profiles) else {
                return .failure(KITFailure(T("Accès refusé au dossier ConfigurationProfiles.")))
            }
            do {
                if fm.fileExists(atPath: shared) {
                    try fm.removeItem(atPath: shared)
                }
                var cloudDict: [String: Any] = [:]
                if let data = fm.contents(atPath: cloud) {
                    guard let existing = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
                        throw KITFailure(T("Le fichier CloudConfigurationDetails.plist est illisible."))
                    }
                    cloudDict = existing
                }
                cloudDict["IsSupervised"] = false
                cloudDict.removeValue(forKey: "OrganizationName")
                let cloudData = try PropertyListSerialization.data(fromPropertyList: cloudDict, format: .binary, options: 0)
                try cloudData.write(to: URL(fileURLWithPath: cloud), options: .atomic)
                return .success(true)
            } catch { return .failure(error) }
        }.value
        switch result {
        case .success:
            footnote = ""
            supervised = false
            organizationName = ""
            shouldRespring = true
            message = T("Footnote supprimée et supervision désactivée. Un respring est recommandé.")
            TweakLogStore.shared.log(T("[config] réinitialisation effectuée"))
        case .failure(let error):
            message = T("Échec de la réinitialisation : %@", String(describing: error.localizedDescription))
        }
    }
}
