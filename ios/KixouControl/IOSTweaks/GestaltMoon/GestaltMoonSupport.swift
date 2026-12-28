// SPDX-License-Identifier: GPL-3.0-only
// GestaltMoon — Copyright (C) 2026 eliyaabouei-cloud (XS Max Hype), GNU GPL v3.
// Adapté à KixouControl : l'accès passe par KITAccess (worse_query) et les
// sauvegardes par Application Support/KixouTweaks/GestaltMoon.

import Foundation
import Darwin

/// Texte GestaltMoon : la clé est le texte anglais d'origine ; en français on
/// renvoie la traduction de GestaltMoonStrings.fr, en anglais la clé telle quelle.
func GMText(_ key: String) -> String {
    KixouLanguageStore.shared.isEnglish ? key : (GestaltMoonStrings.fr[key] ?? key)
}

/// Applications installées (identifiant + nom) pour les badges et les conteneurs.
enum GMApps {
    static func installed() -> [(id: String, name: String)] {
        let raw = GXCustomizationAccess.launchApplicationInventory(false)
        let items = raw["applications"] as? [[String: Any]] ?? []
        return items.compactMap { item -> (id: String, name: String)? in
            guard let id = item["identifier"] as? String, !id.isEmpty else { return nil }
            if let installed = item["installed"] as? NSNumber, !installed.boolValue { return nil }
            let name = (item["name"] as? String) ?? id
            return (id, name)
        }
    }

    static func name(for id: String) -> String? {
        installed().first(where: { $0.id == id })?.name
    }

    /// Nom affiché par identifiant (identifiant → nom), depuis l'inventaire LaunchServices.
    static func names() -> [String: String] {
        var map: [String: String] = [:]
        for entry in installed() where map[entry.id] == nil { map[entry.id] = entry.name }
        return map
    }

    /// Conteneur de données → identifiant d'app (chemin normalisé), depuis l'inventaire.
    static func containerMap() -> [String: String] {
        let raw = GXCustomizationAccess.launchApplicationInventory(false)
        let items = raw["applications"] as? [[String: Any]] ?? []
        var map: [String: String] = [:]
        for item in items {
            guard let id = item["identifier"] as? String, !id.isEmpty,
                  let container = item["container"] as? String, !container.isEmpty else { continue }
            var path = container
            while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
            if path.hasPrefix("/var/") { path = "/private" + path }
            if map[path] == nil { map[path] = id }
        }
        return map
    }

    private static var displayNameCache: [String: String]?

