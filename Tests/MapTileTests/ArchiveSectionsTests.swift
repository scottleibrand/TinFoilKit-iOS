import SwiftUI
import WebKit
import XCTest
import ZIMArchive
@testable import TinfoilKit

final class ArchiveSectionsTests: XCTestCase {
    private struct Section: Decodable {
        let expanded: String?
        let tag: String?
        let name: String?
        let bodyVisible: Bool
    }

    private struct Page: Decodable {
        let outer: Section
        let nested: Section
        let open: Section
        let table: Section
        let captionlessTable: Section
        let appropedia: Section
        let navFrame: Section
        let captionVisible: Bool
        let titleRowVisible: Bool
        let nativeDetailsOpen: Bool
        let sentinel: String
    }

    private struct PublisherSection: Decodable {
        let expanded: String
        let bodyVisible: Bool
        let headingVisible: Bool
        let heading: String
    }

    @MainActor
    func testArchivedSectionsToggleInReaderWithoutRunningArchiveScripts() async throws {
        let fixture = URL.documentsDirectory.appendingPathComponent("archive-collapsible-sections.zim")
        let ready = "document.querySelectorAll('[data-tfk-collapse-toggle]').length === 7"
        try await withReader(fixture, ready: ready) { view in
            let initial = try await readPage(in: view)
            for section in [initial.outer, initial.nested, initial.open, initial.table,
                            initial.captionlessTable, initial.appropedia, initial.navFrame] {
                XCTAssertEqual(section.tag, "BUTTON")
                XCTAssertFalse(section.name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            }
            assertSection(initial.outer, expanded: false, visible: false)
            assertSection(initial.nested, expanded: false, visible: false)
            assertSection(initial.open, expanded: true, visible: true)
            assertSection(initial.table, expanded: false, visible: false)
            assertSection(initial.captionlessTable, expanded: false, visible: false)
            assertSection(initial.appropedia, expanded: false, visible: false)
            assertSection(initial.navFrame, expanded: false, visible: false)
            XCTAssertTrue(initial.captionVisible)
            XCTAssertTrue(initial.titleRowVisible)
            XCTAssertFalse(initial.nativeDetailsOpen)
            XCTAssertEqual(initial.sentinel, "Unchanged")

            try await clickSection("outer", in: view)
            let parentOpen = try await readPage(in: view)
            assertSection(parentOpen.outer, expanded: true, visible: true)
            assertSection(parentOpen.nested, expanded: false, visible: false)

            try await clickSection("nested", in: view)
            let childOpen = try await readPage(in: view)
            assertSection(childOpen.nested, expanded: true, visible: true)

            try await clickSection("outer", in: view)
            let parentClosed = try await readPage(in: view)
            assertSection(parentClosed.outer, expanded: false, visible: false)
            assertSection(parentClosed.nested, expanded: true, visible: false)

            try await clickSection("outer", in: view)
            try await clickSection("open-section", in: view)
            try await clickSection("table-section", in: view)
            try await clickSection("app-table", in: view)
            try await clickSection("app-section", in: view)
            try await clickSection("nav-section", in: view)
            let toggled = try await readPage(in: view)
            assertSection(toggled.outer, expanded: true, visible: true)
            assertSection(toggled.nested, expanded: true, visible: true)
            assertSection(toggled.open, expanded: false, visible: false)
            assertSection(toggled.table, expanded: true, visible: true)
            assertSection(toggled.captionlessTable, expanded: true, visible: true)
            assertSection(toggled.appropedia, expanded: true, visible: true)
            assertSection(toggled.navFrame, expanded: true, visible: true)
            XCTAssertTrue(toggled.captionVisible)
            XCTAssertTrue(toggled.titleRowVisible)

            try await clickSection("table-section", in: view)
            try await clickSection("nested", in: view)
            try await clickSection("outer", in: view)
            _ = try await view.evaluateJavaScript("document.getElementById('jump-nested').click()")
            let revealed = try await waitForFragment(in: view)
            assertSection(revealed.outer, expanded: true, visible: true)
            assertSection(revealed.nested, expanded: true, visible: true)
            XCTAssertEqual(view.url?.fragment, "nested-target")

            _ = try await view.evaluateJavaScript("document.getElementById('native-toggle').click()")
            _ = try await view.evaluateJavaScript("document.getElementById('inline-script').click()")
            let final = try await readPage(in: view)
            assertSection(final.table, expanded: false, visible: false)
            XCTAssertTrue(final.captionVisible)
            XCTAssertTrue(final.nativeDetailsOpen)
            XCTAssertEqual(final.sentinel, "Unchanged")
        }
    }

    @MainActor
    func testPublishedWikipediaSectionOpensInReader() async throws {
        let fixture = URL.documentsDirectory.appendingPathComponent("wikipedia_en-simple_all_mini_2026-09.zim")
        let article = "(Just_Like)_Starting_Over"
        let ready = "(function () { \(Self.publisherSectionLookup); return Boolean(button); })()"
        try await withReader(fixture, articlePath: article, ready: ready) { view in
            XCTAssertEqual(view.url.flatMap { ArchiveWebAddress.path(in: $0) }, article)
            let initial = try await publisherSection(in: view)
            XCTAssertEqual(initial.expanded, "false")
            XCTAssertFalse(initial.bodyVisible)
            XCTAssertTrue(initial.headingVisible)
            XCTAssertFalse(initial.heading.isEmpty)

            _ = try await view.callAsyncJavaScript(
                Self.publisherSectionLookup + "\nbutton.click();",
                arguments: [:], in: nil, contentWorld: .defaultClient
            )
            let opened = try await publisherSection(in: view)
            XCTAssertEqual(opened.expanded, "true")
            XCTAssertTrue(opened.bodyVisible)
            XCTAssertTrue(opened.headingVisible)
            XCTAssertEqual(opened.heading, initial.heading)
        }
    }

    private static let publisherSectionLookup = """
        const root = Array.from(document.querySelectorAll('.hidden-begin.mw-collapsible')).find(
            candidate => candidate.querySelector(':scope > .hidden-title') &&
                candidate.querySelector(':scope > .hidden-content')
        );
        const heading = root?.querySelector(':scope > .hidden-title');
        const body = root?.querySelector(':scope > .hidden-content');
        const button = root?.querySelector('[data-tfk-collapse-toggle]');
        """

    @MainActor
    private func publisherSection(in view: WKWebView) async throws -> PublisherSection {
        let value = try await view.evaluateJavaScript("""
            (() => {
                \(Self.publisherSectionLookup)
                function rendered(element) {
                    return element.getBoundingClientRect().height > 0 && getComputedStyle(element).visibility === 'visible';
                }
                return JSON.stringify({
                    expanded: button.getAttribute('aria-expanded'),
                    bodyVisible: rendered(body),
                    headingVisible: rendered(heading),
                    heading: heading.textContent.trim()
                });
            })()
            """)
        let json = try XCTUnwrap(value as? String)
        return try JSONDecoder().decode(PublisherSection.self, from: Data(json.utf8))
    }

    @MainActor
    private func withReader(_ fixture: URL, articlePath: String? = nil, ready: String,
                            verify: (WKWebView) async throws -> Void) async throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: fixture.path),
                          "Stage \(fixture.lastPathComponent) in the dedicated simulator’s Documents.")
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = InstalledLibrary(directory: directory.appendingPathComponent("Library"))
        let archive = try await library.importArchive(from: fixture)
        let shelf = ReadingShelf(file: directory.appendingPathComponent("reading.json"))
        let host = UIHostingController(rootView: NavigationStack {
            ArchiveReaderView(library: library, archive: archive, articlePath: articlePath)
        }.environmentObject(shelf))

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKey()
        }

        let view = try await loadedReader(in: host, ready: ready)
        XCTAssertFalse(view.configuration.defaultWebpagePreferences.allowsContentJavaScript)
        try await verify(view)
    }

    @MainActor
    private func waitForFragment(in view: WKWebView) async throws -> Page {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        var page = try await readPage(in: view)
        while clock.now < deadline, view.url?.fragment != "nested-target" || !page.nested.bodyVisible {
            try await Task.sleep(for: .milliseconds(100))
            page = try await readPage(in: view)
        }
        return page
    }

    private func assertSection(_ section: Section, expanded: Bool, visible: Bool,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(section.expanded, String(expanded), file: file, line: line)
        XCTAssertEqual(section.bodyVisible, visible, file: file, line: line)
    }

    @MainActor
    private func loadedReader(in host: UIViewController, ready: String) async throws -> WKWebView {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(15)
        while clock.now < deadline {
            if let view = findWebView(in: host.view), view.url?.scheme == "zim", !view.isLoading {
                if try await view.evaluateJavaScript(ready) as? Bool == true { return view }
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        return try XCTUnwrap(nil as WKWebView?, "The offline reader should render its section controls.")
    }

    @MainActor
    private func clickSection(_ id: String, in view: WKWebView) async throws {
        _ = try await view.callAsyncJavaScript("""
            const root = document.getElementById(sectionID);
            const button = Array.from(root.querySelectorAll('[data-tfk-collapse-toggle]')).find(
                candidate => candidate.closest('.mw-collapsible, .NavFrame') === root
            );
            button.click();
            """, arguments: ["sectionID": id], in: nil, contentWorld: .defaultClient)
    }

    @MainActor
    private func readPage(in view: WKWebView) async throws -> Page {
        let value = try await view.evaluateJavaScript("""
            (() => {
                function rendered(element) {
                    return element.getBoundingClientRect().height > 0 && getComputedStyle(element).visibility === 'visible';
                }
                function visible(id) {
                    const element = document.getElementById(id);
                    return element instanceof HTMLTableSectionElement
                        ? Array.from(element.rows).some(rendered) : rendered(element);
                }
                function state(id, body) {
                    const root = document.getElementById(id);
                    const button = Array.from(root.querySelectorAll('[data-tfk-collapse-toggle]')).find(
                        candidate => candidate.closest('.mw-collapsible, .NavFrame') === root
                    );
                    return {
                        expanded: button?.getAttribute('aria-expanded') ?? null,
                        tag: button?.tagName ?? null,
                        name: button?.getAttribute('aria-label') ?? button?.textContent ?? null,
                        bodyVisible: visible(body)
                    };
                }
                return JSON.stringify({
                    outer: state('outer', 'outer-body'),
                    nested: state('nested', 'nested-body'),
                    open: state('open-section', 'open-body'),
                    table: state('table-section', 'table-body'),
                    captionlessTable: state('app-table', 'app-table-body'),
                    appropedia: state('app-section', 'app-body'),
                    navFrame: state('nav-section', 'nav-body'),
                    captionVisible: visible('table-heading'),
                    titleRowVisible: visible('app-table-heading'),
                    nativeDetailsOpen: document.getElementById('native-section').open,
                    sentinel: document.getElementById('script-sentinel').textContent
                });
            })()
            """)
        let json = try XCTUnwrap(value as? String)
        return try JSONDecoder().decode(Page.self, from: Data(json.utf8))
    }

    @MainActor
    private func findWebView(in view: UIView) -> WKWebView? {
        if let webView = view as? WKWebView { return webView }
        return view.subviews.lazy.compactMap { self.findWebView(in: $0) }.first
    }
}
