import Foundation
import FluidAudio
import WhisperKit

enum ModelTier: String, CaseIterable, Equatable {
    case fast
    case balanced
    case accurate
    case parakeet

    static var selectable: [ModelTier] {
        ModelRecommendation.current.isAppleSilicon ? allCases : [.fast, .balanced, .accurate]
    }

    var displayName: String {
        switch self {
        case .fast:
            return "Fast"
        case .balanced:
            return "Balanced"
        case .accurate:
            return "Accurate"
        case .parakeet:
            return "Parakeet (Experimental)"
        }
    }

    var modelName: String {
        switch self {
        case .fast:
            return "tiny"
        case .balanced:
            return "base"
        case .accurate:
            return "large-v3-v20240930_626MB"
        case .parakeet:
            return "parakeet-tdt-0.6b-v3"
        }
    }

    var sizeLabel: String {
        switch self {
        case .fast:
            return "Small"
        case .balanced:
            return "Medium"
        case .accurate:
            return "~626 MB"
        case .parakeet:
            return "~613 MiB"
        }
    }

    var hardwareLabel: String {
        switch self {
        case .fast:
            return "Recommended for older Macs"
        case .balanced:
            return "Recommended for most Macs"
        case .accurate:
            return "Recommended for precise outputs on Apple Silicon"
        case .parakeet:
            return "Local transcription on Apple Silicon"
        }
    }
}

struct ModelRecommendation: Equatable {
    let isAppleSilicon: Bool

    var tier: ModelTier {
        isAppleSilicon ? .accurate : .balanced
    }

    var allowsOnboardingChoice: Bool {
        !isAppleSilicon
    }

    static var current: ModelRecommendation {
#if arch(arm64)
        ModelRecommendation(isAppleSilicon: true)
#else
        ModelRecommendation(isAppleSilicon: false)
#endif
    }
}

struct ModelMetadata: Equatable {
    let tier: ModelTier
    let displayName: String
    let modelName: String
    let sizeLabel: String
    let hardwareLabel: String
    let isInstalled: Bool
    let installedFolder: URL?
}

struct ModelConfigurationDescriptor: Equatable, Hashable {
    let tier: ModelTier
    let modelName: String
    let downloadBase: URL
    let modelFolder: URL?
}

private struct ModelPayloadFingerprint: Codable, Equatable {
    let fileCount: Int
    let totalByteCount: Int64
}

struct ModelManager {
    typealias Downloader = (String, URL?, ProgressCallback?) async throws -> URL

    enum ModelManagerError: LocalizedError, Equatable {
        case savedPathOutsideCacheRoot(URL)
        case downloadedPathOutsideCacheRoot(URL)
        case downloadedModelIsEmpty(URL)

        var errorDescription: String? {
            switch self {
            case .savedPathOutsideCacheRoot(let url):
                return "Refusing to delete model path outside Flint's model cache: \(url.path)"
            case .downloadedPathOutsideCacheRoot(let url):
                return "Downloaded model was outside Flint's model cache: \(url.path)"
            case .downloadedModelIsEmpty(let url):
                return "Downloaded model did not contain usable files: \(url.path)"
            }
        }
    }

    private let defaults: UserDefaults
    private let selectedTierKey: String
    private let installedFolderKeyPrefix: String
    private let installedFingerprintKeyPrefix: String
    let modelCacheRoot: URL
    private let fileManager: FileManager
    private let downloader: Downloader

    init(
        defaults: UserDefaults = .standard,
        selectedTierKey: String = "selectedModelTier",
        installedFolderKeyPrefix: String = "installedModelFolder",
        installedFingerprintKeyPrefix: String = "installedModelFingerprint",
        modelCacheRoot: URL = ModelManager.defaultModelCacheRoot(),
        fileManager: FileManager = .default,
        downloader: @escaping Downloader = ModelManager.productionDownloader
    ) {
        self.defaults = defaults
        self.selectedTierKey = selectedTierKey
        self.installedFolderKeyPrefix = installedFolderKeyPrefix
        self.installedFingerprintKeyPrefix = installedFingerprintKeyPrefix
        self.modelCacheRoot = modelCacheRoot
        self.fileManager = fileManager
        self.downloader = downloader
    }

    static func defaultModelCacheRoot() -> URL {
        let applicationSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return applicationSupport
            .appendingPathComponent("Flint", isDirectory: true)
            .appendingPathComponent("Models", isDirectory: true)
    }

