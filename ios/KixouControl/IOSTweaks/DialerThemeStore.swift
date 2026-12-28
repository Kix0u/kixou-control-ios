// SPDX-License-Identifier: GPL-3.0-only
// Dialer keypad theming adapted from Erosion KeypadManager.swift
// (lunginspector, GNU GPL v3) with in-memory staging and previews.
import Foundation
import SwiftUI
import Combine
import UIKit

enum KeypadID: String, CaseIterable, Identifiable {
    case one, two, three, four, five, six, seven, eight, nine, star, zero, pound

    var id: String { rawValue }

    var label: String {
        switch self {
        case .one: return "1"
        case .two: return "2"
        case .three: return "3"
        case .four: return "4"
        case .five: return "5"
        case .six: return "6"
        case .seven: return "7"
        case .eight: return "8"
        case .nine: return "9"
        case .star: return "*"
        case .zero: return "0"
        case .pound: return "#"
        }
    }

    var keyFragment: String {
        switch self {
        case .one: return "-1-"
        case .two: return "-2-A B C"
        case .three: return "-3-D E F"
        case .four: return "-4-G H I"
        case .five: return "-5-J K L"
        case .six: return "-6-M N O"
        case .seven: return "-7-P Q R S"
        case .eight: return "-8-T U V"
        case .nine: return T("-9-W X Y Z")
        case .star: return "-*-"
        case .zero: return "-0-+"
        case .pound: return "-#-"
        }
    }

    static let suffixes = ["--mask.png", "--white.png", "-hi-mask.png", "-hi-white.png", "--white-bold.png", "--mask-bold.png"]

    func fileNames(regCode: String) -> [String] {
        Self.suffixes.map { regCode + keyFragment + $0 }
    }

    /// Mask = light appearance, white = dark appearance (Erosion convention).
    func preferredFileName(regCode: String) -> String {
        let style = UIScreen.main.traitCollection.userInterfaceStyle
        return regCode + keyFragment + (style == .dark ? "--white.png" : "--mask.png")
    }
}

enum KPSize: Int, CaseIterable, Identifiable {
    case defSize, small, medium, large, custom
    var id: Int { rawValue }

    var float: CGFloat {
        switch self {
        case .small: return 150
        case .medium: return 205
        case .large: return 225
        default: return 0
        }
    }

    var label: String {
        switch self {
        case .defSize: return T("Taille d'origine")
        case .small: return T("Petit (150)")
        case .medium: return T("Moyen (205)")
        case .large: return T("Grand (225)")
        case .custom: return T("Personnalisé")
        }
    }
}

struct KeypadItem: Identifiable, Equatable {
    let id = UUID()
    let kpID: KeypadID
    var imgData = Data()
    var ogImgData = Data()
    var hasThemeImage: Bool { !imgData.isEmpty }
}

enum KPTweaks {
    static let minSize: CGFloat = 50
    static let maxSize: CGFloat = 2500
    static var resetWarning: String { T("Vous perdrez ce que vous êtes en train de modifier ainsi que les touches déjà définies dans l'app Téléphone.") }
    static var applyHint: String { T("Pour voir les changements, ouvrez l'app Téléphone et changez l'apparence jusqu'à ce que vos touches apparaissent. Vous pouvez aussi redémarrer l'appareil. Ne forcez pas la fermeture de l'app Téléphone !") }
}

extension UIImage {
    func kitResized(to size: CGSize, scale: CGFloat = 1.0, circle: Bool = false) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let ctx = context.cgContext
            if circle {
                ctx.addEllipse(in: CGRect(origin: .zero, size: size))
                ctx.clip()
                let fillScale = max(size.width / max(self.size.width, 1), size.height / max(self.size.height, 1))
                let drawSize = CGSize(width: self.size.width * fillScale, height: self.size.height * fillScale)
                let origin = CGPoint(x: (size.width - drawSize.width) / 2, y: (size.height - drawSize.height) / 2)
                draw(in: CGRect(origin: origin, size: drawSize))
            } else {
                draw(in: CGRect(origin: .zero, size: size))
            }
        }
    }
}

@MainActor
final class DialerThemeStore: ObservableObject {
    @Published var items: [KeypadItem] = KeypadID.allCases.map { KeypadItem(kpID: $0) }
    @Published var isBusy = false
    @Published var message: String?
    @Published var regCode = ""
    @Published var chosenSize: KPSize = .defSize
    @Published var customWidth: Int = 205
    @Published var customHeight: Int = 205
    @Published var containerReady = false

    var hasTheme: Bool { items.contains(where: \.hasThemeImage) }
    var themedCount: Int { items.filter(\.hasThemeImage).count }

    private func directory(_ phoneContainerPath: String) -> URL {
        URL(fileURLWithPath: phoneContainerPath).appendingPathComponent("Library/Caches/TelephonyUI-10", isDirectory: true)
    }

