import Foundation

enum PortableKitGuides {
    struct Entry {
        let title: String
        let edition: String
        let location: String
        let byteCount: Int64
        let attribution: String
        let terms: String
    }

    struct Document {
        let filename: String
        let data: Data
    }

    private static let steps = [
        "Open Tinfoil Kit on the receiving device.",
        "In Library, open Offline readiness, then Set up offline.",
        "Tap Install offline kit from Files, then Choose folder. Select this whole kit folder.",
        "Choose the editions you need and tap Install selected content.",
        "Before relying on the kit offline, wait for installation to finish and check that the books and maps you need open."
    ]

    static func make(books: [Entry], regions: [Entry]) -> [Document] {
        let sections = [("Books", books), ("Regional maps", regions)].compactMap { heading, entries in
            entries.isEmpty ? nil : (heading, entries.sorted { $0.location < $1.location })
        }
        let overview = sections.map { heading, entries in
            let rows = entries.map {
                "<li>\(html($0.title)) <span class=\"edition\">\(html($0.edition))</span></li>"
            }
            return "<h3>\(heading)</h3><ul>\(rows.joined())</ul>"
        }
        let instructions = steps.map { "<li>\(html($0))</li>" }.joined()
        let card = """
        <!doctype html>
        <html lang="en">
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>Start here · Tinfoil Kit Offline Kit</title>
        <style>
          body { max-width: 44rem; margin: 2rem auto; padding: 0 1rem; line-height: 1.5; font-family: system-ui, sans-serif; }
          li { margin-block: .25rem; overflow-wrap: anywhere; }
          h2, h3 { break-after: avoid; }
          .edition { font-size: .9em; }
          @media print { body { max-width: none; margin: 0; padding: 0; } li { break-inside: avoid; } }
        </style>
        <main>
        <h1>Tinfoil Kit Offline Kit</h1>
        <h2>Install on another device</h2>
        <ol>\(instructions)</ol>
        <h2>In this kit</h2>
        \(overview.joined(separator: "\n"))
        <p>INVENTORY.txt lists the files, sizes, and publisher notices.</p>
        </main>
        </html>
        """
        let inventory = sections.map { heading, entries in
            let rows = entries.map { entry in
                """
                \(singleLine(entry.title))
                  Edition   \(singleLine(entry.edition))
                  Location  \(singleLine(entry.location))
                  Size      \(entry.byteCount) bytes
                  Source    \(singleLine(entry.attribution))
                  Terms     \(singleLine(entry.terms))
                """
            }
            return "\(heading)\n\n\(rows.joined(separator: "\n\n"))"
        }
        let numberedSteps = steps.enumerated().map { "\($0.offset + 1). \($0.element)" }
        let text = """
        Tinfoil Kit Offline Kit

        Install on another device

        \(numberedSteps.joined(separator: "\n"))

        \(inventory.joined(separator: "\n\n"))
        """
        return [
            Document(filename: "START-HERE.html", data: Data(card.utf8)),
            Document(filename: "INVENTORY.txt", data: Data((text + "\n").utf8))
        ]
    }

    private static func singleLine(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func html(_ value: String) -> String {
        singleLine(value)
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}