    // FluidAudio reads this registry during download. Set the revision once, before its first use.
    private static let pinParakeetRevision: Void = {
        ModelRegistry.revisionOverrides["FluidInference/parakeet-tdt-0.6b-v3-coreml"] =
            "7dd20fe6b1797d35f5e3307e8b1732d9a178edfe"
    }()

    static func productionDownloader(
        variant: String,
        downloadBase: URL?,
        progressCallback: ProgressCallback?
    ) async throws -> URL {
        if variant == ModelTier.parakeet.modelName {
            guard let downloadBase else { throw CocoaError(.fileNoSuchFile) }
            let destination = downloadBase.appendingPathComponent(variant, isDirectory: true)
            guard (try? FileManager.default.destinationOfSymbolicLink(atPath: destination.path)) == nil else {
                throw ModelManagerError.downloadedPathOutsideCacheRoot(destination)
            }
            _ = pinParakeetRevision
            return try await AsrModels.download(
                to: destination, version: .v3, encoderPrecision: .int8V2
            ) { update in
                guard let progressCallback else { return }
                let progress = Progress(totalUnitCount: 1000)
                progress.completedUnitCount = Int64(update.fractionCompleted * 1000)
                progressCallback(progress)
            }
        }
        return try await WhisperKit.download(
            variant: variant,
            downloadBase: downloadBase,
            progressCallback: progressCallback
        )
    }

    func selectedTier() -> ModelTier {
        ModelTier(rawValue: defaults.string(forKey: selectedTierKey) ?? "") ?? .balanced
    }

    func saveSelectedTier(_ tier: ModelTier) {
        defaults.set(tier.rawValue, forKey: selectedTierKey)
    }

    func metadata() -> [ModelMetadata] {
        ModelTier.selectable.map(metadata(for:))
    }

    func metadata(for tier: ModelTier) -> ModelMetadata {
        let installedFolder = existingSavedFolder(for: tier)
        return ModelMetadata(
            tier: tier,
            displayName: tier.displayName,
            modelName: tier.modelName,
            sizeLabel: tier.sizeLabel,
            hardwareLabel: tier.hardwareLabel,
            isInstalled: installedFolder != nil,
            installedFolder: installedFolder
        )
    }

    func selectedConfigurationDescriptor() -> ModelConfigurationDescriptor {
        configurationDescriptor(for: selectedTier())
    }

    func configurationDescriptor(for tier: ModelTier) -> ModelConfigurationDescriptor {
        ModelConfigurationDescriptor(
            tier: tier,
            modelName: tier.modelName,
            downloadBase: modelCacheRoot,
            modelFolder: existingSavedFolder(for: tier)
        )
    }

    @discardableResult
    func downloadSelectedModel(progressCallback: ProgressCallback? = nil) async throws -> ModelMetadata {
        try await downloadModel(for: selectedTier(), progressCallback: progressCallback)
    }

