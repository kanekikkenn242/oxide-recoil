import Foundation

struct OxidePatchApplyResult {
    let backend: String
    let paths: [String]
}

/// Remembers which container-relative bundle copies the No Recoil payload was
/// written to, so restore only touches the files this app changed.
enum OxidePatchStore {
    private static func key(_ bundleID: String) -> String {
        "oxide.noRecoil.paths.\(bundleID)"
    }

    static func save(_ paths: [String], bundleID: String) {
        UserDefaults.standard.set(paths, forKey: key(bundleID))
    }

    static func load(bundleID: String) -> [String] {
        UserDefaults.standard.stringArray(forKey: key(bundleID)) ?? []
    }

    static func clear(bundleID: String) {
        UserDefaults.standard.removeObject(forKey: key(bundleID))
    }
}

/// Applies the bundled "no recoil" Unity asset bundle over Oxide's weapon
/// configs bundle. The payload is the shipped
/// `data-weapons-configs_assets_all_<hash>.bundle` with every RecoilConfig
/// float field zeroed. The original bytes are kept in `BackupStore` and put
/// back by `restore`.
enum OxideRecoilPatch {
    static let productID = "no_recoil"
    static let bundleFileName =
        "data-weapons-configs_assets_all_297ed2c57620a6b258999c9a14a193a0.bundle"
    private static let filePrefix = "data-weapons-configs"

    static func payload() throws -> Data {
        guard let url = Bundle.main.url(forResource: "no_recoil", withExtension: "bundle")
            ?? Bundle.main.url(
                forResource: "no_recoil",
                withExtension: "bundle",
                subdirectory: "Patches"
            ) else {
            throw PatchServiceError.packageMissing("no_recoil")
        }
        return try Data(contentsOf: url)
    }

    private static func candidatePaths(bundleID: String) -> [String] {
        [
            "Data/Raw/aa/iOS/\(bundleFileName)",
            "Documents/com.unity.addressables/aa/iOS/\(bundleFileName)",
            "Documents/com.unity.addressables/\(bundleFileName)",
            "Library/Caches/com.unity.addressables/aa/iOS/\(bundleFileName)",
            "Library/Caches/com.unity.addressables/\(bundleFileName)",
            "Library/Caches/\(bundleID)/\(bundleFileName)"
        ]
    }

    /// Every on-device copy of the weapons bundle: the shipped copy inside the
    /// `.app` when reachable, and any Addressables cache download. Unity
    /// Addressables may name cached files from their digest, so the cache
    /// trees are walked for matching names too.
    static func existingTargets(bundleID: String, fileSystem: PatchFileSystem) throws -> [String] {
        var found: [String] = []
        var seen = Set<String>()
        func add(_ path: String) {
            guard seen.insert(path).inserted else { return }
            found.append(path)
        }

        for candidate in candidatePaths(bundleID: bundleID) {
            guard (try? fileSystem.exists(candidate)) == true else { continue }
            if let resolved = try? fileSystem.resolveExisting(candidate) {
                add(resolved)
            } else {
                add(candidate)
            }
        }

        for root in [
            "Documents/com.unity.addressables",
            "Library/Caches/com.unity.addressables",
            "Library/Caches/\(bundleID)"
        ] {
            for path in search(fileSystem: fileSystem, directory: root, depth: 0) {
                add(path)
            }
        }
        return found
    }

    private static func search(
        fileSystem: PatchFileSystem,
        directory: String,
        depth: Int
    ) -> [String] {
        guard depth <= 5 else { return [] }
        let entries = fileSystem.entries(in: directory)
        var result: [String] = []
        for entry in entries {
            let path = directory + "/" + entry.name
            if entry.isDirectory {
                result.append(contentsOf: search(
                    fileSystem: fileSystem,
                    directory: path,
                    depth: depth + 1
                ))
            } else if entry.name.hasPrefix(filePrefix) && entry.name.hasSuffix(".bundle") {
                result.append(path)
            }
        }
        return result
    }

    static func apply(bundleID: String, fileSystem: PatchFileSystem) throws -> OxidePatchApplyResult {
        let patched = try payload()
        let targets = try existingTargets(bundleID: bundleID, fileSystem: fileSystem)
        guard !targets.isEmpty else {
            throw PatchServiceError.targetMissing(bundleFileName)
        }

        var applied: [String] = []
        for path in targets {
            guard let current = try? fileSystem.read(path) else { continue }
            if current == patched {
                applied.append(path)
                continue
            }
            if !BackupStore.hasBackup(bundleID: bundleID, relativePath: path) {
                let record = try BackupStore.capture(
                    current,
                    bundleID: bundleID,
                    relativePath: path
                )
                log(
                    "patch: captured \(PatchPath.prettyBytes(record.size)) original for \(path)",
                    level: .info
                )
            }
            log("patch: writing no recoil bundle -> \(path) [\(fileSystem.backendName)]")
            try fileSystem.write(patched, to: path)
            let readBack = try fileSystem.read(path)
            guard readBack == patched else {
                throw PatchServiceError.verificationFailed(path)
            }
            log("patch: verified \(path)", level: .success)
            applied.append(path)
        }
        guard !applied.isEmpty else {
            throw PatchServiceError.targetMissing(bundleFileName)
        }
        OxidePatchStore.save(applied, bundleID: bundleID)
        return OxidePatchApplyResult(backend: fileSystem.backendName, paths: applied)
    }

    @discardableResult
    static func restore(bundleID: String, fileSystem: PatchFileSystem) throws -> [String] {
        let patched = try? payload()
        var paths = OxidePatchStore.load(bundleID: bundleID)
        if paths.isEmpty {
            paths = (try? existingTargets(bundleID: bundleID, fileSystem: fileSystem)) ?? []
        }

        var restored: [String] = []
        for path in paths {
            guard let current = try? fileSystem.read(path) else {
                restored.append(path)
                continue
            }
            // Only write the backup back while the file still holds the bytes
            // this app wrote; a bundle the game refreshed is left alone.
            if let patched, current == patched,
               BackupStore.hasBackup(bundleID: bundleID, relativePath: path) {
                let original = try BackupStore.read(bundleID: bundleID, relativePath: path)
                log("patch: restoring \(path) [\(fileSystem.backendName)]")
                try fileSystem.write(original, to: path)
                let readBack = try fileSystem.read(path)
                guard readBack == original else {
                    throw PatchServiceError.verificationFailed(path)
                }
                log("patch: restored \(path)", level: .success)
            }
            restored.append(path)
        }
        OxidePatchStore.clear(bundleID: bundleID)
        return restored
    }

    static func status(bundleID: String, fileSystem: PatchFileSystem) -> PatchProductStatus {
        guard let patched = try? payload() else { return .packageMissing }
        guard let targets = try? existingTargets(bundleID: bundleID, fileSystem: fileSystem),
              !targets.isEmpty else {
            return .unavailable("Oxide weapon bundle is not reachable on this device")
        }
        for path in targets {
            if let current = try? fileSystem.read(path), current == patched {
                return .loaded
            }
        }
        return .notLoaded
    }
}
