import Foundation
import Combine
import UIKit

@MainActor
final class PatchController: ObservableObject {
    @Published private(set) var statuses: [String: PatchProductStatus] = [:]
    @Published private(set) var busyProductID: String?
    @Published private(set) var busyAction: String?
    @Published private(set) var backend: String = "not available"
    @Published private(set) var lastError: String?
    @Published private(set) var exportNote: String?

    private var refreshInFlight = false

    var isBusy: Bool { busyProductID != nil }

    func status(for product: PatchProduct) -> PatchProductStatus {
        if busyProductID == product.id {
            return statuses[product.id] ?? .notLoaded
        }
        return statuses[product.id]
            ?? (FreeFireCatalog.hasPackage(for: product) ? .notLoaded : .packageMissing)
    }

    func refresh(target: PatchTarget) {
        guard busyProductID == nil, !refreshInFlight else { return }
        refreshInFlight = true

        let products = FreeFireCatalog.products
        Task.detached(priority: .userInitiated) {
            var resolved: [String: PatchProductStatus] = [:]
            for product in products where !FreeFireCatalog.hasPackage(for: product) {
                resolved[product.id] = .packageMissing
            }

            let bundleID = target.effectiveBundleID
            var backendName = PatchRuntime.backendDescription(target: target)
            do {
                let outcome = try PatchRuntime.withFileSystem(
                    target: target,
                    allowKernel: false
                ) { fileSystem -> ([String: PatchProductStatus], String) in
                    var map: [String: PatchProductStatus] = [:]
                    for product in products where FreeFireCatalog.hasPackage(for: product) {
                        guard let descriptor = OxideRecoilPatch.descriptor(for: product.id) else {
                            continue
                        }
                        map[product.id] = OxideRecoilPatch.status(
                            descriptor,
                            bundleID: bundleID,
                            fileSystem: fileSystem
                        )
                    }
                    return (map, fileSystem.backendName)
                }
                resolved.merge(outcome.0) { _, new in new }
                backendName = outcome.1
            } catch {
                let message = Self.short(error)
                for product in products where FreeFireCatalog.hasPackage(for: product) {
                    resolved[product.id] = .unavailable(message)
                }
                log("patch: status unavailable — \(Self.full(error))", level: .warning)
            }

            let finalStatuses = resolved
            let finalBackend = backendName
            await MainActor.run {
                self.refreshInFlight = false
                self.statuses = finalStatuses
                self.backend = finalBackend
            }
        }
    }

    func setEnabled(
        _ enabled: Bool,
        product: PatchProduct,
        target: PatchTarget,
        allowKernel: Bool
    ) {
        guard busyProductID == nil else { return }

        busyProductID = product.id
        busyAction = enabled ? "apply" : "restore"
        lastError = nil

        let productID = product.id

        Task.detached(priority: .userInitiated) {
            do {
                guard let descriptor = OxideRecoilPatch.descriptor(for: productID) else {
                    throw PatchServiceError.packageMissing(productID)
                }
                // Find the game container off the main thread: a renamed copy
                // is located by scanning every app container.
                let resolvedTarget = target.resolvedForPatching
                let bundleID = resolvedTarget.bundleID
                log(
                    "ui: \(enabled ? "apply" : "restore") \(productID) on \(bundleID)",
                    level: .info
                )
                let backendName = try PatchRuntime.withFileSystem(
                    target: resolvedTarget,
                    allowKernel: allowKernel
                ) { fileSystem -> String in
                    if enabled {
                        let result = try OxideRecoilPatch.apply(
                            descriptor,
                            bundleID: bundleID,
                            fileSystem: fileSystem
                        )
                        log(
                            "ui: \(productID) applied through \(result.backend) — \(result.paths.count) file(s)",
                            level: .success
                        )
                    } else {
                        let restored = try OxideRecoilPatch.restore(
                            descriptor,
                            bundleID: bundleID,
                            fileSystem: fileSystem
                        )
                        log("ui: restored \(restored.count) file(s) for \(productID)", level: .success)
                    }
                    return fileSystem.backendName
                }

                await MainActor.run {
                    self.busyProductID = nil
                    self.busyAction = nil
                    self.backend = backendName
                    self.statuses[productID] = enabled ? .loaded : .notLoaded
                    SoundPlayer.shared.playEffect(enabled ? "activar" : "desactivar")
                }
            } catch {
                let message = Self.short(error)
                let full = Self.full(error)
                log("ui: \(productID) failed — \(full)", level: .error)
                await MainActor.run {
                    self.busyProductID = nil
                    self.busyAction = nil
                    self.lastError = full
                    self.statuses[productID] = .unavailable(message)
                }
            }
        }
    }

    /// Copies the weapon bundle the device is reading into the app's
    /// Documents/export folder so the installed build can be inspected.
    func exportAvatarAsset(target: PatchTarget) {
        guard busyProductID == nil else { return }

        busyProductID = "export.bundle"
        lastError = nil
        exportNote = nil
        let descriptor = OxideRecoilPatch.noRecoil

        Task.detached(priority: .userInitiated) {
            do {
                let written = try PatchRuntime.withFileSystem(
                    target: target,
                    allowKernel: false
                ) { fileSystem -> [String] in
                    let targets = try OxideRecoilPatch.existingTargets(
                        descriptor,
                        bundleID: target.effectiveBundleID,
                        fileSystem: fileSystem
                    )
                    guard let first = targets.first else {
                        throw PatchServiceError.targetMissing(descriptor.fileName)
                    }
                    let data = try fileSystem.read(first)
                    let directory = FileManager.default
                        .urls(for: .documentDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent("export", isDirectory: true)
                    try FileManager.default.createDirectory(
                        at: directory,
                        withIntermediateDirectories: true
                    )
                    let name = (first as NSString).lastPathComponent + ".bin"
                    try data.write(
                        to: directory.appendingPathComponent(name),
                        options: .atomic
                    )
                    log(
                        "patch: exported \(first) — \(data.count) B, "
                            + "sha256 \(PatchPath.sha256Hex(data).prefix(16))",
                        level: .success
                    )
                    return ["\(name) (\(data.count) B)"]
                }

                await MainActor.run {
                    self.busyProductID = nil
                    self.busyAction = nil
                    self.exportNote = written.joined(separator: ", ")
                    log(
                        "ui: bundle exported — Files › Oxide › export › \(self.exportNote ?? "")",
                        level: .success
                    )
                }
            } catch {
                let message = Self.short(error)
                let full = Self.full(error)
                log("ui: export failed — \(full)", level: .error)
                await MainActor.run {
                    self.busyProductID = nil
                    self.busyAction = nil
                    self.lastError = full
                    self.exportNote = message
                }
            }
        }
    }

    private nonisolated static func full(_ error: Error) -> String {
        (error as? PatchServiceError)?.errorDescription ?? error.localizedDescription
    }

    private nonisolated static func short(_ error: Error) -> String {
        let text = full(error)
        return text.count > 96 ? String(text.prefix(93)) + "…" : text
    }
}
