import Foundation

/// Oxide can be installed under another bundle id or another display name
/// (re-signed IPA, renamed app). This locator recognizes the game by its id,
/// by its name, or by the files only the game writes, so the patches still
/// reach it.
enum OxideGameLocator {
    static let canonicalID = FreeFireGame.freeFire.rawValue
    private static let cacheKey = "container.game.bundleID"
    private static let lock = NSLock()
    private static var cachedID: String?
    private static var validatedAt: Date?
    private static let revalidateInterval: TimeInterval = 30

    /// True when `bundleID` asks for the Oxide game target.
    static func isGameTarget(_ bundleID: String) -> Bool {
        bundleID == canonicalID
    }

    /// This app itself (the toolkit): its name is "Oxide" too, so it must
    /// never be taken for the game.
    static func isOwnIdentifier(_ identifier: String) -> Bool {
        let own = AppInfo.bundleID.lowercased()
        let lowered = identifier.lowercased()
        return lowered == own || lowered.hasPrefix(own + ".")
    }

    /// Bundle id of a re-signed or renamed copy of the game.
    static func isAliasIdentifier(_ identifier: String) -> Bool {
        let lowered = identifier.lowercased()
        guard ContainerStore.isPlausibleBundleIdentifier(identifier),
              !isOwnIdentifier(identifier) else {
            return false
        }
        if lowered.contains("catsbit") || lowered.contains("survivalisland") {
            return true
        }
        return lowered.contains("oxide")
    }

    /// Display name or executable name of the game.
    static func looksLikeGameName(_ name: String) -> Bool {
        let lowered = name.lowercased()
        return lowered.contains("oxide") || lowered.contains("survival island")
            || lowered.contains("survivalisland")
    }

    /// Files only the game writes inside its own container. Used when the
    /// container record cannot be read or names a renamed copy.
    ///
    /// The strong markers exist only in Oxide's data tree. A Unity addressable
    /// folder alone is shared by many games, so it never overrides a readable
    /// record; it only helps a container whose record is unreadable.
    static let strongMarkerPaths = [
        "Documents/Data/Raw/ios/gameassetbundles/cache_res.fileinfo",
        "Documents/Data/Raw/ios/gameassetbundles",
        "Documents/contentcache/Compulsory/ios/fileinfo"
    ]

    static let markerPaths = strongMarkerPaths + [
        "Documents/contentcache",
        "Documents/com.unity.addressables",
        "Library/Caches/com.unity.addressables"
    ]

    static func matchedMarkers(containerPath: String) -> [String] {
        markerPaths.filter { relative in
            FileManager.default.fileExists(
                atPath: (containerPath as NSString).appendingPathComponent(relative)
            )
        }
    }

    static func hasGameMarkers(containerPath: String) -> Bool {
        !matchedMarkers(containerPath: containerPath).isEmpty
    }

    static func hasStrongGameMarkers(containerPath: String) -> Bool {
        strongMarkerPaths.contains { relative in
            FileManager.default.fileExists(
                atPath: (containerPath as NSString).appendingPathComponent(relative)
            )
        }
    }

    /// `identifier` names the requested target, or is an alias of the game.
    static func matches(identifier: String, target bundleID: String) -> Bool {
        if identifier == bundleID { return true }
        guard isGameTarget(bundleID) else { return false }
        return isAliasIdentifier(identifier)
    }

    /// `name` is a display / executable name of the requested target.
    static func matches(name: String, target bundleID: String) -> Bool {
        guard isGameTarget(bundleID) else { return false }
        return looksLikeGameName(name)
    }

    /// The bundle id the game is really installed under. Returns the canonical
    /// id when no renamed copy is found.
    static func resolvedBundleID() -> String {
        lock.lock()
        let cached = cachedID
        let fresh = validatedAt.map { Date().timeIntervalSince($0) < revalidateInterval } ?? false
        lock.unlock()
        if let cached, fresh {
            return cached
        }
        if let cached, isValid(cached) {
            lock.lock()
            cachedID = cached
            validatedAt = Date()
            lock.unlock()
            return cached
        }

        guard let found = detect() else {
            lock.lock()
            cachedID = nil
            validatedAt = Date()
            lock.unlock()
            return canonicalID
        }
        lock.lock()
        cachedID = found
        validatedAt = Date()
        lock.unlock()
        return found
    }

    private static func isValid(_ identifier: String) -> Bool {
        if identifier == canonicalID { return true }
        return ContainerStore.installedContainers().contains { $0.bundleID == identifier }
    }

    private static func detect() -> String? {
        let catalog = ContainerStore.installedAppCatalog()
        if catalog.contains(where: { $0.bundleID == canonicalID }) {
            return canonicalID
        }
        let installed = ContainerStore.installedContainers()
        if installed.contains(where: { $0.bundleID == canonicalID }) {
            return canonicalID
        }

        // A re-signed copy keeps part of the original id ("catsbit", "oxide").
        for app in catalog where !isOwnIdentifier(app.bundleID) {
            if isAliasIdentifier(app.bundleID) {
                return remember(app.bundleID, app.displayName)
            }
        }
        for container in installed where !isOwnIdentifier(container.bundleID) {
            if isAliasIdentifier(container.bundleID) {
                return remember(container.bundleID, container.displayName)
            }
            if looksLikeGameName(container.displayName) {
                return remember(container.bundleID, container.displayName)
            }
        }
        // LaunchServices knows the display name even when no container path
        // was reported for the app.
        for app in catalog where !isOwnIdentifier(app.bundleID) {
            if looksLikeGameName(app.displayName) {
                return remember(app.bundleID, app.displayName)
            }
        }
        // Both catalogues are empty for a re-signed build. Find the game
        // container through the App Group escape and read its real bundle id.
        if let identifier = ContainerStore.resolveGameContainerIdentifier(
            canonicalID: canonicalID
        ), ContainerStore.isPlausibleBundleIdentifier(identifier),
           !isOwnIdentifier(identifier) {
            return remember(identifier, identifier)
        }
        return nil
    }

    private static func remember(_ identifier: String, _ name: String) -> String {
        UserDefaults.standard.set(identifier, forKey: cacheKey)
        log("game: Oxide found as \(identifier) (\(name))", level: .success)
        return identifier
    }
}

extension PatchTarget {
    /// Bundle id the target is really installed under.
    var effectiveBundleID: String {
        switch self {
        case .game: return OxideGameLocator.resolvedBundleID()
        case .container(let bundleID, _): return bundleID
        }
    }

    /// A `.game` target may point at a renamed or re-signed copy of the game;
    /// this turns it into that installed bundle id before any patch runs.
    var resolvedForPatching: PatchTarget {
        switch self {
        case .container: return self
        case .game(let game):
            let identifier = OxideGameLocator.resolvedBundleID()
            if identifier == game.rawValue { return self }
            return .container(bundleID: identifier, displayName: game.displayName)
        }
    }
}
