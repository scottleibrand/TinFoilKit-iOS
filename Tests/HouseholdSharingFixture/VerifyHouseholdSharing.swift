import Foundation

@main
enum VerifyHouseholdSharing {
    @MainActor static func main() async throws {
        let home = HouseholdPlace(name: "Home <north>", note: "Private waypoint note", latitude: 47.6, longitude: -122.3)
        let pin = HouseholdPlace(name: "Café & pier\u{1}", latitude: 0.0000001, longitude: 180)
        let directions = [
            HouseholdShareDirections(pinID: pin.id, modeTitle: "Walking", region: "Fixture <region>", edition: "2026-11",
                                     steps: ["Turn onto A & B", "Arrive at the pier"]),
            HouseholdShareDirections(pinID: UUID(), modeTitle: "Driving", region: "Unshared Region", edition: "2026-11",
                                     steps: ["Unshared route"])
        ]
        let page = HouseholdSharePage(snapshot: HouseholdSnapshot(notes: "Meet by A & B\n<gate>", home: home, pins: [pin]),
                                      directions: directions)
        let withoutHome = HouseholdSharePage(snapshot: HouseholdSnapshot(pins: [pin]), directions: directions)
        precondition(!String(decoding: withoutHome.body, as: UTF8.self).contains("Turn onto"))
        let publicReferences = try verifyPublicReferences()
        try verifyPublicWebReferences()
        let publicPage = HouseholdSharePage(snapshot: HouseholdSnapshot(), publicReferences: publicReferences,
                                            acceptsNotes: true, acceptsPins: true)
        let loopback = HouseholdShareAddress(interface: "lo0", host: "127.0.0.1", address: 0x7f000001, mask: UInt32.max)

        let (events, emitter) = AsyncStream<HouseholdShareServer.Event>.makeStream()
        let server = try HouseholdShareServer(address: loopback, page: page, lifetime: 6) { event in
            emitter.yield(event)
        }
        var iterator = events.makeAsyncIterator()
        server.start()

        let event = await iterator.next()
        guard case let .listening(link) = event else {
            fatalError("Listener did not start: \(String(describing: event))")
        }
        defer { server.stop() }
        let browser = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
        let outsider = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
        defer {
            browser.invalidateAndCancel()
            outsider.invalidateAndCancel()
        }

        let unshared = link.deletingLastPathComponent().appendingPathComponent("different-link")
        let (invalidBody, invalidResponse) = try await outsider.data(from: unshared)
        precondition((invalidResponse as? HTTPURLResponse)?.statusCode == 404)
        precondition(!String(decoding: invalidBody, as: UTF8.self).contains("Meet"))
        try await assertDenied(outsider, at: link)
        try await assertDenied(outsider, at: downloadURL(link))
        server.invite(name: "First visitor")
        let visitor = await nextInvitation(&iterator, named: "First visitor")
        let invitation = requiredInvitation(visitor)
        var crossOriginJoin = inviteRequest(at: invitation)
        crossOriginJoin.setValue("https://outside.example", forHTTPHeaderField: "Origin")
        let (_, crossOriginJoinResponse) = try await outsider.data(for: crossOriginJoin)
        precondition((crossOriginJoinResponse as? HTTPURLResponse)?.statusCode == 404)
        let cookie = try await redeem(invitation, in: browser, at: link)
        let roster = await nextRoster(&iterator)
        precondition(roster.contains { $0.id == visitor.id && $0.invitation == nil })
        try await assertDenied(outsider, at: invitation)
        let (_, replay) = try await outsider.data(for: inviteRequest(at: invitation))
        precondition((replay as? HTTPURLResponse)?.statusCode == 404)
        var malformedAuth = URLRequest(url: link)
        let cookieName = String(cookie.split(separator: "=", maxSplits: 1)[0])
        malformedAuth.setValue("\(cookie); \(cookieName)=invalid", forHTTPHeaderField: "Cookie")
        let (_, malformedAuthResponse) = try await outsider.data(for: malformedAuth)
        precondition((malformedAuthResponse as? HTTPURLResponse)?.statusCode == 404)

        let mutation = noteRequest("note=Being+safe", at: link)
        let (_, mutationResponse) = try await browser.data(for: mutation)
        precondition((mutationResponse as? HTTPURLResponse)?.statusCode == 404)
        let (_, disabledPin) = try await browser.data(for: pinRequest(at: link))
        precondition((disabledPin as? HTTPURLResponse)?.statusCode == 404)
        let (_, disabledAnswer) = try await browser.data(for: answerRequest(at: link))
        precondition((disabledAnswer as? HTTPURLResponse)?.statusCode == 404)
        try await assertDenied(browser, at: link.appending(queryItems: [.init(name: "book", value: "index.html")]))

        let (body, response) = try await browser.data(from: link)
        let received = String(decoding: body, as: UTF8.self)
        let http = response as? HTTPURLResponse
        precondition(http?.statusCode == 200)
        precondition(received.contains("Meet by A &amp; B\n&lt;gate&gt;"))
        precondition(received.contains("Home &lt;north&gt;"))
        precondition(received.contains("Download shared locations (.gpx)"))
        precondition(received.contains("Walking directions from Home") && received.contains("Turn onto A &amp; B"))
        precondition(received.contains("Fixture &lt;region&gt; · 2026-11"))
        precondition(received.contains("© OpenStreetMap contributors · ODbL 1.0"))
        precondition(!received.contains("Unshared route") && !received.contains("Driving directions from Home"))
        precondition(!received.contains("Household check-in worksheet"))
        precondition(!received.contains("Neighborhood status log"))
        precondition(http?.value(forHTTPHeaderField: "Cache-Control") == "no-store")
        precondition(http?.value(forHTTPHeaderField: "Referrer-Policy") == "same-origin")
        let policy = http?.value(forHTTPHeaderField: "Content-Security-Policy")
        precondition(policy == page.contentSecurityPolicy)
        precondition(policy?.contains("default-src 'none'") == true)
        precondition(policy?.contains("script-src 'nonce-") == true)
        precondition(received.contains("Find in shared information"))
        precondition(!received.contains("Ask shared public references"))
        precondition(received.contains("<script nonce="))
        let waypoints = downloadURL(link)
        let (gpx, gpxResponse) = try await browser.data(from: waypoints)
        let gpxHTTP = gpxResponse as? HTTPURLResponse
        precondition(gpxHTTP?.statusCode == 200)
        precondition(gpxHTTP?.value(forHTTPHeaderField: "Content-Type") == "application/gpx+xml")
        precondition(gpxHTTP?.value(forHTTPHeaderField: "Content-Disposition") == "attachment; filename=\"household-waypoints.gpx\"")
        precondition(gpxHTTP?.value(forHTTPHeaderField: "Cache-Control") == "no-store")
        let xml = String(decoding: gpx, as: UTF8.self)
        precondition(xml.contains("<wpt lat=\"47.60000000\" lon=\"-122.30000000\"><name>Home &lt;north&gt;</name></wpt>"))
        precondition(xml.contains("<wpt lat=\"0.00000010\" lon=\"-180.00000000\"><name>Café &amp; pier</name></wpt>"))
        precondition(!xml.contains("Private waypoint note") && !xml.contains("Meet by") && !xml.contains("\u{1}"))
        precondition(XMLParser(data: gpx).parse())
        var headerRequest = URLRequest(url: waypoints)
        headerRequest.httpMethod = "HEAD"
        let (headBody, headResponse) = try await browser.data(for: headerRequest)
        precondition(headBody.isEmpty && (headResponse as? HTTPURLResponse)?.statusCode == 200)
        try await assertDenied(outsider, at: waypoints)
        server.revokeGuest(visitor.id)
        let remaining = await nextRoster(&iterator)
        precondition(remaining.isEmpty)
        try await assertDenied(browser, at: waypoints)
        try await assertDenied(outsider, at: invitation)
        server.invite(name: "Expiry visitor")
        let expiryVisitor = await nextInvitation(&iterator, named: "Expiry visitor")
        _ = try await redeem(requiredInvitation(expiryVisitor), in: browser, at: link)
        _ = await nextRoster(&iterator)
        let (newGPX, newGPXResponse) = try await browser.data(from: waypoints)
        precondition((newGPXResponse as? HTTPURLResponse)?.statusCode == 200 && newGPX == gpx)

        guard case .expired = await iterator.next() else { fatalError("Unconfirmed expiry") }
        do {
            let (_, response) = try await browser.data(from: waypoints)
            precondition((response as? HTTPURLResponse)?.statusCode == 404, "An expired session still worked")
        } catch is URLError {}

        let (newEvents, newEmitter) = AsyncStream<HouseholdShareServer.Event>.makeStream()
        let stoppable = try HouseholdShareServer(address: loopback, page: publicPage, lifetime: 60) { event in
            newEmitter.yield(event)
        }
        var newIterator = newEvents.makeAsyncIterator()
        stoppable.start()
        guard case let .listening(newLink) = await newIterator.next() else { fatalError("Could not restart sharing") }
        try await assertDenied(browser, at: newLink)
        let guestA = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
        let guestB = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
        defer {
            guestA.invalidateAndCancel()
            guestB.invalidateAndCancel()
            stoppable.stop()
        }
        stoppable.invite(name: "Alice")
        let alice = await nextInvitation(&newIterator, named: "Alice")
        let aliceLink = requiredInvitation(alice)
        let aliceCookie = try await redeem(aliceLink, in: guestA, at: newLink)
        _ = await nextRoster(&newIterator)
        stoppable.invite(name: "Bob")
        let bob = await nextInvitation(&newIterator, named: "Bob")
        let bobLink = requiredInvitation(bob)
        let bobCookie = try await redeem(bobLink, in: guestB, at: newLink)
        let joinedGuests = await nextRoster(&newIterator)
        precondition(Set(joinedGuests.map(\.id)) == [alice.id, bob.id])
        precondition(joinedGuests.allSatisfy { $0.invitation == nil })
        precondition(aliceCookie != bobCookie)
        let (publicBody, activeResponse) = try await guestA.data(from: newLink)
        let (bobBody, bobResponse) = try await guestB.data(from: newLink)
        precondition((bobResponse as? HTTPURLResponse)?.statusCode == 200 && bobBody == publicBody)
        precondition((activeResponse as? HTTPURLResponse)?.statusCode == 200)
        let publicHTML = String(decoding: publicBody, as: UTF8.self)
        precondition(publicHTML.contains("<h2>Household check-in worksheet</h2>"))
        precondition(publicHTML.contains("<h2>Neighborhood status log</h2>"))
        precondition(publicHTML.contains("out-of-area contact"))
        precondition(publicHTML.contains("Correction to earlier entry and correction time"))
        precondition(publicHTML.contains("Suggest a map pin"))
        precondition(!publicHTML.contains("<h2>Notes</h2>") && !publicHTML.contains("<h2>Home</h2>"))
        precondition(!publicHTML.contains("Download shared locations (.gpx)"))
        let (_, disabledDownload) = try await guestA.data(from: downloadURL(newLink))
        precondition((disabledDownload as? HTTPURLResponse)?.statusCode == 404)

        let unmarked = noteRequest("note=Unmarked", at: newLink, marked: false)
        let (_, unmarkedResponse) = try await guestA.data(for: unmarked)
        precondition((unmarkedResponse as? HTTPURLResponse)?.statusCode == 404)
        let malformed = noteRequest("note=one&note=two", at: newLink)
        let (_, malformedResponse) = try await guestA.data(for: malformed)
        precondition((malformedResponse as? HTTPURLResponse)?.statusCode == 400)

        let submission = noteRequest("note=At+the+library", at: newLink)
        let (_, acceptedResponse) = try await guestA.data(for: submission)
        precondition((acceptedResponse as? HTTPURLResponse)?.statusCode == 202)
        guard case let .proposal(noteGuestID, .note(note)) = await newIterator.next(), noteGuestID == alice.id, note == "At the library" else {
            fatalError("No note reached the host")
        }
        let (_, busyResponse) = try await guestA.data(for: submission)
        precondition((busyResponse as? HTTPURLResponse)?.statusCode == 409)

        let homeFile = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: homeFile) }
        let store = HouseholdStore(file: homeFile.appendingPathComponent("household.json"))
        try store.saveNotes("Host notes edited since sharing began")
        try store.appendGuestNote(note)
        precondition(store.snapshot.notes == "Host notes edited since sharing began\n\nGuest note\nAt the library")
        let (_, pinWhileReviewing) = try await guestA.data(for: pinRequest(at: newLink))
        precondition((pinWhileReviewing as? HTTPURLResponse)?.statusCode == 409)
        stoppable.finishProposalReview(for: alice.id)
        let (_, pinAccepted) = try await guestA.data(for: pinRequest(at: newLink))
        precondition((pinAccepted as? HTTPURLResponse)?.statusCode == 202)
        guard case let .proposal(pinGuestID, .pin(pin)) = await newIterator.next(), pinGuestID == alice.id, pin.name == "Library", pin.latitude == 47.6,
              pin.longitude == -122.3 else { fatalError("No pin reached the host") }
        precondition(store.snapshot.pins.isEmpty)
        try store.savePin(pin)
        precondition(store.snapshot.pins == [pin] && store.snapshot.home == nil)
        stoppable.finishProposalReview(for: alice.id)
        let next = noteRequest("note=Second+message", at: newLink)
        let (_, nextResponse) = try await guestA.data(for: next)
        precondition((nextResponse as? HTTPURLResponse)?.statusCode == 202)
        guard case let .proposal(secondGuestID, .note("Second message")) = await newIterator.next(), secondGuestID == alice.id else {
            fatalError("The host could not receive another note")
        }

        let pending = noteRequest("note=Bob+after+Alice", at: newLink)
        let (_, blockedBob) = try await guestB.data(for: pending)
        precondition((blockedBob as? HTTPURLResponse)?.statusCode == 409)
        stoppable.revokeGuest(alice.id)
        let afterRevocation = await nextRoster(&newIterator)
        precondition(afterRevocation.map(\.id) == [bob.id])
        try await assertDenied(guestA, at: newLink)
        try await assertDenied(guestA, at: aliceLink)
        let (_, obsoleteResponse) = try await guestA.data(for: submission)
        precondition((obsoleteResponse as? HTTPURLResponse)?.statusCode == 404)
        let (stillShared, stillSharedResponse) = try await guestB.data(from: newLink)
        precondition((stillSharedResponse as? HTTPURLResponse)?.statusCode == 200 && stillShared == publicBody)
        let (_, acceptedBob) = try await guestB.data(for: pending)
        precondition((acceptedBob as? HTTPURLResponse)?.statusCode == 202)
        guard case let .proposal(finalGuestID, .note("Bob after Alice")) = await newIterator.next(), finalGuestID == bob.id else {
            fatalError("Bob cannot send a proposal after revoking Alice")
        }

        stoppable.invite(name: "Unused invitation")
        let unused = await nextInvitation(&newIterator, named: "Unused invitation")
        let unusedLink = requiredInvitation(unused)
        stoppable.removeAllGuests()
        let emptyRoster = await nextRoster(&newIterator)
        precondition(emptyRoster.isEmpty)
        try await assertDenied(guestB, at: newLink)
        let (_, unusedResponse) = try await outsider.data(for: inviteRequest(at: unusedLink))
        precondition((unusedResponse as? HTTPURLResponse)?.statusCode == 404)
        let (_, bobReplay) = try await outsider.data(for: inviteRequest(at: bobLink))
        precondition((bobReplay as? HTTPURLResponse)?.statusCode == 404)

        stoppable.stop()
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(2)
        while clock.now < deadline {
            do {
                let request = URLRequest(url: newLink, timeoutInterval: 0.5)
                _ = try await guestB.data(for: request)
                try await Task.sleep(for: .milliseconds(50))
            } catch let error as URLError where error.code == .cannotConnectToHost || error.code == .networkConnectionLost {
                print("Verified invitation redemption, independent browser access, guest revocation, GPX, proposal review, expiry, and manual stop.")
                try await verifyFamilyEditing(at: loopback)
                try await verifyHostAnswers(at: loopback)
                return
            }
        }
        fatalError("An explicitly stopped link still worked")
    }

    @MainActor private static func verifyHostAnswers(at address: HouseholdShareAddress) async throws {
        let reference = HouseholdSharePublicReference(id: "fixture-answer", title: "Fixture guide",
            text: "Guide\n\nThe radiator valve is on the left.\n\nRadiator valve is named in the credits.",
            quoteParagraphs: [1])
        let (events, emitter) = AsyncStream<HouseholdShareServer.Event>.makeStream()
        let book = HouseholdShareBook(title: "Radio <directory>", render: { path in
            switch path {
            case "index.html": Data("<h1>Radio directory</h1>".utf8)
            case "radio-fixture.html": Data("<h1>Radio fixture chapter</h1>".utf8)
            default: nil
            }
        }, search: { question in
            question == "King County 053033" ? Data("<p>King County radio result</p>".utf8) : Data()
        }, matches: { query in
            guard query == "radiator valve" else { return [] }
            return [.init(path: "radio-fixture.html", title: "Radio <fixture>", excerpt: "Radiator & valve")]
        }, answerPassages: { terms in
            guard terms.contains("radiator") else { return [] }
            return [.init(title: "Shared book page", excerpt: "The radiator valve is beside the bleeder.",
                          location: .bookPage("index.html"), score: 2)]
        })
        let starter = HouseholdShareBook(id: "offline-starter", title: "Offline Starter", render: { path in
            switch path {
            case "index.html": Data("<h1>Starter contents</h1>".utf8)
            case "starter-fixture.html": Data("<h1>Starter fixture chapter</h1>".utf8)
            default: nil
            }
        }, search: { question in
            question == "Heating supplies" ? Data("<p>Heating supplies result</p>".utf8) : Data()
        }, matches: { query in
            guard query == "radiator valve" else { return [] }
            return [.init(path: "starter-fixture.html", title: "Starter fixture", excerpt: "Label the radiator valve.")]
        }, answerPassages: { terms in
            guard terms.contains("radiator") else { return [] }
            return [.init(title: "Starter page", excerpt: "Label the radiator valve.",
                          location: .bookPage("index.html", bookID: "offline-starter"), score: 1)]
        })
        let books = [starter, book]
        let page = HouseholdSharePage(snapshot: HouseholdSnapshot(notes: "The private radiator valve location"),
                                      publicReferences: [reference], offersHostAnswers: true, books: books)
        let answer = HouseholdHostAnswer(references: [reference], books: books) { question, passages in
            precondition(question == "Where is the radiator valve?")
            precondition(passages.map(\.excerpt) == [
                "The radiator valve is on the left.", "The radiator valve is beside the bleeder.",
                "Label the radiator valve."
            ])
            try await Task.sleep(for: .seconds(6))
            return "The valve is on the left, beside the bleeder [1] [2]. Label it [3]."
        }
        let server = try HouseholdShareServer(address: address, page: page, hostAnswer: answer, books: books) {
            emitter.yield($0)
        }
        var iterator = events.makeAsyncIterator()
        server.start()
        defer { server.stop() }
        guard case let .listening(link) = await iterator.next() else { fatalError("Host answer listener failed") }
        let guest = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
        let outsider = URLSession(configuration: .ephemeral)
        defer {
            guest.invalidateAndCancel()
            outsider.invalidateAndCancel()
        }
        let request = answerRequest(at: link)
        let bookURL = link.appending(queryItems: [.init(name: "book", value: "index.html")])
        let starterURL = link.appending(queryItems: [.init(name: "book-id", value: "offline-starter"),
                                                    .init(name: "book", value: "index.html")])
        let starterSearch = link.appending(queryItems: [.init(name: "book-id", value: "offline-starter"),
                                                       .init(name: "book-search", value: "Heating supplies")])
        guard let searchURL = URL(string: "?book-search=King+County+053033", relativeTo: link)?.absoluteURL
        else { fatalError("Invalid book search URL") }
        let sharedSearch = link.appending(queryItems: [.init(name: "books-search", value: "radiator valve")])
        try await assertDenied(outsider, at: bookURL)
        try await assertDenied(outsider, at: starterURL)
        try await assertDenied(outsider, at: sharedSearch)
        let (_, denied) = try await outsider.data(for: request)
        precondition((denied as? HTTPURLResponse)?.statusCode == 404)
        server.invite(name: "Answer guest")
        let invitation = await nextInvitation(&iterator, named: "Answer guest")
        _ = try await redeem(requiredInvitation(invitation), in: guest, at: link)
        _ = await nextRoster(&iterator)
        let (home, _) = try await guest.data(from: link)
        precondition(String(decoding: home, as: UTF8.self).contains("Read Radio &lt;directory&gt;"))
        precondition(String(decoding: home, as: UTF8.self).contains("Read Offline Starter"))
        precondition(String(decoding: home, as: UTF8.self).contains("Search shared books"))
        let (bookBytes, bookResponse) = try await guest.data(from: bookURL)
        precondition(String(decoding: bookBytes, as: UTF8.self).contains("Radio directory"))
        let bookHTTP = bookResponse as? HTTPURLResponse
        precondition(bookHTTP?.statusCode == 200)
        precondition(bookHTTP?.value(forHTTPHeaderField: "Cache-Control") == "no-store")
        precondition(bookHTTP?.value(forHTTPHeaderField: "Content-Security-Policy")?
            .contains("form-action 'self'") == true)
        let (searchBytes, searchResponse) = try await guest.data(from: searchURL)
        precondition((searchResponse as? HTTPURLResponse)?.statusCode == 200)
        precondition(String(decoding: searchBytes, as: UTF8.self).contains("King County radio result"))
        let (starterBytes, starterResponse) = try await guest.data(from: starterURL)
        precondition((starterResponse as? HTTPURLResponse)?.statusCode == 200)
        precondition(String(decoding: starterBytes, as: UTF8.self).contains("Starter contents"))
        let (starterMatches, starterSearchResponse) = try await guest.data(from: starterSearch)
        precondition((starterSearchResponse as? HTTPURLResponse)?.statusCode == 200)
        precondition(String(decoding: starterMatches, as: UTF8.self).contains("Heating supplies result"))
        try await verifySharedBookSearch(guest, at: link, search: sharedSearch)
        try await assertDenied(guest, at: link.appending(queryItems: [
            .init(name: "book-id", value: "offline-starter"), .init(name: "book", value: "../index.html")
        ]))
        try await assertDenied(guest, at: link.appending(queryItems: [.init(name: "book", value: "../index.html")]))
        var crossOrigin = request
        crossOrigin.setValue("https://outside.example", forHTTPHeaderField: "Origin")
        let (_, crossOriginResponse) = try await guest.data(for: crossOrigin)
        precondition((crossOriginResponse as? HTTPURLResponse)?.statusCode == 404)
        let (data, response) = try await guest.data(for: request)
        let http = response as? HTTPURLResponse
        precondition(http?.statusCode == 200 && http?.value(forHTTPHeaderField: "Cache-Control") == "no-store")
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let citations = json?["citations"] as? [[String: Any]]
        precondition(json?["answer"] as? String == "The valve is on the left, beside the bleeder [1] [2]. Label it [3].")
        precondition(citations?.first?["anchor"] as? String == "reference-fixture-answer-1")
        precondition(citations?.dropFirst().first?["bookID"] as? String == "weather")
        precondition(citations?.last?["bookID"] as? String == "offline-starter")
        precondition(citations?.last?["bookPath"] as? String == "index.html")
        precondition(citations?.last?["anchor"] == nil)
        let (_, limited) = try await guest.data(for: request)
        precondition((limited as? HTTPURLResponse)?.statusCode == 429)
        server.revokeGuest(invitation.id)
        _ = await nextRoster(&iterator)
        let (_, revoked) = try await guest.data(for: request)
        precondition((revoked as? HTTPURLResponse)?.statusCode == 404)
        try await assertDenied(guest, at: bookURL)
        try await assertDenied(guest, at: searchURL)
        try await assertDenied(guest, at: starterURL)
        try await assertDenied(guest, at: starterSearch)
        try await assertDenied(guest, at: sharedSearch)
        print("Verified authenticated book reading, search decoding, restrictive page policy, and revocation.")
        print("Verified opted-in host answers, public passage scope, cited response, cooldown, and guest revocation.")
    }

    private static func verifySharedBookSearch(_ browser: URLSession, at link: URL, search: URL) async throws {
        let (bytes, response) = try await browser.data(from: search)
        let http = response as? HTTPURLResponse
        let html = String(decoding: bytes, as: UTF8.self)
        precondition(http?.statusCode == 200 && http?.value(forHTTPHeaderField: "Cache-Control") == "no-store")
        precondition(http?.value(forHTTPHeaderField: "Content-Security-Policy")?.contains("form-action 'self'") == true)
        precondition(html.contains("Radio &lt;directory&gt;") && html.contains("Offline Starter"))
        precondition(html.contains("Radio &lt;fixture&gt;") && html.contains("Radiator &amp; valve"))
        precondition(html.contains("Starter fixture") && html.contains("Label the radiator valve."))
        precondition(!html.contains("The private radiator valve location") && !html.contains("Fixture guide"))

        let pages = [
            ("/household?book=radio-fixture.html", "Radio fixture chapter"),
            ("/household?book-id=offline-starter&book=starter-fixture.html", "Starter fixture chapter")
        ]
        for (path, title) in pages {
            precondition(html.contains("href=\"\(path.replacingOccurrences(of: "&", with: "&amp;"))\""))
            guard let url = URL(string: path, relativeTo: link)?.absoluteURL else { fatalError("Invalid result URL") }
            let (page, result) = try await browser.data(from: url)
            precondition((result as? HTTPURLResponse)?.statusCode == 200)
            precondition(String(decoding: page, as: UTF8.self).contains(title))
        }

        let emptySearch = link.appending(queryItems: [.init(name: "books-search", value: "unavailable phrase")])
        let (emptyBytes, emptyResponse) = try await browser.data(from: emptySearch)
        precondition((emptyResponse as? HTTPURLResponse)?.statusCode == 200)
        let empty = String(decoding: emptyBytes, as: UTF8.self)
        precondition(empty.localizedCaseInsensitiveContains("no matching"))
        precondition(!empty.contains("radio-fixture.html") && !empty.contains("starter-fixture.html"))

        for query in ["?books-search=%FF", "?books-search=radiator%0Avalve", "?books-search=radiator&book=index.html",
                      "?books-search=" + String(repeating: "a", count: 481)] {
            guard let url = URL(string: query, relativeTo: link)?.absoluteURL else { fatalError("Invalid test URL") }
            try await assertDenied(browser, at: url)
        }
    }

    private static func answerRequest(at url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.httpBody = Data(#"{"question":"Where is the radiator valve?"}"#.utf8)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "X-Tinfoil-Host-Answer")
        return request
    }

    @MainActor private static func verifyFamilyEditing(at address: HouseholdShareAddress) async throws {
        let files = FileManager.default
        let output = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: output, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: output) }
        let sharedPin = HouseholdPlace(name: "Shared meeting place", latitude: 47, longitude: -122)
        let privatePin = HouseholdPlace(name: "Private fuel cache", latitude: 48, longitude: -123)
        let home = HouseholdPlace(name: "Private home", latitude: 49, longitude: -124)
        let storeFile = output.appendingPathComponent("family-editing.json")
        let store = HouseholdStore(file: storeFile)
        try store.restore(HouseholdSnapshot(notes: "Original note", home: home, pins: [sharedPin, privatePin]))
        let shared = HouseholdSnapshot(notes: "Original note", pins: [sharedPin])
        let editor = HouseholdFamilyEditing(store: store, snapshot: shared, includesNotes: true,
                                            includesPins: true, enabled: false)
        let policy = EditingPolicy(editor)
        let (events, emitter) = AsyncStream<HouseholdShareServer.Event>.makeStream()
        let server = try HouseholdShareServer(address: address, page: HouseholdSharePage(snapshot: shared), lifetime: 60,
                                             familyEditing: .init(page: {
            let (snapshot, form) = policy.editor.view()
            return HouseholdSharePage(snapshot: snapshot, familyForm: form)
        }, apply: { policy.editor.apply($0) })) { emitter.yield($0) }
        let aliceBrowser = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
        let bobBrowser = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
        let outsider = URLSession(configuration: .ephemeral)
        defer {
            server.stop()
            aliceBrowser.invalidateAndCancel()
            bobBrowser.invalidateAndCancel()
            outsider.invalidateAndCancel()
        }
        var iterator = events.makeAsyncIterator()
        server.start()
        guard case let .listening(link) = await iterator.next() else { fatalError("Could not start family sharing") }
        server.invite(name: "Alice")
        let alice = await nextInvitation(&iterator, named: "Alice")
        _ = try await redeem(requiredInvitation(alice), in: aliceBrowser, at: link)
        _ = await nextRoster(&iterator)
        server.invite(name: "Bob")
        let bob = await nextInvitation(&iterator, named: "Bob")
        _ = try await redeem(requiredInvitation(bob), in: bobBrowser, at: link)
        _ = await nextRoster(&iterator)

        let disabledPage = try await familyPage(in: aliceBrowser, at: link)
        precondition(!disabledPage.contains("data-revision="))
        editor.enabled = true
        let alicePage = try await familyPage(in: aliceBrowser, at: link)
        let bobPage = try await familyPage(in: bobBrowser, at: link)
        let firstRevision = familyRevision(in: alicePage)
        precondition(firstRevision == familyRevision(in: bobPage))
        precondition(alicePage.contains("Original note") && alicePage.contains(sharedPin.name))
        precondition(!alicePage.contains(privatePin.name) && !alicePage.contains(home.name))

        let notes = ["revision": firstRevision.uuidString, "operation": "notes", "notes": "Alice checked in"]
        try await familyEdit(notes, expecting: 404, in: outsider, at: link)
        try await familyEdit(notes, expecting: 404, in: aliceBrowser, at: link, marked: false)
        try await familyEdit(notes, expecting: 404, in: aliceBrowser, at: link, origin: "https://example.invalid")
        try await familyEdit(notes, expecting: 200, in: aliceBrowser, at: link)
        try await familyEdit(["revision": firstRevision.uuidString, "operation": "notes", "notes": "Bob's stale edit"],
                             expecting: 409, in: bobBrowser, at: link)
        precondition(store.snapshot.notes == "Alice checked in")

        let updatedBobPage = try await familyPage(in: bobBrowser, at: link)
        precondition(updatedBobPage.contains("Alice checked in"))
        let currentRevision = familyRevision(in: updatedBobPage)
        precondition(currentRevision != firstRevision)
        try await familyEdit(["revision": currentRevision.uuidString, "operation": "removePin", "pinID": privatePin.id.uuidString],
                             expecting: 403, in: bobBrowser, at: link)
        let newPin: [String: Any] = ["name": "Water pickup", "note": "Bring a jug", "latitude": 47.5, "longitude": -122.5]
        var invalidPin = newPin
        invalidPin["latitude"] = 100
        try await familyEdit(["revision": currentRevision.uuidString, "operation": "addPin", "pin": invalidPin],
                             expecting: 400, in: bobBrowser, at: link)
        try await familyEdit(["revision": currentRevision.uuidString, "operation": "addPin", "pin": newPin],
                             expecting: 200, in: bobBrowser, at: link)
        guard let added = store.snapshot.pins.first(where: { $0.name == "Water pickup" }) else {
            fatalError("Family edit did not add a pin")
        }
        let postAddPage = try await familyPage(in: aliceBrowser, at: link)
        precondition(postAddPage.contains(added.name) && postAddPage.contains(added.note))

        var movedPin = newPin
        movedPin["latitude"] = 47.25
        try await familyEdit(["revision": familyRevision(in: postAddPage).uuidString, "operation": "updatePin",
                              "pinID": added.id.uuidString, "pin": movedPin],
                             expecting: 200, in: aliceBrowser, at: link)
        precondition(store.snapshot.pins.first(where: { $0.id == added.id })?.latitude == 47.25)
        let postUpdatePage = try await familyPage(in: bobBrowser, at: link)
        try await familyEdit(["revision": familyRevision(in: postUpdatePage).uuidString, "operation": "removePin",
                              "pinID": added.id.uuidString], expecting: 200, in: bobBrowser, at: link)
        precondition(store.snapshot.pins == [sharedPin, privatePin] && store.snapshot.home == home)

        let beforeOptOut = try await familyPage(in: bobBrowser, at: link)
        editor.enabled = false
        let cachedEdit = ["revision": familyRevision(in: beforeOptOut).uuidString, "operation": "notes", "notes": "Disabled edit"]
        try await familyEdit(cachedEdit, expecting: 403, in: aliceBrowser, at: link)
        try await familyEdit(cachedEdit, expecting: 403, in: bobBrowser, at: link)
        let afterOptOut = try await familyPage(in: bobBrowser, at: link)
        precondition(!afterOptOut.contains("data-revision="))

        editor.enabled = true
        server.revokeGuest(alice.id)
        let remainingGuests = await nextRoster(&iterator)
        precondition(remainingGuests.map(\.id) == [bob.id])
        let resumedPage = try await familyPage(in: bobBrowser, at: link)
        let resumedRevision = familyRevision(in: resumedPage)
        precondition(resumedRevision != familyRevision(in: beforeOptOut))
        let finalEdit = ["revision": resumedRevision.uuidString, "operation": "notes", "notes": "Bob checked in"]
        try await familyEdit(finalEdit, expecting: 404, in: aliceBrowser, at: link)

        // A directory at the fixture's data path prevents the atomic write even as the test owner.
        let savedFile = output.appendingPathComponent("family-editing.saved.json")
        try files.moveItem(at: storeFile, to: savedFile)
        try files.createDirectory(at: storeFile, withIntermediateDirectories: false)
        try Data().write(to: storeFile.appendingPathComponent("keep"))
        try await familyEdit(finalEdit, expecting: 503, in: bobBrowser, at: link)
        precondition(store.snapshot.notes == "Alice checked in")
        try files.removeItem(at: storeFile)
        try files.moveItem(at: savedFile, to: storeFile)
        try await familyEdit(finalEdit, expecting: 200, in: bobBrowser, at: link)
        let persisted = HouseholdStore(file: storeFile).snapshot
        precondition(persisted.notes == "Bob checked in" && persisted.home == home && persisted.pins == [sharedPin, privatePin])

        policy.editor = HouseholdFamilyEditing(store: store, snapshot: HouseholdSnapshot(pins: [sharedPin]),
                                               includesNotes: false, includesPins: true, enabled: true)
        let pinsOnly = try await familyPage(in: bobBrowser, at: link)
        precondition(!pinsOnly.contains(persisted.notes) && !pinsOnly.contains("data-operation=\"notes\""))
        try await familyEdit(["revision": familyRevision(in: pinsOnly).uuidString, "operation": "notes", "notes": "Hidden edit"],
                             expecting: 403, in: bobBrowser, at: link)
        precondition(store.snapshot.notes == persisted.notes)
        print("Verified two-browser family editing, conflict recovery, pin CRUD, server-side opt-out, private fields, revocation, and failed-write recovery.")
    }

    @MainActor private final class EditingPolicy {
        var editor: HouseholdFamilyEditing

        init(_ editor: HouseholdFamilyEditing) {
            self.editor = editor
        }
    }

    private static func familyPage(in browser: URLSession, at link: URL) async throws -> String {
        let (data, response) = try await browser.data(from: link)
        precondition((response as? HTTPURLResponse)?.statusCode == 200)
        return String(decoding: data, as: UTF8.self)
    }

    private static func familyRevision(in html: String) -> UUID {
        guard let attribute = html.range(of: "data-revision=\""),
              let end = html[attribute.upperBound...].firstIndex(of: "\""),
              let revision = UUID(uuidString: String(html[attribute.upperBound..<end])) else {
            fatalError("Missing family editor revision")
        }
        return revision
    }

    private static func familyEdit(_ fields: [String: Any], expecting status: Int, in browser: URLSession,
                                   at link: URL, marked: Bool = true, origin: String? = nil) async throws {
        var request = URLRequest(url: link)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: fields)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(origin, forHTTPHeaderField: "Origin")
        if marked { request.setValue("1", forHTTPHeaderField: "X-Tinfoil-Family-Edit") }
        let (data, response) = try await browser.data(for: request)
        let actual = (response as? HTTPURLResponse)?.statusCode
        precondition(actual == status, "Expected family edit HTTP \(status), got \(actual ?? 0): \(String(decoding: data, as: UTF8.self))")
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    @MainActor private static func nextRoster(
        _ iterator: inout AsyncStream<HouseholdShareServer.Event>.Iterator
    ) async -> [HouseholdShareServer.Guest] {
        guard case let .roster(guests) = await iterator.next() else { fatalError("Expected a guest roster") }
        return guests
    }

    @MainActor private static func nextInvitation(
        _ iterator: inout AsyncStream<HouseholdShareServer.Event>.Iterator, named name: String
    ) async -> HouseholdShareServer.Guest {
        let guests = await nextRoster(&iterator)
        guard let guest = guests.first(where: { $0.name == name && $0.invitation != nil }) else {
            fatalError("Expected an invitation for \(name)")
        }
        return guest
    }

    private static func requiredInvitation(_ guest: HouseholdShareServer.Guest) -> URL {
        guard let invitation = guest.invitation else { fatalError("Expected a fresh invitation") }
        return invitation
    }

    private static func assertDenied(_ browser: URLSession, at url: URL) async throws {
        let (data, response) = try await browser.data(from: url)
        precondition((response as? HTTPURLResponse)?.statusCode == 404)
        precondition(!String(decoding: data, as: UTF8.self).contains("Meet by"))
    }

    private static func inviteRequest(at invitation: URL) -> URLRequest {
        var request = URLRequest(url: invitation)
        request.httpMethod = "POST"
        request.httpBody = Data()
        request.setValue("0", forHTTPHeaderField: "Content-Length")
        return request
    }

    private static func redeem(_ invitation: URL, in browser: URLSession, at link: URL) async throws -> String {
        // Repeated previews keep the invitation usable and reveal no household snapshot.
        for _ in 0..<2 {
            let (preview, previewResponse) = try await browser.data(from: invitation)
            let http = previewResponse as? HTTPURLResponse
            precondition(http?.statusCode == 200 && http?.value(forHTTPHeaderField: "Set-Cookie") == nil)
            precondition(http?.value(forHTTPHeaderField: "Referrer-Policy") == "same-origin")
            let html = String(decoding: preview, as: UTF8.self)
            precondition(!html.contains("Meet by") && !html.contains("Household check-in worksheet"))
        }
        let (body, response) = try await browser.data(for: inviteRequest(at: invitation))
        guard let http = response as? HTTPURLResponse,
              let rawCookie = http.value(forHTTPHeaderField: "Set-Cookie"),
              let cookie = rawCookie.split(separator: ";").first,
              let redirect = http.value(forHTTPHeaderField: "Location") else {
            fatalError("Invitation did not yield a browser session")
        }
        precondition(http.statusCode == 303)
        precondition(http.value(forHTTPHeaderField: "Referrer-Policy") == "no-referrer")
        precondition(URL(string: redirect, relativeTo: invitation)?.absoluteURL == link)
        precondition(rawCookie.lowercased().contains("httponly"))
        precondition(rawCookie.lowercased().contains("samesite=strict"))
        precondition(!String(decoding: body, as: UTF8.self).contains("Meet by"))
        let (_, pageResponse) = try await browser.data(from: link)
        precondition((pageResponse as? HTTPURLResponse)?.statusCode == 200, "Browser session did not retain its cookie")
        return String(cookie)
    }

    private static func downloadURL(_ link: URL) -> URL {
        link.appending(queryItems: [URLQueryItem(name: "download", value: "waypoints")])
    }

    private static func verifyPublicReferences() throws -> [HouseholdSharePublicReference] {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let expectedIDs: Set = ["household-check-in-v1", "neighborhood-status-log-v1"]
        let catalog = NearbyPublicReference.mainCatalog.filter { expectedIDs.contains($0.id) }.map { entry in
            NearbyPublicReference(entry: entry, directory: folder,
                                  bundledFile: URL(fileURLWithPath: "Resources/NearbyPublic/\(entry.id).txt"))
        }
        let references = HouseholdSharePublicReference.verified(from: catalog)
        precondition(Set(references.map(\.id)) == expectedIDs && references.count == expectedIDs.count)

        guard let worksheet = catalog.first(where: { $0.entry.id == "household-check-in-v1" }),
              let statusLog = catalog.first(where: { $0.entry.id == "neighborhood-status-log-v1" }),
              var tampered = worksheet.loadVerified() else { fatalError("Missing verified reference fixture") }
        tampered[tampered.startIndex] ^= 1
        let tamperedFile = folder.appendingPathComponent("tampered.txt")
        try tampered.write(to: tamperedFile)
        let invalid = NearbyPublicReference(entry: worksheet.entry, directory: folder, bundledFile: tamperedFile)
        let unlisted = NearbyPublicReference(
            entry: .init(manifest: worksheet.entry.manifest, title: "Unreviewed worksheet title"),
            directory: folder, bundledFile: URL(fileURLWithPath: "Resources/NearbyPublic/\(worksheet.entry.id).txt")
        )
        precondition(unlisted.loadVerified() != nil)
        let verifiedAfterTampering = HouseholdSharePublicReference.verified(from: [invalid, unlisted, statusLog])
        precondition(verifiedAfterTampering.map(\.id) == ["neighborhood-status-log-v1"])

        let selected = HouseholdSharePublicReference.verified(from: [worksheet])
        let onePage = HouseholdSharePage(snapshot: HouseholdSnapshot(), publicReferences: selected)
        let oneHTML = String(decoding: onePage.body, as: UTF8.self)
        precondition(oneHTML.contains("<h2>Household check-in worksheet</h2>"))
        precondition(!oneHTML.contains("Neighborhood status log"))
        precondition(!oneHTML.contains("Correction to earlier entry and correction time"))

        let publicOnly = HouseholdSharePage(snapshot: HouseholdSnapshot(), publicReferences: references)
        let publicHTML = String(decoding: publicOnly.body, as: UTF8.self)
        precondition(!publicOnly.acceptsNotes)
        precondition(!publicHTML.contains("<h2>Notes</h2>") && !publicHTML.contains("<h2>Home</h2>") &&
                     !publicHTML.contains("<h2>Pins</h2>") && !publicHTML.contains("Send a note to the host"))
        precondition(publicHTML.contains("(the &quot;Software&quot;)"))
        precondition(!publicHTML.contains("(the \"Software\")"))
        precondition(publicHTML.contains("Find in shared information"))
        precondition(publicHTML.contains("Ask shared public references"))
        precondition(publicHTML.contains("id=\"reference-household-check-in-v1-1\" data-reference-passage"))
        precondition(!publicOnly.contentSecurityPolicy.contains("connect-src"))

        if let outputPath = CommandLine.arguments.dropFirst().first {
            let output = URL(fileURLWithPath: outputPath, isDirectory: true)
            try publicOnly.body.write(to: output.appendingPathComponent("public-references.html"))
            try onePage.body.write(to: output.appendingPathComponent("selected-reference.html"))
            let mixed = HouseholdSharePage(snapshot: HouseholdSnapshot(notes: "Secret pantry inventory"),
                                           publicReferences: selected)
            try mixed.body.write(to: output.appendingPathComponent("mixed-reference.html"))
        }
        return references
    }

    private static func verifyPublicWebReferences() throws {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let editions = NearbyPublicWebEdition.editions
        guard let water = editions.first(where: { $0.entry.id == "cdc-emergency-water-v1" }),
              let food = editions.first(where: { $0.entry.id == "fda-power-outage-food-v1" }) else {
            fatalError("Missing reviewed web editions")
        }
        func file(for edition: NearbyPublicWebEdition) -> URL {
            URL(fileURLWithPath: "Resources/NearbyPublic/\(edition.entry.id).txt")
        }
        let waterBytes = try Data(contentsOf: file(for: water))
        let received = NearbyPublicReference(entry: water.entry, directory: folder,
                                             allowsHiding: true, availableCapacity: { _ in 1_000_000_000 })
        let bundled = NearbyPublicReference(entry: food.entry, directory: folder, bundledFile: file(for: food))
        precondition(HouseholdSharePublicReference.verified(from: [received]).isEmpty)
        let stored = try received.receiveVerified(waterBytes)
        precondition(stored)
        let references = HouseholdSharePublicReference.verified(from: [received, bundled])
        precondition(references.map(\.id) == [water.entry.id, food.entry.id])
        precondition(references.first?.text == String(decoding: waterBytes, as: UTF8.self))

        var tampered = waterBytes
        tampered[tampered.startIndex] ^= 1
        let tamperedFile = folder.appendingPathComponent("tampered-water.txt")
        try tampered.write(to: tamperedFile)
        let invalid = NearbyPublicReference(entry: water.entry, directory: folder.appendingPathComponent("invalid"),
                                            bundledFile: tamperedFile)
        let unlisted = NearbyPublicReference(
            entry: .init(manifest: water.entry.manifest, title: "Unreviewed water title"),
            directory: folder, bundledFile: file(for: water)
        )
        precondition(unlisted.loadVerified() != nil)
        precondition(HouseholdSharePublicReference.verified(from: [invalid, unlisted]).isEmpty)

        let selected = references.filter { $0.id == water.entry.id }
        let selectedPage = HouseholdSharePage(snapshot: HouseholdSnapshot(), publicReferences: selected)
        let html = String(decoding: selectedPage.body, as: UTF8.self)
        precondition(html.contains(water.publisher) && html.contains(water.source.absoluteString))
        precondition(html.contains("MIT License") && html.contains("CDC reuse policy"))
        precondition(!html.contains(food.entry.title) && !html.contains(food.source.absoluteString))
        precondition(html.contains("id=\"reference-cdc-emergency-water-v1-7\" data-reference-passage"))
        precondition(!html.contains("id=\"reference-cdc-emergency-water-v1-1\" data-reference-passage"))
        precondition(!html.contains("id=\"reference-cdc-emergency-water-v1-13\" data-reference-passage"))
        precondition(!selectedPage.contentSecurityPolicy.contains("connect-src"))

        try received.hideReceived()
        precondition(HouseholdSharePublicReference.verified(from: [received]).isEmpty)
        if let outputPath = CommandLine.arguments.dropFirst().first {
            let output = URL(fileURLWithPath: outputPath, isDirectory: true)
            try selectedPage.body.write(to: output.appendingPathComponent("selected-web-reference.html"))
            let both = HouseholdSharePage(snapshot: HouseholdSnapshot(), publicReferences: references)
            try both.body.write(to: output.appendingPathComponent("public-web-references.html"))
        }
    }

    private static func noteRequest(_ body: String, at url: URL, marked: Bool = true) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data(body.utf8)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        if marked { request.setValue("1", forHTTPHeaderField: "X-Tinfoil-Guest-Note") }
        return request
    }

    private static func pinRequest(at url: URL) -> URLRequest {
        var request = noteRequest("name=Library&coordinates=47.6%2C+-122.3&note=Side+entrance", at: url, marked: false)
        request.setValue("1", forHTTPHeaderField: "X-Tinfoil-Guest-Pin")
        return request
    }

}
