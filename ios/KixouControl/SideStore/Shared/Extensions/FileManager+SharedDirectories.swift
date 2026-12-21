//
//  FileManager+SharedDirectories.swift
//  AltStore
//
//  Created by Riley Testut on 5/14/20.
//  Copyright © 2020 Riley Testut. All rights reserved.
//

import Foundation

public extension FileManager
{
    // @livecontainer / Kixou Control: built-in SideStore runs inside Control
    // Center's sandbox without a signed App Group entitlement. The system
    // container URL is nil there, so the shared directory falls back to
    // Application Support/SideStoreShared inside SideStore's own home (the
    // same folder SideStoreSupport's hook returns). This does not depend on
    // the ObjC hook being installed.
    private var kixouSideStoreFallbackSharedDirectory: URL {
        let base = self.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? self.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? self.temporaryDirectory
        let directory = base.appendingPathComponent("SideStoreShared", isDirectory: true)
        if !self.fileExists(atPath: directory.path) {
            try? self.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
        }
        return directory
    }

    var altstoreSharedDirectory: URL? {
        #if os(tvOS)
        return self.cachesDirectory
        #else
        if let appGroup = Bundle.main.altstoreAppGroup,
           let sharedDirectoryURL = self.containerURL(forSecurityApplicationGroupIdentifier: appGroup) {
            return sharedDirectoryURL
        }

        return self.kixouSideStoreFallbackSharedDirectory
        #endif
    }
    
    var appBackupsDirectory: URL? {
        let appBackupsDirectory = self.altstoreSharedDirectory?.appendingPathComponent("Backups", isDirectory: true)
        return appBackupsDirectory
    }
    
    func backupDirectoryURL(forBundleIdentifier bundleIdentifier: String) -> URL?
    {
        let backupDirectoryURL = self.appBackupsDirectory?.appendingPathComponent(bundleIdentifier, isDirectory: true)
        return backupDirectoryURL
    }
    
    func deleteBackup(forBundleIdentifier bundleIdentifier: String) throws
    {
        debugLog("[FileManager] deleteBackup() started for \(bundleIdentifier)")
        defer { debugLog("[FileManager] deleteBackup() completed for \(bundleIdentifier)") }
        
        guard let backupDirectoryURL = self.backupDirectoryURL(forBundleIdentifier: bundleIdentifier) else {
            debugLog("[FileManager] deleteBackup: Failed to construct backup directory URL for \(bundleIdentifier)")
            return
        }
        
        guard self.fileExists(atPath: backupDirectoryURL.path) else {
            debugLog("[FileManager] deleteBackup: No backup directory exists at \(backupDirectoryURL.path)")
            return
        }
        
        try self.removeItem(at: backupDirectoryURL)
        debugLog("[FileManager] Successfully deleted backup directory for \(bundleIdentifier) at \(backupDirectoryURL.path)")
    }
}
