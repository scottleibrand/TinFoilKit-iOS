import CryptoKit
import Foundation
import XCTest
@testable import TinfoilKit

final class OfflineModelStoreTests: XCTestCase {
    @MainActor
    func testCompletedDownloadBecomesVisibleOnlyAfterVerificationAndCanBeRemoved() async throws {
        let (files, payload) = fixture()
        defer { try? FileManager.default.removeItem(at: files.directory) }
        try files.prepare()
        try payload.write(to: files.partial.file)

        let pending = OfflineModelStore(directory: files.directory, artifact: files.artifact)
        XCTAssertEqual(pending.status, .paused)
        XCTAssertNil(pending.installedURL)

        let installed = try await files.install(cellular: false) { _ in }
        XCTAssertEqual(try Data(contentsOf: installed), payload)
        XCTAssertFalse(files.hasPartial)

        let reopened = OfflineModelStore(directory: files.directory, artifact: files.artifact)
        XCTAssertEqual(reopened.status, .installed)
        XCTAssertEqual(reopened.installedURL, installed)
        reopened.remove()
        XCTAssertEqual(reopened.status, .available)
        XCTAssertNil(reopened.installedURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installed.path))
    }

    func testWrongChecksumAndChangedInstalledFileAreNeverExposed() async throws {
        let (files, payload) = fixture()
        defer { try? FileManager.default.removeItem(at: files.directory) }
        try files.prepare()
        try Data(repeating: 0, count: payload.count).write(to: files.partial.file)
        do {
            _ = try await files.install(cellular: false) { _ in }
            XCTFail("The model checksum must be verified.")
        } catch {
            XCTAssertNil(files.verifiedInstalledURL())
            XCTAssertFalse(files.hasPartial)
        }

        try files.prepare()
        try payload.write(to: files.partial.file)
        let installed = try await files.install(cellular: false) { _ in }
        try Data(repeating: 0, count: payload.count).write(to: installed)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: installed.path
        )
        XCTAssertNil(files.verifiedInstalledURL())
    }

    @MainActor
    func testRelaunchRetainsValidatedRangeAndDiscardClearsIt() throws {
        let (files, payload) = fixture()
        defer { try? FileManager.default.removeItem(at: files.directory) }
        try files.prepare()
        try payload.prefix(10).write(to: files.partial.file)
        var digest = SHA256()
        digest.update(data: payload.prefix(6))
        try files.partial.save(offset: 6, validator: "\"fixture\"", hash: digest)
        let reopened = OfflineModelStore(directory: files.directory, artifact: files.artifact)
        XCTAssertEqual(reopened.status, .paused)
        let resume = try XCTUnwrap(files.partial.resume())
        XCTAssertEqual(resume.offset, 6)
        XCTAssertEqual(resume.validator, "\"fixture\"")
        XCTAssertEqual(try Data(contentsOf: files.partial.file), payload.prefix(6))
        reopened.discardPartialDownload()
        XCTAssertEqual(reopened.status, .available)
        XCTAssertNil(try files.partial.resume())
    }

    func testFullVerificationDetectsSameSizeDamageEvenWithUnchangedModificationDate() async throws {
        let (files, payload) = fixture()
        defer { try? FileManager.default.removeItem(at: files.directory) }
        try files.prepare()
        try payload.write(to: files.partial.file)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: files.partial.file.path)
        let installed = try await files.install(cellular: false) { _ in }
        XCTAssertTrue(files.hasInstalledFiles)
        try files.verifyInstalled(checksums: true)
        try Data(repeating: 0, count: payload.count).write(to: installed)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: installed.path)
        try files.verifyInstalled(checksums: false)
        XCTAssertThrowsError(try files.verifyInstalled(checksums: true))
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.path))
    }

    @MainActor
    func testRepairInvalidatesReceiptBeforeInstallingVerifiedReplacement() async throws {
        let (files, payload) = fixture()
        defer { try? FileManager.default.removeItem(at: files.directory) }
        let installed = try await installCorruptModelWithMatchingReceipt(files, payload: payload)
        try files.prepare()
        try payload.write(to: files.partial.file)

        let store = OfflineModelStore(directory: files.directory, artifact: files.artifact)
        XCTAssertEqual(store.installedURL, installed)
        XCTAssertTrue(store.canRepairInstalledModel)
        try store.repairInstalledModel()
        XCTAssertNil(store.installedURL)
        XCTAssertFalse(store.canRepairInstalledModel)
        XCTAssertThrowsError(try store.repairInstalledModel())
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.path))

        let reopened = OfflineModelStore(directory: files.directory, artifact: files.artifact)
        XCTAssertNil(reopened.installedURL, "A relaunch must not expose the damaged model.")
        XCTAssertEqual(reopened.status, .paused)

        try await waitForRepair(store)
        XCTAssertEqual(store.status, .installed)
        XCTAssertEqual(store.installedURL, installed)
        XCTAssertEqual(try Data(contentsOf: installed), payload)
        try files.verifyInstalled(checksums: true)
    }

    @MainActor
    func testRepairRejectsBadReplacementAndMissingInstallation() async throws {
        let (files, payload) = fixture()
        defer { try? FileManager.default.removeItem(at: files.directory) }
        let empty = OfflineModelStore(directory: files.directory, artifact: files.artifact)
        XCTAssertFalse(empty.canRepairInstalledModel)
        XCTAssertThrowsError(try empty.repairInstalledModel())
        XCTAssertEqual(empty.status, .available)

        _ = try await installCorruptModelWithMatchingReceipt(files, payload: payload)
        try files.prepare()
        try Data(repeating: 0, count: payload.count).write(to: files.partial.file)
        let store = OfflineModelStore(directory: files.directory, artifact: files.artifact)
        try store.repairInstalledModel()
        try await waitForRepair(store)

        guard case .failed = store.status else { return XCTFail("The replacement must pass checksum verification.") }
        XCTAssertNil(store.installedURL)
        XCTAssertFalse(store.hasPartialDownload)
        let reopened = OfflineModelStore(directory: files.directory, artifact: files.artifact)
        XCTAssertNil(reopened.installedURL)
        XCTAssertEqual(reopened.status, .available)
    }

    private func installCorruptModelWithMatchingReceipt(_ files: OfflineModelFiles, payload: Data) async throws -> URL {
        try files.prepare()
        try payload.write(to: files.partial.file)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: files.partial.file.path)
        let installed = try await files.install(cellular: false) { _ in }
        try Data(repeating: 0, count: payload.count).write(to: installed)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: installed.path)
        return installed
    }

    @MainActor
    private func waitForRepair(_ store: OfflineModelStore) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(10)
        while clock.now < deadline {
            switch store.status {
            case .installed, .failed: return
            default: try await Task.sleep(for: .milliseconds(25))
            }
        }
        XCTFail("The model repair did not finish.")
    }

    private func fixture() -> (OfflineModelFiles, Data) {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let payload = Data("Synthetic fixture model".utf8)
        var digest = SHA256()
        digest.update(data: payload)
        let source = URL(string: "https://example.invalid/fixture.litertlm")!
        let artifact = OfflineModelArtifact(
            name: "Fixture",
            download: RegionalBundleManifest.Asset(filename: "fixture.litertlm", url: source,
                                                   byteCount: Int64(payload.count), sha256: RegionalDownloadState.hex(digest)),
            modelCard: source
        )
        return (OfflineModelFiles(directory: directory, artifact: artifact), payload)
    }
}
