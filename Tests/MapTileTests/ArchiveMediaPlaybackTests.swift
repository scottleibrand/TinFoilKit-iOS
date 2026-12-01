import SwiftUI
import WebKit
import XCTest
import ZIMArchive
@testable import TinfoilKit

final class ArchiveMediaPlaybackTests: XCTestCase {
    @MainActor
    func testZstandardArchiveMediaLoadsAndSeeksInReader() async throws {
        try await verifyInReader("large-offline-media-zstd.zim")
    }

    @MainActor
    func testXZArchiveMediaLoadsAndSeeksInReader() async throws {
        try await verifyInReader("large-offline-media-xz.zim")
    }

    private struct MediaState: Decodable {
        let duration: Double?
        let currentTime: Double
        let readyState: Int
        let networkState: Int
        let seeking: Bool
        let error: String?
    }

    @MainActor
    private func verifyInReader(_ name: String) async throws {
        let fixture = URL.documentsDirectory.appendingPathComponent(name)
        try XCTSkipUnless(FileManager.default.fileExists(atPath: fixture.path),
                          "Build and stage the ArchiveMediaFixture in the dedicated simulator’s Documents.")
        let source = try ZIMArchive(fileURL: fixture)
        XCTAssertNil(try source.directResourceInfo(at: "large.wav"))
        XCTAssertNil(try source.directResourceInfo(at: "large.mp4"))

        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = InstalledLibrary(directory: directory.appendingPathComponent("Library"))
        let archive = try await library.importArchive(from: fixture)
        let shelf = ReadingShelf(file: directory.appendingPathComponent("reading.json"))
        let controller = UIHostingController(rootView: NavigationStack {
            ArchiveReaderView(library: library, archive: archive)
        }.environmentObject(shelf))

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKey()
        }

        let clock = ContinuousClock()
        let pageDeadline = clock.now + .seconds(15)
        var loaded: WKWebView?
        while clock.now < pageDeadline {
            if let webView = findWebView(in: controller.view), webView.url?.scheme == "zim", !webView.isLoading {
                loaded = webView
                break
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        let webView = try XCTUnwrap(loaded, "The archive’s real WebKit reader should load its landing page.")
        XCTAssertFalse(webView.configuration.defaultWebpagePreferences.allowsContentJavaScript)

        let expected = [Double(34 * 1024 * 1024) / 96_000, 4.0]
        let metadata = try await waitForMedia(in: webView) { media in
            media.count == expected.count && media.allSatisfy { $0.readyState >= 1 && $0.duration != nil }
        }
        XCTAssertEqual(metadata.count, expected.count)
        for (item, duration) in zip(metadata, expected) {
            XCTAssertNil(item.error)
            XCTAssertGreaterThanOrEqual(item.readyState, 1, String(describing: item))
            XCTAssertEqual(try XCTUnwrap(item.duration), duration, accuracy: 0.2)
        }

        let targets = [expected[0] - 2, 2.75]
        _ = try await webView.evaluateJavaScript("""
            document.getElementById('archive-audio').currentTime = \(targets[0]);
            document.getElementById('archive-video').currentTime = \(targets[1]);
            """)
        let seeks = try await waitForMedia(in: webView) { media in
            media.count == targets.count && zip(media, targets).allSatisfy {
                !$0.0.seeking && $0.0.readyState >= 2 && abs($0.0.currentTime - $0.1) < 0.3
            }
        }
        XCTAssertEqual(seeks.count, targets.count)
        for (item, target) in zip(seeks, targets) {
            XCTAssertNil(item.error)
            XCTAssertFalse(item.seeking)
            XCTAssertGreaterThanOrEqual(item.readyState, 2)
            XCTAssertEqual(item.currentTime, target, accuracy: 0.3)
        }
    }

    // This code is injected by XCTest through WebKit's native API. The archive has no scripts.
    @MainActor
    private func waitForMedia(in view: WKWebView, until ready: ([MediaState]) -> Bool) async throws -> [MediaState] {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(20)
        var media: [MediaState] = []
        while clock.now < deadline {
            let result = try await view.evaluateJavaScript("""
                JSON.stringify(Array.from(document.querySelectorAll('audio, video'), element => ({
                    duration: element.duration,
                    currentTime: element.currentTime,
                    readyState: element.readyState,
                    networkState: element.networkState,
                    seeking: element.seeking,
                    error: element.error ? element.error.code + ': ' + element.error.message : null
                })))
                """)
            let json = try XCTUnwrap(result as? String)
            media = try JSONDecoder().decode([MediaState].self, from: Data(json.utf8))
            if ready(media) || media.contains(where: { $0.error != nil }) { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        return media
    }

    @MainActor
    private func findWebView(in view: UIView) -> WKWebView? {
        if let webView = view as? WKWebView { return webView }
        return view.subviews.lazy.compactMap { self.findWebView(in: $0) }.first
    }
}
