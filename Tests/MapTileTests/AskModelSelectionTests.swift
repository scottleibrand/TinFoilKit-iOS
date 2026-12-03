import Foundation
import XCTest
@testable import TinfoilKit

final class AskModelSelectionTests: XCTestCase {
    private let gemma = URL(fileURLWithPath: "/fixture/model.litertlm")

    func testPreferenceSelectsBetweenAvailableModels() {
        XCTAssertEqual(LibraryAnswer.preferredEngine(appleAvailable: true, downloadedModel: gemma,
                                                     preferDownloaded: false), .apple)
        XCTAssertEqual(LibraryAnswer.preferredEngine(appleAvailable: true, downloadedModel: gemma,
                                                     preferDownloaded: true), .downloaded(gemma))
    }

    func testSingleAvailableModelWinsRegardlessOfPreference() {
        for preferDownloaded in [false, true] {
            XCTAssertEqual(LibraryAnswer.preferredEngine(appleAvailable: true, downloadedModel: nil,
                                                         preferDownloaded: preferDownloaded), .apple)
            XCTAssertEqual(LibraryAnswer.preferredEngine(appleAvailable: false, downloadedModel: gemma,
                                                         preferDownloaded: preferDownloaded), .downloaded(gemma))
            XCTAssertNil(LibraryAnswer.preferredEngine(appleAvailable: false, downloadedModel: nil,
                                                       preferDownloaded: preferDownloaded))
        }
    }

    @MainActor
    func testAnExplicitNilEngineCannotGenerateAnAnswer() async {
        do {
            _ = try await LibraryAnswer.stream(question: "Where is the shutoff?",
                                               passages: [("Instructions", "Look next to the meter.")],
                                               engine: nil) { _ in
                XCTFail("Generation used an engine outside this request.")
            }
        } catch {
            return
        }
        XCTFail("Generation should report an unavailable engine.")
    }
}