    /// Identifiant → nom réel lu dans l'Info.plist de chaque bundle (dossiers
    /// système et conteneurs d'apps utilisateur), mis en cache pour la session.
    static func displayNameMap() -> [String: String] {
        if let cached = displayNameCache { return cached }
        let fm = FileManager.default
        var map: [String: String] = [:]
        func scanApp(_ appDir: String) {
            let infoPath = appDir + "/Info.plist"
            try? Hotd0g.grant(appDir)
            let data: Data?
            if let viaHotd0g = (try? Hotd0g.readOptional(infoPath)) ?? nil { data = viaHotd0g }
            else { data = try? Data(contentsOf: URL(fileURLWithPath: infoPath)) }
            guard let data,
                  let info = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let bid = info["CFBundleIdentifier"] as? String, map[bid] == nil
            else { return }
            let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String)
            if let name, !name.isEmpty { map[bid] = name }
        }
        for root in ["/Applications", "/private/var/containers/Bundle/Application"] {
            try? Hotd0g.grant(root)
            guard let entries = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for entry in entries {
                let base = root + "/" + entry
                if entry.hasSuffix(".app") { scanApp(base); continue }
                try? Hotd0g.grant(base)
                if let inner = try? fm.contentsOfDirectory(atPath: base) {
                    for i in inner where i.hasSuffix(".app") { scanApp(base + "/" + i) }
                }
            }
        }
        displayNameCache = map
        return map
    }

    /// Nom lisible pour un identifiant : nom LaunchServices, puis Info.plist,
    /// puis liste curatée, puis dernier composant embelli du bundle id.
    static func friendlyName(for bundleID: String) -> String {
        let known: [String: String] = [
            "com.tencent.xin": "WeChat",
            "com.tencent.mqq": "QQ",
            "com.alipay.iphoneclient": "Alipay",
            "com.ss.iphone.ugc.Aweme": "Douyin",
            "com.zhiliaoapp.musically": "TikTok",
            "com.xingin.discover": "Xiaohongshu",
            "tv.danmaku.bilianime": "Bilibili",
            "com.taobao.taobao4iphone": "Taobao",
            "com.360buy.jdmobile": "JD",
            "com.sina.weibo": "Weibo",
            "com.netease.cloudmusic": "NetEase Music",
            "com.tencent.QQMusic": "QQ Music",
            "com.autonavi.amap": "Amap",
            "com.baidu.map": "Baidu Maps",
            "ph.telegra.Telegraph": "Telegram",
            "com.atebits.Tweetie2": "X",
            "com.burbn.instagram": "Instagram",
            "com.google.ios.youtube": "YouTube",
            "com.apple.Preferences": "Settings",
            "com.apple.mobilephone": "Phone",
            "com.apple.MobileSMS": "Messages",
            "com.apple.mobilesafari": "Safari",
            "com.apple.mobileslideshow": "Photos",
            "com.apple.camera": "Camera",
            "com.apple.Music": "Music",
            "com.apple.AppStore": "App Store",
            "com.apple.Passbook": "Wallet",
            "com.apple.mobilemail": "Mail",
            "com.apple.mobilenotes": "Notes",
            "com.apple.mobilecal": "Calendar",
            "com.apple.mobiletimer": "Clock",
            "com.apple.weather": "Weather",
            "com.apple.Maps": "Maps",
            "com.apple.DocumentsApp": "Files",
            "com.apple.shortcuts": "Shortcuts",
            "com.apple.calculator": "Calculator",
            "com.apple.Health": "Health",
            "com.apple.facetime": "FaceTime",
            "com.apple.MobileAddressBook": "Contacts",
            "com.google.Tachyon": "Google Meet",
        ]
        if bundleID == "com.apple.MobileStore" { return "iTunes Store" }
        if let ls = name(for: bundleID), !ls.isEmpty, ls != bundleID { return ls }
        if let real = displayNameMap()[bundleID], !real.isEmpty { return real }
        if let name = known[bundleID] { return name }
        let last = bundleID.split(separator: ".").last.map(String.init) ?? bundleID
        return last.isEmpty ? bundleID : last.prefix(1).uppercased() + last.dropFirst()
    }
}

/// Shim compatible avec l'API `Hotd0g` de GestaltMoon, branché sur KITAccess
/// (worse_query) : mêmes opérations fichiers, sans le transport siriactionsd.
enum Hotd0g {
    /// UF_IMMUTABLE (sys/stat.h).
    private static let immutableFlag: UInt32 = 0x00000002

    static var hasBroadToken: Bool { KITRuntime.isSupported() }

    static func autoDiscoverCarrier() {}

    static func grant(_ path: String) throws {
        guard !path.isEmpty else { throw KITFailure(T("Chemin vide.")) }
        guard KITAccess.shared.grant(path) else {
            throw KITFailure(T("Accès refusé : %@", String(describing: path)))
        }
    }

    static func readOptional(_ path: String) throws -> Data? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        return try Data(contentsOf: URL(fileURLWithPath: path))
    }

    static func write(_ path: String, _ data: Data) throws {
        try grant((path as NSString).deletingLastPathComponent)
        let url = URL(fileURLWithPath: path)
        try data.write(to: url)
        guard try Data(contentsOf: url) == data else {
            throw KITFailure(T("Vérification d'écriture échouée : %@", String(describing: (path as NSString).lastPathComponent)))
        }
    }

    static func remove(_ path: String) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return }
        try fm.removeItem(atPath: path)
    }

    static func isLocked(_ path: String) -> Bool? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return (info.st_flags & immutableFlag) != 0
    }

    static func setLocked(_ path: String, _ locked: Bool) throws {
        try grant((path as NSString).deletingLastPathComponent)
        guard chflags(path, locked ? immutableFlag : 0) == 0 else {
            throw KITFailure(T("Impossible de %@ %@.", String(describing: locked ? T("verrouiller") : T("déverrouiller")), String(describing: (path as NSString).lastPathComponent)))
        }
    }
}

/// Petites vérifications de fichiers partagées par les stores GestaltMoon :
/// un fichier absent est distinct d'un fichier illisible ou d'un marqueur vide.
enum StoredFile {
    static func readIfPresent(_ url: URL) throws -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    static func dictionary(_ data: Data, at url: URL) throws -> [String: Any] {
        let value = try PropertyListSerialization.propertyList(from: data, format: nil)
        guard let dictionary = value as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: url])
        }
        return dictionary
    }
}
