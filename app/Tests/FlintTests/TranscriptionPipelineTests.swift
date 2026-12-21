import XCTest
import WhisperKit
@testable import Flint

final class TranscriptionPipelineTests: XCTestCase {
    private func descriptor(_ tier: ModelTier) -> ModelConfigurationDescriptor {
        ModelConfigurationDescriptor(
            tier: tier,
            modelName: tier.modelName,
            downloadBase: FileManager.default.temporaryDirectory,
            modelFolder: nil
        )
    }

    func testParakeetRequiresAnInstalledModel() async throws {
        let pipeline = TranscriptionPipeline()
        do {
            _ = try await pipeline.model(for: descriptor(.parakeet))
            XCTFail("Missing Parakeet models should fail locally")
        } catch CocoaError.fileNoSuchFile {}
    }

    func testParakeetRejectsIncompleteFolderWithoutRepairingIt() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent(ModelTier.parakeet.modelName)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = ModelConfigurationDescriptor(
            tier: .parakeet, modelName: ModelTier.parakeet.modelName,
            downloadBase: root, modelFolder: folder
        )
        do {
            _ = try await TranscriptionPipeline().model(for: model)
            XCTFail("An empty Parakeet folder cannot be prepared")
        } catch CocoaError.fileReadCorruptFile {
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
        }
    }

    func testParakeetPadsOnlyShortClipsWithTrailingSilence() {
        let short: [Float] = [0.25, -0.5]
        let padded = TranscriptionModel.parakeetInput(short)
        XCTAssertEqual(padded.count, 4_800)
        XCTAssertEqual(Array(padded.prefix(2)), short)
        XCTAssertTrue(padded.dropFirst(2).allSatisfy { $0 == 0 })
        let longer = padded + short
        XCTAssertEqual(TranscriptionModel.parakeetInput(longer), longer)
    }

    func testSameModelReusedUntilTierChanges() async throws {
        let pipeline = TranscriptionPipeline { _ in
            try await TranscriptionModel(config: WhisperKitConfig(load: false, download: false))
        }
        let first = try await pipeline.model(for: descriptor(.fast))
        let repeated = try await pipeline.model(for: descriptor(.fast))
        XCTAssertTrue(first === repeated)
        _ = try await pipeline.model(for: descriptor(.parakeet))
        let reloaded = try await pipeline.model(for: descriptor(.fast))
        XCTAssertFalse(first === reloaded)
    }

    func testFailureAllowsImmediateRetry() async throws {
        actor Loader {
            var first = true

            func load() async throws -> TranscriptionModel {
                if first {
                    first = false
                    throw CocoaError(.fileReadCorruptFile)
                }
                return try await TranscriptionModel(config: WhisperKitConfig(load: false, download: false))
            }
        }
        let loader = Loader()
        let pipeline = TranscriptionPipeline { _ in try await loader.load() }
        do {
            _ = try await pipeline.model(for: descriptor(.accurate))
            XCTFail("Expected the initial load to fail")
        } catch CocoaError.fileReadCorruptFile {}
        _ = try await pipeline.model(for: descriptor(.accurate))
    }

    func testTimedOutLoadDoesNotBlockRetryOrEvictReplacement() async throws {
        let loader = SuspendedFirstLoad()
        let pipeline = TranscriptionPipeline { _ in try await loader.load() }
        let model = descriptor(.fast)
        let first = Task { _ = try await pipeline.model(for: model) }
        await fulfillment(of: [loader.started], timeout: 2)
        first.cancel()
        let completed = expectation(description: "Retry completed before stale load")
        let retry = Task {
            defer { completed.fulfill() }
            return ObjectIdentifier(try await pipeline.model(for: model))
        }
        await fulfillment(of: [completed], timeout: 2)
        await loader.resume()
        do {
            _ = try await first.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
        let cached = try await pipeline.model(for: model)
        let retryID = try await retry.value
        XCTAssertEqual(retryID, ObjectIdentifier(cached))
    }
}

private actor SuspendedFirstLoad {
    let started = XCTestExpectation(description: "First model load started")
    private var continuation: CheckedContinuation<Void, Never>?
    private var first = true

    func load() async throws -> TranscriptionModel {
        if first {
            first = false
            await withCheckedContinuation {
                continuation = $0
                started.fulfill()
            }
        }
        return try await TranscriptionModel(config: WhisperKitConfig(load: false, download: false))
    }

    func resume() {
        continuation?.resume()
    }
}
