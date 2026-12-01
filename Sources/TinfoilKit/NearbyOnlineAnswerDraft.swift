import Foundation

/// Prepares only saved provider answers for which the original numbered publisher references can be preserved.
struct NearbyOnlineAnswerDraft: Sendable {
    struct Source: Sendable {
        let citation: NearbySharedText.Citation
        let publisherText: String?
    }

    enum DraftError: LocalizedError {
        case referencesChanged, unavailableExcerpt, invalidExcerpt, invalidContent

        var errorDescription: String? {
            switch self {
            case .referencesChanged: "Keep the original numbered references in the edited answer."
            case .unavailableExcerpt: "Choose excerpts only from the saved publisher text."
            case .invalidExcerpt: "Keep each excerpt as a continuous selection from the saved publisher text."
            case .invalidContent: "The selected text is empty, too long, or contains an unsupported link."
            }
        }
    }

    let provider: NearbySharedText.Provider
    let question: String
    let answer: String
    let date: Date
    let citations: [Source]

    init?(_ entry: OnlineAskSavedAnswer) {
        switch entry.provider {
        case .gpt: provider = .gpt
        case .claude: provider = .claude
        case .gemini: return nil
        }
        guard entry.answer.utf8.count <= NearbySharedText.maximumBytes,
              let rendered = try? AttributedString(markdown: entry.answer, options: .init(
                interpretedSyntax: .inlineOnlyPreservingWhitespace, appliesSourcePositionAttributes: true
              )), let draft = Self.prepare(rendered, from: entry) else { return nil }
        question = entry.question
        answer = draft.answer
        date = entry.savedAt
        citations = draft.sources
        guard (try? payload(question: nil, answer: answer)) != nil else { return nil }
    }

    func payload(question: String?, answer: String, excerpts: [Int: String] = [:]) throws -> NearbySharedText {
        guard NearbySharedText.onlineReferenceNumbers(in: answer) == Set(citations.map(\.citation.number)) else {
            throw DraftError.referencesChanged
        }
        let availableExcerpts = Dictionary(uniqueKeysWithValues: citations.compactMap { source in
            source.publisherText.map { (source.citation.number, $0) }
        })
        var chosen: [Int: String] = [:]
        for (number, edited) in excerpts {
            guard let captured = availableExcerpts[number] else { throw DraftError.unavailableExcerpt }
            let selection = edited.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !selection.isEmpty, captured.range(of: selection, options: .literal) != nil else {
                throw DraftError.invalidExcerpt
            }
            chosen[number] = selection
        }
        let selected = citations.map { source in
            let citation = source.citation
            return NearbySharedText.Citation(number: citation.number, title: citation.title, origin: citation.origin,
                                             excerpt: chosen[citation.number], url: citation.url)
        }
        guard let text = NearbySharedText(kind: .onlineAnswer, title: "Shared \(provider.title) answer", date: date,
                                          question: question, answer: answer, citations: selected, provider: provider) else {
            throw DraftError.invalidContent
        }
        _ = try text.encoded()
        return text
    }

    private static func prepare(_ rendered: AttributedString, from entry: OnlineAskSavedAnswer)
        -> (answer: String, sources: [Source])? {
        var answer = ""
        var sources: [Int: Source] = [:]
        var sourceURLs: Set<URL> = []
        for run in rendered.runs {
            let label = String(rendered[run.range].characters)
            guard let link = run.link, let number = Int(label.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                // Only the verified app-generated links may introduce numbered anchors.
                guard !label.contains("["), !label.contains("]") else { return nil }
                answer += label
                continue
            }
            guard label == String(number), (1...64).contains(number), entry.sources.indices.contains(number - 1),
                  let position = run.markdownSourcePosition,
                  let range = Range<String.Index>(position, in: entry.answer), entry.answer[range] == label else { return nil }
            let source = entry.sources[number - 1]
            let original = source.citation.url
            guard link.absoluteString == original.absoluteString,
                  entry.answer[..<range.lowerBound].hasSuffix(" ["),
                  entry.answer[range.upperBound...].hasPrefix("](<\(original.absoluteString)>)") else { return nil }
            answer += "[\(number)]"
            if sources[number] == nil {
                guard let publisher = NearbySharedText.canonicalOnlinePublisherURL(original), let host = publisher.host,
                      sourceURLs.insert(publisher).inserted,
                      entry.sources.lazy.filter({ $0.citation.url == original }).prefix(2).count == 1 else { return nil }
                let title = source.citation.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let attributedTitle = title.isEmpty || NearbySharedText.containsURLSyntax(title) ? host : title
                let citation = NearbySharedText.Citation(number: number, title: attributedTitle, origin: host, url: publisher)
                sources[number] = Source(citation: citation, publisherText: publisherExcerpt(source, attributedTo: publisher))
            }
        }
        return (answer.trimmingCharacters(in: .whitespacesAndNewlines), sources.values.sorted {
            $0.citation.number < $1.citation.number
        })
    }

    private static func publisherExcerpt(_ source: OnlineAskSavedSource, attributedTo url: URL) -> String? {
        guard let text = source.text, source.resolvedURL == nil ||
                source.resolvedURL.flatMap(NearbySharedText.canonicalOnlinePublisherURL) == url else {
            return nil
        }
        var excerpt = ""
        var size = 0
        for scalar in text.unicodeScalars {
            size += scalar.utf8.count
            if size > 2 * 1_024 { break }
            excerpt.unicodeScalars.append(scalar)
        }
        let trimmed = excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
