import Foundation

enum FreeFireGame: String, CaseIterable, Identifiable, Codable {
    case freeFire = "com.catsbit.oxidesurvivalisland"

    var id: String { rawValue }
    var displayName: String { "Oxide: Survival Island" }
    var shortName: String { "Oxide" }
    var urlScheme: String { "oxide" }
}

enum PatchTarget: Hashable, Identifiable {
    case game(FreeFireGame)
    case container(bundleID: String, displayName: String)

    var id: String { bundleID }

    var bundleID: String {
        switch self {
        case .game(let game): return game.rawValue
        case .container(let bundleID, _): return bundleID
        }
    }

    var displayName: String {
        switch self {
        case .game(let game): return game.displayName
        case .container(let bundleID, let name): return name.isEmpty ? bundleID : name
        }
    }
}

enum PatchCategory: String, CaseIterable, Identifiable {
    case aimbot
    case hologram
    case skin
    case texture
    case fps
    case partidas
    case containers

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .aimbot: return "game.category.aimbot"
        case .hologram: return "game.category.hologram"
        case .skin: return "game.category.skin"
        case .texture: return "game.category.texture"
        case .fps: return "game.category.fps"
        case .partidas: return "game.category.partidas"
        case .containers: return "game.category.containers"
        }
    }

    var hasTabs: Bool { self == .aimbot }
}

enum AimbotTab: String, CaseIterable, Identifiable {
    case cache
    case avatar

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .cache: return "game.tab.cache"
        case .avatar: return "game.tab.avatar"
        }
    }
}

enum PatchSlot: String {
    case avatar
    case cache
    case texture
    case fps
}

struct PatchProduct: Identifiable, Equatable {
    let id: String
    let titleKey: String
    let subtitleKey: String
    let category: PatchCategory
    let tab: AimbotTab?
    let slot: PatchSlot
    let packageNames: [String]
    let badge: String?
    let noteKey: String?
    let stealth: Bool

    init(
        id: String,
        titleKey: String,
        subtitleKey: String,
        category: PatchCategory,
        tab: AimbotTab?,
        slot: PatchSlot,
        packageNames: [String],
        badge: String?,
        noteKey: String?,
        stealth: Bool = false
    ) {
        self.id = id
        self.titleKey = titleKey
        self.subtitleKey = subtitleKey
        self.category = category
        self.tab = tab
        self.slot = slot
        self.packageNames = packageNames
        self.badge = badge
        self.noteKey = noteKey
        self.stealth = stealth
    }

    static func == (lhs: PatchProduct, rhs: PatchProduct) -> Bool {
        lhs.id == rhs.id
    }
}

enum FreeFireCatalog {
    static let products: [PatchProduct] = [
        PatchProduct(
            id: OxideRecoilPatch.noRecoil.productID,
            titleKey: "oxide.noRecoil",
            subtitleKey: "oxide.noRecoil.subtitle",
            category: .aimbot,
            tab: .avatar,
            slot: .fps,
            packageNames: ["no_recoil"],
            badge: "NEW",
            noteKey: nil,
            stealth: true
        ),
        PatchProduct(
            id: OxideRecoilPatch.aimAssist.productID,
            titleKey: "oxide.aimAssist",
            subtitleKey: "oxide.aimAssist.subtitle",
            category: .aimbot,
            tab: .avatar,
            slot: .fps,
            packageNames: ["aim_assist"],
            badge: "AIM",
            noteKey: nil,
            stealth: true
        ),
        PatchProduct(
            id: OxideRecoilPatch.menuProductID,
            titleKey: "oxide.modMenu",
            subtitleKey: "oxide.modMenu.subtitle",
            category: .aimbot,
            tab: .avatar,
            slot: .fps,
            packageNames: ["OxideCheat"],
            badge: "MOD",
            noteKey: nil,
            stealth: true
        )
    ]

    static var patchesDirectory: URL {
        AppInfo.documentsURL.appendingPathComponent("Patches", isDirectory: true)
    }

    static func product(id: String) -> PatchProduct? {
        products.first { $0.id == id }
    }

    static func products(for category: PatchCategory, tab: AimbotTab? = nil) -> [PatchProduct] {
        products.filter {
            $0.category == category && (tab == nil || $0.tab == tab)
        }
    }

    static func packageName(for product: PatchProduct) -> String? {
        product.packageNames.first { packageURL(name: $0) != nil }
    }

    static func packageURL(name: String) -> URL? {
        let clean = name.hasSuffix(".3105") ? String(name.dropLast(5)) : name
        let fileManager = FileManager.default
        let candidates = [
            patchesDirectory.appendingPathComponent("\(clean).3105"),
            patchesDirectory.appendingPathComponent("\(clean).bundle"),
            AppInfo.documentsURL.appendingPathComponent("\(clean).3105")
        ]
        for candidate in candidates where fileManager.fileExists(atPath: candidate.path) {
            return candidate
        }
        if let bundled = Bundle.main.url(forResource: clean, withExtension: "3105") {
            return bundled
        }
        if let bundled = Bundle.main.url(forResource: clean, withExtension: "bundle") {
            return bundled
        }
        if let bundled = Bundle.main.url(forResource: clean, withExtension: "dylib") {
            return bundled
        }
        if let bundled = Bundle.main.url(
            forResource: clean,
            withExtension: "dylib",
            subdirectory: "Patches"
        ) {
            return bundled
        }
        if let bundled = Bundle.main.url(
            forResource: clean,
            withExtension: "bundle",
            subdirectory: "Patches"
        ) {
            return bundled
        }
        if let bundled = Bundle.main.url(
            forResource: clean,
            withExtension: "3105",
            subdirectory: "Patches"
        ) {
            return bundled
        }
        return nil
    }

    static func packageURL(for product: PatchProduct) -> URL? {
        for name in product.packageNames {
            if let url = packageURL(name: name) {
                return url
            }
        }
        return nil
    }

    static func hasPackage(for product: PatchProduct) -> Bool {
        packageURL(for: product) != nil
    }

    static func isRemotePackage(for product: PatchProduct) -> Bool {
        guard let url = packageURL(for: product) else { return false }
        return url.path.hasPrefix(patchesDirectory.path)
    }

    static func installedProductCount() -> Int {
        products.filter { hasPackage(for: $0) }.count
    }

    @discardableResult
    static func importPackage(from url: URL) throws -> (URL, PatchPackage) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }

        try FileManager.default.createDirectory(
            at: patchesDirectory,
            withIntermediateDirectories: true,
            attributes: nil
        )

        var fileName = url.lastPathComponent
        if !fileName.lowercased().hasSuffix(".3105") {
            fileName += ".3105"
        }
        let destination = patchesDirectory.appendingPathComponent(fileName)

        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: url, to: destination)

        do {
            let package = try PatchPackage.load(from: destination)
            log("package: imported \(fileName) — \(package.displayName), \(package.rules.count) rules", level: .success)
            return (destination, package)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }
}
