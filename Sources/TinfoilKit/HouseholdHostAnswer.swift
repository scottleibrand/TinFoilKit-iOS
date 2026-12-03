import Foundation

struct HouseholdHostAnswer: Sendable {
    static let marker = "x-tinfoil-host-answer"
    static let maximumBodyBytes = 2_048

    struct Question: Decodable {
        let question: String

        static func parse(_ data: Data) -> String? {
            guard data.count <= maximumBodyBytes,
                  let request = try? JSONDecoder().decode(Self.self, from: data),
                  request.question.unicodeScalars.count <= 240,
                  request.question.unicodeScalars.allSatisfy({ $0.properties.generalCategory != .control })
            else { return nil }
            let question = request.question.trimmingCharacters(in: .whitespacesAndNewlines)
            return question.isEmpty ? nil : question
        }
    }

    struct Citation: Encodable, Sendable {
        let number: Int
        let title: String
        var anchor: String?
        var bookPath: String?
        var bookID: String?
    }

    struct Passage: Sendable {
        enum Location: Sendable {
            case anchor(String)
            case bookPage(String, bookID: String = "weather")
        }

        let title: String
        let excerpt: String
        let location: Location
        let score: Int
    }

    struct Reply: Encodable, Sendable {
        var answer: String?
        var citations: [Citation]?
        var message: String?
    }

    let references: [HouseholdSharePublicReference]
    var books: [HouseholdShareBook] = []
    let generate: @MainActor @Sendable (String, [(title: String, excerpt: String)]) async throws -> String?

    func respond(to question: String) async -> Reply {
        let terms = Self.words(question).subtracting(Self.filler)
        guard !terms.isEmpty else { return Reply(message: "Enter a few words about the topic.") }
        let excerpts = references.flatMap { reference in
            reference.paragraphs.compactMap { paragraph, anchor -> Passage? in
                guard let anchor else { return nil }
                let excerpt = String(paragraph.prefix(500))
                let count = terms.intersection(Self.words(excerpt)).count
                guard count >= min(terms.count, 2) else { return nil }
                let titleCount = terms.intersection(Self.words(reference.title)).count
                return Passage(title: reference.title, excerpt: excerpt, location: .anchor(anchor),
                               score: count * 2 + titleCount * 2)
            }
        }
        let bookPassages = books.flatMap { $0.answerPassages(terms) }
        let passages = (excerpts + bookPassages).sorted { $0.score > $1.score }.prefix(6)
        guard !passages.isEmpty else { return Reply(message: "No matching passages in the shared references.") }
        do {
            guard let answer = try await generate(question, passages.map { ($0.title, $0.excerpt) }),
                  answer.utf8.count <= 8_192, AnswerCitations.isComplete(answer, sourceCount: passages.count)
            else { return Reply(message: "The shared passages did not support an answer.") }
            let indices = AnswerCitations.indices(in: answer, sourceCount: passages.count)
            let citations = indices.map { index in
                let passage = passages[index]
                switch passage.location {
                case .anchor(let anchor):
                    return Citation(number: index + 1, title: passage.title, anchor: anchor)
                case .bookPage(let path, let bookID):
                    return Citation(number: index + 1, title: passage.title, bookPath: path, bookID: bookID)
                }
            }
            return Reply(answer: answer, citations: citations)
        } catch {
            return Reply(message: "The host phone could not finish an offline answer.")
        }
    }

    static func words(_ text: String) -> Set<String> {
        Set(text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }

    private static let filler = Set(
        "a an and are as at be by can could did do does for from had has have how i if in is it me my of on or our please should tell that the their this to was we were what when where which who why will with would you your"
            .split(separator: " ").map(String.init)
    )
}