    @discardableResult
    func downloadModel(for tier: ModelTier, progressCallback: ProgressCallback? = nil) async throws -> ModelMetadata {
        if existingSavedFolder(for: tier) != nil {
            return metadata(for: tier)
        }

        try removeInvalidSavedFolder(for: tier)

        try fileManager.createDirectory(at: modelCacheRoot, withIntermediateDirectories: true)
        let folder = try await downloader(tier.modelName, modelCacheRoot, progressCallback)
        guard isInsideModelCacheRoot(folder) else {
            throw ModelManagerError.downloadedPathOutsideCacheRoot(folder)
        }
        guard let fingerprint = payloadFingerprint(for: folder) else {
            try? fileManager.removeItem(at: folder)
            throw ModelManagerError.downloadedModelIsEmpty(folder)
        }
        // Inspect the compiled bundles once on installation, never parse them on shortcut press.
        if tier == .parakeet {
            guard folder.lastPathComponent == tier.modelName,
                  AsrModels.modelsExist(at: folder, version: .v3, encoderPrecision: .int8V2) else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        saveInstalledFolder(folder, fingerprint: fingerprint, for: tier)
        return metadata(for: tier)
    }

    func deleteSelectedModel() throws {
        try deleteModel(for: selectedTier())
    }

    func deleteModel(for tier: ModelTier) throws {
        guard let savedFolder = savedFolder(for: tier) else {
            return
        }

        guard isInsideModelCacheRoot(savedFolder) else {
            throw ModelManagerError.savedPathOutsideCacheRoot(savedFolder)
        }

        if fileManager.fileExists(atPath: savedFolder.path) {
            try fileManager.removeItem(at: savedFolder)
        }
        clearSavedModelReference(for: tier)
    }

    func deleteAllCachedModelsAndReferences() throws {
        for tier in ModelTier.allCases {
            guard let savedFolder = savedFolder(for: tier) else {
                continue
            }
            guard isInsideModelCacheRoot(savedFolder) else {
                throw ModelManagerError.savedPathOutsideCacheRoot(savedFolder)
            }
        }

        if fileManager.fileExists(atPath: modelCacheRoot.path) {
            let cachedItems = try fileManager.contentsOfDirectory(
                at: modelCacheRoot,
                includingPropertiesForKeys: nil
            )
            for item in cachedItems {
                try fileManager.removeItem(at: item)
            }
        }

        for tier in ModelTier.allCases {
            clearSavedModelReference(for: tier)
        }
    }

    private func existingSavedFolder(for tier: ModelTier) -> URL? {
        guard let folder = savedFolder(for: tier),
              isInsideModelCacheRoot(folder),
              let fingerprint = payloadFingerprint(for: folder) else {
            return nil
        }

        if let savedFingerprint = savedFingerprint(for: tier) {
            guard savedFingerprint == fingerprint else {
                return nil
            }
        } else {
            // Cache records created before integrity markers are upgraded in place without a re-download.
            saveFingerprint(fingerprint, for: tier)
        }
        return folder
    }

    private func savedFolder(for tier: ModelTier) -> URL? {
        guard let path = defaults.string(forKey: installedFolderKey(for: tier)), !path.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private func saveInstalledFolder(_ folder: URL, fingerprint: ModelPayloadFingerprint, for tier: ModelTier) {
        defaults.set(folder.path, forKey: installedFolderKey(for: tier))
        saveFingerprint(fingerprint, for: tier)
    }

    private func installedFolderKey(for tier: ModelTier) -> String {
        "\(installedFolderKeyPrefix).\(tier.rawValue)"
    }

    private func installedFingerprintKey(for tier: ModelTier) -> String {
        "\(installedFingerprintKeyPrefix).\(tier.rawValue)"
    }

    private func savedFingerprint(for tier: ModelTier) -> ModelPayloadFingerprint? {
        guard let data = defaults.data(forKey: installedFingerprintKey(for: tier)) else {
            return nil
        }
        return try? JSONDecoder().decode(ModelPayloadFingerprint.self, from: data)
    }

    private func saveFingerprint(_ fingerprint: ModelPayloadFingerprint, for tier: ModelTier) {
        guard let data = try? JSONEncoder().encode(fingerprint) else {
            return
        }
        defaults.set(data, forKey: installedFingerprintKey(for: tier))
    }

    private func clearSavedModelReference(for tier: ModelTier) {
        defaults.removeObject(forKey: installedFolderKey(for: tier))
        defaults.removeObject(forKey: installedFingerprintKey(for: tier))
    }

    private func removeInvalidSavedFolder(for tier: ModelTier) throws {
        guard let folder = savedFolder(for: tier) else {
            return
        }
        guard isInsideModelCacheRoot(folder) else {
            throw ModelManagerError.savedPathOutsideCacheRoot(folder)
        }
        if fileManager.fileExists(atPath: folder.path) {
            try fileManager.removeItem(at: folder)
        }
        clearSavedModelReference(for: tier)
    }

    private func payloadFingerprint(for folder: URL) -> ModelPayloadFingerprint? {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue,
              let enumerator = fileManager.enumerator(
                at: folder,
                includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
              ) else {
            return nil
        }

        var fileCount = 0
        var totalByteCount: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true else {
                continue
            }
            fileCount += 1
            totalByteCount += Int64(values.fileSize ?? 0)
        }

        guard fileCount > 0 else {
            return nil
        }
        return ModelPayloadFingerprint(fileCount: fileCount, totalByteCount: totalByteCount)
    }

    private func isInsideModelCacheRoot(_ url: URL) -> Bool {
        let rootPath = modelCacheRoot.standardizedFileURL.resolvingSymlinksInPath().path
        let candidatePath = url.standardizedFileURL.resolvingSymlinksInPath().path
        return candidatePath.hasPrefix(rootPath + "/")
    }
}