    /// Reads the regcode prefix from the first file of TelephonyUI-10.
    func prepare(phoneContainerPath: String) async {
        guard !phoneContainerPath.isEmpty else {
            containerReady = false
            regCode = ""
            return
        }
        isBusy = true
        defer { isBusy = false }
        let path = phoneContainerPath
        let result: (Bool, String) = await Task.detached(priority: .userInitiated) {
            let url = URL(fileURLWithPath: path).appendingPathComponent("Library/Caches/TelephonyUI-10", isDirectory: true)
            _ = KITAccess.shared.grant(URL(fileURLWithPath: path).appendingPathComponent("Library/Caches", isDirectory: true).path)
            if !KITAccess.shared.grant(url.path) {
                _ = KITAccess.shared.grantChain(url.path)
            }
            guard let files = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles),
                  let first = files.first(where: { !$0.hasDirectoryPath }) else {
                return (FileManager.default.fileExists(atPath: url.path), "")
            }
            let code = first.lastPathComponent.split(separator: "-").first.map(String.init) ?? ""
            return (true, code)
        }.value
        containerReady = result.0
        regCode = result.1.isEmpty ? "other" : result.1
        if containerReady {
            TweakLogStore.shared.log(T("[dialer] TelephonyUI-10 prêt, regcode %@", String(describing: regCode)))
            loadCurrentKeypads(phoneContainerPath: phoneContainerPath)
        } else {
            message = T("Dossier TelephonyUI-10 introuvable dans le conteneur du Téléphone.")
        }
    }

    /// Loads current keypad images from the device (also keeps originals for resize).
    func loadCurrentKeypads(phoneContainerPath: String) {
        let dir = directory(phoneContainerPath)
        let code = regCode.isEmpty ? "other" : regCode
        for kpID in KeypadID.allCases {
            let url = dir.appendingPathComponent(kpID.preferredFileName(regCode: code))
            if let data = try? Data(contentsOf: url), !data.isEmpty {
                update(kpID, data: data, original: data)
            }
        }
    }

    private func update(_ id: KeypadID, data: Data, original: Data? = nil) {
        guard let index = items.firstIndex(where: { $0.kpID == id }) else { return }
        items[index].imgData = data
        if let original { items[index].ogImgData = original }
    }

    /// Imports a ZIP theme like Erosion: extracts, finds the TelephonyUI folder,
    /// then matches files by key fragment and appearance (mask/white).
    func importTheme(from url: URL) async {
        guard !isBusy else { return }
        isBusy = true
        message = nil
        defer { isBusy = false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dark = UIScreen.main.traitCollection.userInterfaceStyle == .dark
        let outcome: Result<[KeypadID: Data], Error> = await Task.detached(priority: .userInitiated) {
            do {
                let found = try Self.readTheme(from: url, dark: dark)
                return .success(found)
            } catch { return .failure(error) }
        }.value
        switch outcome {
        case .success(let images):
            for (id, data) in images { update(id, data: data, original: data) }
            message = T("Thème importé : %@ touche%@ prête%@. Appliquez pour écrire les images.", String(describing: images.count), String(describing: images.count > 1 ? "s" : ""), String(describing: images.count > 1 ? "s" : ""))
            TweakLogStore.shared.log(T("[dialer] thème importé (%@ touches, %@)", String(describing: images.count), String(describing: dark ? "sombre" : "clair")))
        case .failure(let error):
            message = T("Import du thème impossible : %@", String(describing: error.localizedDescription))
        }
    }

    private nonisolated static func readTheme(from url: URL, dark: Bool) throws -> [KeypadID: Data] {
        let fm = FileManager.default
        let extracted = fm.temporaryDirectory.appendingPathComponent("DialerTheme_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: extracted) }
        try KITZip.extract(url, to: extracted)
        let topLevel = try fm.contentsOfDirectory(at: extracted, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        guard !topLevel.isEmpty else { throw KITFailure(T("archive vide")) }
        var folder = extracted
        if topLevel.count == 1 {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: topLevel[0].path, isDirectory: &isDir), isDir.boolValue {
                folder = topLevel[0]
            }
        } else if let match = topLevel.first(where: {
            ["TelephonyUI-8", "TelephonyUI-9", "TelephonyUI-10"].contains($0.lastPathComponent)
        }) {
            folder = match
        }
        // Look one level deeper if a single nested folder holds the files.
        var files = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        if files.allSatisfy({ $0.hasDirectoryPath }), files.count == 1 {
            folder = files[0]
            files = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        }
        let wantedAppearance = dark ? "white" : "mask"
        // Erosion nomme chaque fichier `<regcode><fragment>-<variante>.png` :
        // le fragment d'une touche est `-2-A B C` (ou `-2-` selon les thèmes),
        // et la variante porte `mask`/`white`, avec `hi` ou `bold` en option.
        // On compare donc le nom complet au fragment de la touche, au lieu de
        // découper sur les tirets : `-2-A B C` contient un espace et des
        // tirets, et l'ancien découpage ne reconnaissait que 1, * et #.
        var found: [KeypadID: (data: Data, rank: Int)] = [:]
        for file in files where !file.hasDirectoryPath {
            let name = file.lastPathComponent.lowercased()
            guard name.hasSuffix(".png"), name.contains(wantedAppearance) else { continue }
            // L'image normale d'abord, puis « hi », puis « bold » : un fichier
            // *-bold.png ne doit pas écraser l'image normale de la même touche.
            let rank = name.contains("bold") ? 2 : (name.contains("-hi-") ? 1 : 0)
            guard let id = KeypadID.allCases.first(where: { key in
                name.contains(key.keyFragment.lowercased()) || name.contains("-\(key.label)-")
            }) else { continue }
            guard let data = try? Data(contentsOf: file), !data.isEmpty else { continue }
            if let existing = found[id], existing.rank <= rank { continue }
            found[id] = (data: data, rank: rank)
        }
        guard !found.isEmpty else {
            throw KITFailure(T("aucune touche %@ trouvée dans l'archive", String(describing: dark ? T("sombre (white)") : T("claire (mask)"))))
        }
        return found.mapValues { $0.data }
    }

    /// Resizes every theme image from its original data (never re-resizes twice).
    func updateSize() {
        for index in items.indices {
            let original = items[index].ogImgData
            guard !original.isEmpty, let image = UIImage(data: original) else { continue }
            let size: CGSize
            switch chosenSize {
            case .defSize:
                items[index].imgData = original
                continue
            case .custom:
                size = CGSize(width: CGFloat(min(max(customWidth, Int(KPTweaks.minSize)), Int(KPTweaks.maxSize))),
                              height: CGFloat(min(max(customHeight, Int(KPTweaks.minSize)), Int(KPTweaks.maxSize))))
            default:
                let side = chosenSize.float
                let ratio = image.size.height > 0 ? image.size.width / image.size.height : 1
                size = CGSize(width: side * ratio, height: side)
            }
            if let data = image.kitResized(to: size).pngData() { items[index].imgData = data }
        }
    }

    func apply(phoneContainerPath: String) async -> Bool {
        guard !isBusy else { return false }
        guard hasTheme else {
            message = T("Importez d'abord un thème ZIP.")
            return false
        }
        guard containerReady, !phoneContainerPath.isEmpty else {
            message = T("Conteneur du Téléphone introuvable. Lancez la recherche du conteneur puis réessayez.")
            return false
        }
        isBusy = true
        message = nil
        defer { isBusy = false }
        let dir = directory(phoneContainerPath)
        let code = regCode.isEmpty ? "other" : regCode
        var payload: [(String, Data)] = []
        for item in items where item.hasThemeImage {
            for fileName in item.kpID.fileNames(regCode: code) {
                payload.append((fileName, item.imgData))
            }
        }
        let outcome: Result<Int, Error> = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            guard KITAccess.shared.grant(dir.path) else { return .failure(KITFailure(T("accès refusé à TelephonyUI-10"))) }
            var failed = 0
            for (fileName, data) in payload {
                do { try data.write(to: dir.appendingPathComponent(fileName)) }
                catch { failed += 1 }
            }
            if failed > 0 { return .failure(KITFailure(T("%@ fichier(s) non écrit(s)", String(describing: failed)))) }
            return .success(payload.count)
        }.value
        switch outcome {
        case .success(let count):
            message = T("%@ fichiers écrits. %@", String(describing: count), String(describing: KPTweaks.applyHint))
            KixouHaptics.success()
            TweakLogStore.shared.log(T("[dialer] %@ fichiers clavier écrits", String(describing: count)))
            return true
        case .failure(let error):
            message = T("Application impossible : %@", String(describing: error.localizedDescription))
            return false
        }
    }

    func clearStaged() {
        items = KeypadID.allCases.map { KeypadItem(kpID: $0) }
        chosenSize = .defSize
        message = nil
    }

    /// Deletes all files in TelephonyUI-10 so iOS regenerates the stock keypad.
    func resetKeypad(phoneContainerPath: String) async -> Bool {
        guard !isBusy, !phoneContainerPath.isEmpty else { return false }
        isBusy = true
        message = nil
        defer { isBusy = false }
        let dir = directory(phoneContainerPath)
        let ok: Bool = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            _ = KITAccess.shared.grant(dir.deletingLastPathComponent().path)
            guard KITAccess.shared.grant(dir.path) else { return false }
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return false }
            var failed = false
            for file in files { do { try fm.removeItem(at: file) } catch { failed = true } }
            return !failed
        }.value
        if ok {
            regCode = ""
            await prepare(phoneContainerPath: phoneContainerPath)
            message = T("Clavier réinitialisé. Ouvrez l'app Téléphone pour régénérer les touches d'origine.")
            return true
        } else {
            message = T("Réinitialisation impossible (accès refusé ou fichiers protégés).")
            return false
        }
    }
}
