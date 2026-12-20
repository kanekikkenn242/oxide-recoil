import Foundation

struct OxidePatchDescriptor {
    let productID: String
    /// Resource name of the patched Unity bundle in the app bundle.
    let resourceName: String
    /// Shipped file name of the bundle inside the game.
    let fileName: String
    /// Logical prefix used to find cached copies (Addressables renames files).
    let filePrefix: String
}

struct OxidePatchApplyResult {
    let backend: String
    let paths: [String]
}

/// Remembers which container-relative bundle copies a product was written to,
/// so restore only touches the files this app changed.
enum OxidePatchStore {
    private static func key(_ productID: String, _ bundleID: String) -> String {
        "oxide.bundle.paths.\(bundleID).\(productID)"
    }

    static func save(_ paths: [String], productID: String, bundleID: String) {
        UserDefaults.standard.set(paths, forKey: key(productID, bundleID))
    }

    static func load(productID: String, bundleID: String) -> [String] {
        UserDefaults.standard.stringArray(forKey: key(productID, bundleID)) ?? []
    }

    static func clear(productID: String, bundleID: String) {
        UserDefaults.standard.removeObject(forKey: key(productID, bundleID))
    }
}

/// Applies patched Oxide Unity asset bundles (No Recoil, Aim Assist) over the
/// copies the game reads. Each payload is the shipped bundle with a few
/// tuning objects edited. Original bytes are kept in `BackupStore` and put
/// back by `restore`.
enum OxideRecoilPatch {
    static let productID = "no_recoil"

    static let noRecoil = OxidePatchDescriptor(
        productID: "no_recoil",
        resourceName: "no_recoil",
        fileName: "data-weapons-configs_assets_all_297ed2c57620a6b258999c9a14a193a0.bundle",
        filePrefix: "data-weapons-configs"
    )

    static let aimAssist = OxidePatchDescriptor(
        productID: "aim_assist",
        resourceName: "aim_assist",
        fileName: "data-core-local_assets_all_b457ed1c2c638245738240fcbdb8ac1c.bundle",
        filePrefix: "data-core-local"
    )

    static let descriptors: [OxidePatchDescriptor] = [noRecoil, aimAssist]

    static func descriptor(for productID: String) -> OxidePatchDescriptor? {
        descriptors.first { $0.productID == productID }
    }

    static func payload(_ descriptor: OxidePatchDescriptor) throws -> Data {
        guard let url = Bundle.main.url(
            forResource: descriptor.resourceName,
            withExtension: "bundle"
        )
            ?? Bundle.main.url(
                forResource: descriptor.resourceName,
                withExtension: "bundle",
                subdirectory: "Patches"
            ) else {
            throw PatchServiceError.packageMissing(descriptor.resourceName)
        }
        return try Data(contentsOf: url)
    }

    private static func candidatePaths(
        _ descriptor: OxidePatchDescriptor,
        bundleID: String
    ) -> [String] {
        [
            "Data/Raw/aa/iOS/\(descriptor.fileName)",
            "Documents/com.unity.addressables/aa/iOS/\(descriptor.fileName)",
            "Documents/com.unity.addressables/\(descriptor.fileName)",
            "Library/Caches/com.unity.addressables/aa/iOS/\(descriptor.fileName)",
            "Library/Caches/com.unity.addressables/\(descriptor.fileName)",
            "Library/Caches/\(bundleID)/\(descriptor.fileName)"
        ]
    }

    /// Every on-device copy of the bundle: the shipped copy inside the `.app`
    /// when reachable, and any Addressables cache download. Unity Addressables
    /// may name cached files from their digest, so the cache trees are walked
    /// for matching names too.
    static func existingTargets(
        _ descriptor: OxidePatchDescriptor,
        bundleID: String,
        fileSystem: PatchFileSystem
    ) throws -> [String] {
        var found: [String] = []
        var seen = Set<String>()
        func add(_ path: String) {
            guard seen.insert(path).inserted else { return }
            found.append(path)
        }

        for candidate in candidatePaths(descriptor, bundleID: bundleID) {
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
            for path in search(
                fileSystem: fileSystem,
                directory: root,
                prefix: descriptor.filePrefix,
                depth: 0
            ) {
                add(path)
            }
        }
        return found
    }

    private static func search(
        fileSystem: PatchFileSystem,
        directory: String,
        prefix: String,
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
                    prefix: prefix,
                    depth: depth + 1
                ))
            } else if entry.name.hasPrefix(prefix) && entry.name.hasSuffix(".bundle") {
                result.append(path)
            }
        }
        return result
    }

    static func apply(
        _ descriptor: OxidePatchDescriptor,
        bundleID: String,
        fileSystem: PatchFileSystem
    ) throws -> OxidePatchApplyResult {
        let patched = try payload(descriptor)
        let targets = try existingTargets(descriptor, bundleID: bundleID, fileSystem: fileSystem)
        guard !targets.isEmpty else {
            throw PatchServiceError.targetMissing(descriptor.fileName)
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
            log("patch: writing \(descriptor.productID) -> \(path) [\(fileSystem.backendName)]")
            try fileSystem.write(patched, to: path)
            let readBack = try fileSystem.read(path)
            guard readBack == patched else {
                throw PatchServiceError.verificationFailed(path)
            }
            log("patch: verified \(path)", level: .success)
            applied.append(path)
        }
        guard !applied.isEmpty else {
            throw PatchServiceError.targetMissing(descriptor.fileName)
        }
        OxidePatchStore.save(applied, productID: descriptor.productID, bundleID: bundleID)
        return OxidePatchApplyResult(backend: fileSystem.backendName, paths: applied)
    }

    @discardableResult
    static func restore(
        _ descriptor: OxidePatchDescriptor,
        bundleID: String,
        fileSystem: PatchFileSystem
    ) throws -> [String] {
        let patched = try? payload(descriptor)
        var paths = OxidePatchStore.load(productID: descriptor.productID, bundleID: bundleID)
        if paths.isEmpty {
            paths = (try? existingTargets(descriptor, bundleID: bundleID, fileSystem: fileSystem)) ?? []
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
        OxidePatchStore.clear(productID: descriptor.productID, bundleID: bundleID)
        return restored
    }

    static func status(
        _ descriptor: OxidePatchDescriptor,
        bundleID: String,
        fileSystem: PatchFileSystem
    ) -> PatchProductStatus {
        guard let patched = try? payload(descriptor) else { return .packageMissing }
        guard let targets = try? existingTargets(
            descriptor,
            bundleID: bundleID,
            fileSystem: fileSystem
        ), !targets.isEmpty else {
            return .unavailable("Oxide game bundle is not reachable on this device")
        }
        for path in targets {
            if let current = try? fileSystem.read(path), current == patched {
                return .loaded
            }
        }
        return .notLoaded
    }
}
