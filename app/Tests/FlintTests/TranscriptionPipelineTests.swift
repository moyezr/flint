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

    func testSameModelReusedUntilTierChanges() async throws {
        let pipeline = TranscriptionPipeline { _ in
            try await TranscriptionModel(config: WhisperKitConfig(load: false, download: false))
        }
        let first = try await pipeline.model(for: descriptor(.fast))
        let repeated = try await pipeline.model(for: descriptor(.fast))
        XCTAssertTrue(first === repeated)
        _ = try await pipeline.model(for: descriptor(.balanced))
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
