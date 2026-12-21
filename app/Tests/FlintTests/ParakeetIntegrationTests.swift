import XCTest
@testable import Flint

final class ParakeetIntegrationTests: XCTestCase {
    func testCleanDownloadPrepareAndDelete() async throws {
        guard ProcessInfo.processInfo.environment["FLINT_RUN_PARAKEET_DOWNLOAD"] == "1" else {
            throw XCTSkip("Opt in to downloading the Parakeet model into a temporary cache.")
        }
        let suite = "ParakeetIntegration.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let manager = ModelManager(defaults: defaults, modelCacheRoot: root)
        manager.saveSelectedTier(.parakeet)
        let installed = try await manager.downloadSelectedModel()
        let folder = try XCTUnwrap(installed.installedFolder)
        XCTAssertTrue(installed.isInstalled)
        try await TranscriptionEngine(modelManager: manager).prepareSelectedModel()
        try manager.deleteSelectedModel()
        XCTAssertFalse(manager.metadata(for: .parakeet).isInstalled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }
}
