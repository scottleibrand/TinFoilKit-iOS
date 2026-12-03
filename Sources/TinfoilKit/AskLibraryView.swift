import CoreLocation
import SwiftUI
import ZIMArchive

struct AskLibraryView: View {
    let library: InstalledLibrary
    @ObservedObject var indexing: LibraryIndexing
    @ObservedObject var household: HouseholdStore
    let openMap: (MapOpenRequest?) -> Void
    @EnvironmentObject private var deferredAsk: DeferredAskController
    @AppStorage("askUsesOnDeviceModel") private var useModel = true
    @AppStorage(LibraryAnswer.preferDownloadedModelKey) private var preferDownloadedModel = false
    @AppStorage(MapDistanceUnits.preferenceKey) private var distanceUnits = MapDistanceUnits.automatic
    @State private var includeHouseholdNotes = false
    @FocusState private var questionFocused: Bool
    @FocusState private var serviceAreaFocused: Bool
    @State private var question = ""
    @StateObject private var dictation = AskDictation()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    @State private var waterServiceArea = ""
    @State private var request: Request?
    @State private var searchedQuestion: String?
    @State private var sources: [SummarySource] = []
    @State private var answer = ""
    @State private var answerEngine: LibraryAnswer.Engine?
    @State private var quotedQuestion: String?
    @State private var progress: String?
    @State private var message: String?
    @State private var unreadableArchives = 0
    @State private var savedAnswers: [OnlineAskSavedAnswer] = []
    @State private var savedWebSources: [OnlineAskSavedSource] = []
    @State private var receivedText: [NearbySharedTextStore.Item] = []
    @State private var showingReceivedText = false
    @State private var showingSavedSources = false
    @State private var showingOfflineChat = false
    @State private var showingOfflineModel = false
    @State private var showingHistory = false
    @State private var conversationID = UUID()
    @State private var conversationTitle: String?
    @State private var previousQuestion: String?
    @State private var historyError: String?
    @ObservedObject private var offlineModel = OfflineModelStore.shared
    @State private var evidence: [AskEvidence] = []
    @State private var cited: AskEvidence?
    @State private var onlineSheet: OnlineSheet?
    @State private var fallbackQuestion: String?
    @State private var nearbyResult: NearbyAnswer?
    @State private var needsMapSetup = false
    @State private var routeDestinations: [RouteDestination] = []
    @State private var mapMatches: [MapPlace] = []
    @State private var originSelection: OriginSelection?

    private var currentQuestion: String { question.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var appleEngine: LibraryAnswer.Engine? {
        LibraryAnswer.appleModelAvailable ? .apple : nil
    }
    private var gemmaEngine: LibraryAnswer.Engine? {
        guard DownloadedLanguageModel.isSupported else { return nil }
        return offlineModel.installedURL.map(LibraryAnswer.Engine.downloaded)
    }
    private var selectedEngine: LibraryAnswer.Engine? {
        LibraryAnswer.preferredEngine(preferDownloaded: preferDownloadedModel)
    }
    private var otherAnswerEngine: LibraryAnswer.Engine? {
        guard let answerEngine else { return nil }
        return [appleEngine, gemmaEngine].compactMap { $0 }.first { $0 != answerEngine }
    }
    private var modelEnabled: Bool { useModel && selectedEngine != nil }
    private var householdNotes: String {
        household.snapshot.notes.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var waterContext: WaterOutageContext? {
        WaterOutageContext(question: currentQuestion, serviceArea: waterServiceArea)
    }
    private var quoteIndices: [Int] {
        guard quotedQuestion == currentQuestion else { return [] }
        return LibraryPassages.quoteIndices(for: currentQuestion, excerpts: evidence.map(\.excerpt))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let conversationTitle {
                        Label(conversationTitle, systemImage: "bubble.left.and.bubble.right")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("ask-active-conversation")
                    }
                    TextField("Question or search terms", text: $question, axis: .vertical)
                        .lineLimit(2...5)
                        .accessibilityIdentifier("ask-question")
                        .focused($questionFocused)
                        .disabled(request != nil || dictation.isActive)
                    if let context = WaterOutageContext(question: currentQuestion), context.serviceArea == nil {
                        TextField("Water utility or service area", text: $waterServiceArea)
                            .textInputAutocapitalization(.words)
                            .focused($serviceAreaFocused)
                            .disabled(request != nil)
                    }
                    HStack {
                        Button("Ask", systemImage: "sparkles") { start(.ask) }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("ask-submit")
                            .disabled(request != nil || dictation.isActive || currentQuestion.isEmpty)
                        Button("Search", systemImage: "magnifyingglass") { start(.search) }
                            .buttonStyle(.bordered)
                            .disabled(request != nil || dictation.isActive || currentQuestion.isEmpty)
                        if !dictation.isActive {
                            Button("Dictate question", systemImage: "mic") {
                                questionFocused = false
                                serviceAreaFocused = false
                                let prefix = currentQuestion
                                dictation.start(locale: locale) { spoken in
                                    question = prefix.isEmpty ? spoken : "\(prefix) \(spoken)"
                                }
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.bordered)
                            .disabled(request != nil)
                        }
                    }
                    if useModel, let selectedEngine {
                        if let appleEngine, let gemmaEngine {
                            Picker("Answer model", selection: $preferDownloadedModel) {
                                Text(appleEngine.title).tag(false)
                                Text(gemmaEngine.title).tag(true)
                            }
                            .pickerStyle(.menu)
                            .disabled(request != nil || dictation.isActive)
                        } else {
                            Text(selectedEngine.title)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if dictation.isActive {
                        Button(dictation.isListening ? "Stop dictation" : "Cancel dictation", systemImage: "stop.circle") {
                            dictation.finish()
                        }
                        .buttonStyle(.borderless)
                    }
                    if let dictationMessage = dictation.message {
                        Text(dictationMessage).font(.footnote).foregroundStyle(.secondary)
                    }
                    if modelEnabled, waterContext == nil, !householdNotes.isEmpty,
                       OfflineAskIntent.parse(currentQuestion).canUseHouseholdNotes {
                        Toggle("Include household notes in the on-device answer", isOn: $includeHouseholdNotes)
                            .disabled(request != nil)
                    }
                    if let progress {
                        ProgressView(progress)
                        Button("Stop", role: .cancel) { stop() }
                    }
                } footer: {
                    if indexing.archives.isEmpty {
                        Text("Search checks saved web sources, verified publisher editions, saved answers, and installed content packs.")
                    } else if indexing.hasPendingIndexes {
                        if let index = indexing.progress {
                            Text("Indexing \(index.title) · \(index.fraction.formatted(.percent.precision(.fractionLength(0))))")
                        } else {
                            Text("Preparing library search.")
                        }
                    } else if indexing.archives.allSatisfy({ indexing.searchModes[$0.id] == .titlesOnly }) {
                        Text("The installed archives use title search. Build a full-text index in Library search storage to include their text in Ask.")
                    } else if !modelEnabled {
                        Text("Ask can highlight quotes from saved sources without the on-device model.")
                    }
                }
                results
            }
            .scrollDismissesKeyboard(.interactively)
            .onDisappear { dictation.cancel() }
            .onChange(of: scenePhase) {
                if scenePhase == .background { dictation.cancel() }
            }
            .onChange(of: question) {
                routeDestinations = []
                mapMatches = []
                originSelection = nil
                nearbyResult = nil
                includeHouseholdNotes = false
                quotedQuestion = nil
            }
            .navigationTitle("Ask")
            .toolbar {
                if questionFocused || serviceAreaFocused {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Done") {
                            questionFocused = false
                            serviceAreaFocused = false
                        }
                            .accessibilityIdentifier("ask-dismiss-keyboard")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Ask history", systemImage: "clock.arrow.circlepath") {
                            questionFocused = false
                            serviceAreaFocused = false
                            showingHistory = true
                        }
                        if conversationTitle != nil || !currentQuestion.isEmpty {
                            Button("New conversation", systemImage: "square.and.pencil") { selectConversation(nil) }
                        }
                        Button("Offline Chat", systemImage: "bubble.left.and.bubble.right") {
                            questionFocused = false
                            serviceAreaFocused = false
                            showingOfflineChat = true
                        }
                        if DownloadedLanguageModel.isSupported {
                            Button("Offline model", systemImage: "arrow.down.circle") { showingOfflineModel = true }
                        }
                        Button("Online providers", systemImage: "key") { onlineSheet = OnlineSheet(question: nil) }
                        Button("Saved web sources", systemImage: "doc.text") { showingSavedSources = true }
                        Button("Received from nearby", systemImage: "doc.on.doc") { showingReceivedText = true }
                        if selectedEngine != nil {
                            Toggle("Use on-device model in Ask", isOn: $useModel)
                        }
                    } label: {
                        Label("Ask options", systemImage: "ellipsis.circle")
                    }
                    .disabled(request != nil)
                }
            }
            .task(id: request?.id) {
                if let request { await run(request) }
            }
            .onChange(of: deferredAsk.savedContentRevision) {
                let query = currentQuestion
                if !query.isEmpty { Task { await refreshSavedContent(for: query) } }
            }
            .sheet(item: $onlineSheet) { sheet in
                OnlineAskView(question: sheet.question) {
                    if let question = sheet.question {
                        Task { await refreshSavedContent(for: question) }
                    }
                }
            }
            .sheet(isPresented: $showingSavedSources) {
                SavedWebSourcesView {
                    Task { await refreshSavedContent(for: currentQuestion) }
                }
            }
            .sheet(isPresented: $showingReceivedText) {
                NavigationStack {
                    NearbyReceivedTextList().toolbar { Button("Done") { showingReceivedText = false } }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .nearbySharedTextChanged)) { _ in
                let query = currentQuestion
                if !query.isEmpty { Task { await refreshSavedContent(for: query) } }
            }
            .onReceive(NotificationCenter.default.publisher(for: .nearbyPublicWebChanged)) { _ in
                let query = currentQuestion
                if !query.isEmpty { Task { await refreshSavedContent(for: query) } }
            }
            .sheet(isPresented: $showingOfflineChat) { OfflineChatView() }
            .sheet(isPresented: $showingOfflineModel) { OfflineModelSheet(store: offlineModel) }
            .sheet(isPresented: $showingHistory) {
                AskHistoryView(library: library, archives: indexing.archives, onContinue: { thread in
                    selectConversation(thread)
                    showingHistory = false
                }, onDelete: { id in
                    if id == conversationID { selectConversation(nil) }
                })
            }
            .sheet(item: $cited) { reference in
                NavigationStack {
                    evidenceDestination(reference)
                        .toolbar { Button("Done") { cited = nil } }
                }
            }
        }
    }

    @ViewBuilder
    private var results: some View {
        if let historyError { Section { Text(historyError).foregroundStyle(.secondary) } }
        if let message {
            Section { Text(message) }
        }
        if needsMapSetup {
            Section {
                Button("Open Map", systemImage: "map") { openMap(nil) }
            }
        }
        if let nearbyResult {
            nearbyAnswer(nearbyResult)
        }
        if let originSelection {
            Section("Choose a starting point") {
                ForEach(originSelection.places) { place in
                    Button {
                        start(.ask, chosenOrigin: place, resolvedIntent: originSelection.intent)
                    } label: {
                        VStack(alignment: .leading) {
                            Label(place.name, systemImage: "location")
                            Text(place.kind).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        if let origin = routeDestinations.first?.origin {
            Section("Directions from \(origin.name)") {
                ForEach(routeDestinations) { destination in
                    ForEach(destination.modes) { mode in
                        Button {
                            openMap(MapOpenRequest(place: destination.place,
                                                   route: .init(origin: destination.origin, mode: mode)))
                        } label: {
                            VStack(alignment: .leading) {
                                Label("\(mode.title) to \(destination.place.name)",
                                      systemImage: mode == .walking ? "figure.walk" : "car")
                                Text(destination.place.kind).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        if !mapMatches.isEmpty {
            Section("Places on the map") {
                ForEach(mapMatches) { place in
                    Button {
                        openMap(MapOpenRequest(place: place))
                    } label: {
                        VStack(alignment: .leading) {
                            Label(place.name, systemImage: "mappin")
                            Text(place.kind).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        if !answer.isEmpty {
            Section("Answer") {
                if let answerEngine {
                    Text(answerEngine.title).font(.caption).foregroundStyle(.secondary)
                }
                Text(AnswerCitations.linkedText(answer, sourceCount: min(6, evidence.count)))
                    .textSelection(.enabled)
                    .environment(\.openURL, OpenURLAction { url in
                        guard let index = AnswerCitations.sourceIndex(from: url, sourceCount: min(6, evidence.count)) else {
                            return .discarded
                        }
                        cited = evidence[index]
                        return .handled
                    })
                if request == nil, useModel, !evidence.isEmpty, searchedQuestion == currentQuestion,
                   waterContext == nil, let otherAnswerEngine {
                    Button("Try \(otherAnswerEngine.title) with these passages", systemImage: "sparkles") {
                        start(.answerFromPassages, engineOverride: otherAnswerEngine)
                    }
                }
            }
        }
        let quotes = quoteIndices
        if !quotes.isEmpty {
            Section("Quotes from saved sources") {
                ForEach(quotes, id: \.self) { index in
                    let reference = evidence[index]
                    VStack(alignment: .leading, spacing: 5) {
                        Text(verbatim: reference.excerpt).textSelection(.enabled)
                        Button("[\(index + 1)] \(reference.title)", systemImage: "book") { cited = reference }
                            .accessibilityIdentifier("ask-quote-\(index + 1)")
                        Text(reference.origin).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        if request == nil, let fallbackQuestion, fallbackQuestion == currentQuestion {
            Section {
                Button("Ask online", systemImage: "globe") {
                    questionFocused = false
                    onlineSheet = OnlineSheet(question: fallbackQuestion)
                }
            }
        }
        if !savedAnswers.isEmpty {
            Section("Saved online answers") {
                ForEach(savedAnswers) { entry in
                    NavigationLink {
                        OnlineAskSavedAnswerView(entry: entry)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(entry.question)
                            Text("\(entry.provider.title) · \(entry.savedAt.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        if !receivedText.isEmpty, searchedQuestion == currentQuestion {
            Section("Received from nearby") {
                ForEach(receivedText) { item in
                    NavigationLink { NearbyReceivedTextDetail(item: item) } label: {
                        NearbyReceivedTextRow(item: item)
                    }
                }
            }
        }
        if !evidence.isEmpty {
            Section("Matching passages") {
                if request == nil, answer.isEmpty, modelEnabled, searchedQuestion == currentQuestion, waterContext == nil {
                    Button("Answer from these passages", systemImage: "sparkles") { start(.answerFromPassages) }
                }
                ForEach(Array(evidence.enumerated()), id: \.element.id) { index, reference in
                    NavigationLink {
                        evidenceDestination(reference)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("[\(index + 1)] \(reference.title)").font(.headline)
                            Text(reference.excerpt).font(.subheadline)
                            Text(reference.origin).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        if unreadableArchives > 0 {
            Section { Text("Some installed archives could not be searched.").foregroundStyle(.secondary) }
        }
        if !indexing.errors.isEmpty {
            Section {
                Button("Retry search indexing") { indexing.retryFailedIndexes() }
            }
        }
    }

    private func selectConversation(_ thread: AskHistoryThread?) {
        dictation.cancel()
        questionFocused = false
        serviceAreaFocused = false
        includeHouseholdNotes = false
        conversationID = thread?.id ?? UUID()
        conversationTitle = thread?.title
        previousQuestion = thread?.turns.last?.question
        question = ""
        waterServiceArea = ""
        searchedQuestion = nil
        sources = []
        savedAnswers = []
        savedWebSources = []
        receivedText = []
        evidence = []
        answer = ""
        answerEngine = nil
        quotedQuestion = nil
        fallbackQuestion = nil
        message = nil
        historyError = nil
        nearbyResult = nil
        routeDestinations = []
        mapMatches = []
        originSelection = nil
        needsMapSetup = false
        unreadableArchives = 0
    }

    private func nearbyAnswer(_ result: NearbyAnswer) -> some View {
        let match = result.nearby.match
        let place = match.place
        let metadata = match.region.metadata
        let destinationPlace = MapPlace(id: match.id, name: place.name, kind: place.categoryLabel,
                                        latitude: place.coordinate.latitude, longitude: place.coordinate.longitude)
        let distance = distanceUnits.format(result.nearby.distanceMeters, locale: locale)
        return Section {
            VStack(alignment: .leading, spacing: 5) {
                Text(place.name).font(.headline)
                if !place.address.isEmpty { Text(place.address) }
                Text("\(distance) straight-line distance from \(result.routeOrigin.name)")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(result.routeModes) { mode in
                Button(mode == .walking ? "Walk from \(result.routeOrigin.name)" : "Drive from \(result.routeOrigin.name)",
                       systemImage: mode == .walking ? "figure.walk" : "car") {
                    openMap(MapOpenRequest(place: destinationPlace, route: .init(origin: result.routeOrigin, mode: mode)))
                }
            }
            Button("Show on map", systemImage: "map") {
                openMap(MapOpenRequest(place: destinationPlace))
            }
            if let destination = MapCoordinateText.googleMapsURL(place.coordinate) {
                Link(destination: destination) {
                    Label("Open in Google Maps", systemImage: "arrow.up.right.square")
                }
            }
            Link([metadata.region, metadata.dataVersion].compactMap { $0 }.joined(separator: " · "),
                 destination: metadata.source)
            Link(metadata.attribution, destination: metadata.licenseURL)
                .font(.footnote)
        } header: {
            Text("Nearest in installed place data")
        } footer: {
            Text("Check current hours and access before traveling.")
        }
    }

    private func start(_ mode: Mode, chosenOrigin: MapPlace? = nil, resolvedIntent: OfflineAskIntent? = nil,
                       engineOverride: LibraryAnswer.Engine? = nil) {
        let question = currentQuestion
        guard !question.isEmpty, request == nil else { return }
        questionFocused = false
        serviceAreaFocused = false
        if mode != .answerFromPassages {
            sources = []
            savedAnswers = []
            savedWebSources = []
            receivedText = []
            evidence = []
            searchedQuestion = nil
            unreadableArchives = 0
        }
        answer = ""
        answerEngine = nil
        quotedQuestion = nil
        fallbackQuestion = nil
        message = nil
        historyError = nil
        nearbyResult = nil
        needsMapSetup = false
        routeDestinations = []
        mapMatches = []
        originSelection = nil
        let engine = useModel && mode != .search ? engineOverride ?? selectedEngine : nil
        let wantsNotes = includeHouseholdNotes
        if mode != .search { includeHouseholdNotes = false }
        let intent = mode == .ask ? resolvedIntent ?? OfflineAskIntent.parse(question) : .reference

        switch (mode, intent) {
        case (.answerFromPassages, _): progress = "Reading the matching passages"
        case (_, .reference): progress = "Searching the library"
        default: progress = "Searching installed place data"
        }
        let context = waterContext
        let notes: String? = if mode != .search, intent.canUseHouseholdNotes, context == nil,
                               engine != nil, wantsNotes, !householdNotes.isEmpty {
            String(householdNotes.prefix(LibraryAnswerPrompt.maximumHouseholdNotesLength))
        } else {
            nil
        }
        request = Request(question: question, mode: mode, engine: engine,
                          plansLibraryQueries: useModel && LibraryAnswer.queryPlanningAvailable,
                          interpretsMaps: useModel && LibraryAnswer.mapInterpretationAvailable, waterContext: context,
                          intent: intent, chosenOrigin: chosenOrigin, householdNotes: notes, conversationID: conversationID,
                          previousQuestion: mode == .ask && context == nil && intent.canUseHouseholdNotes
                            ? previousQuestion : nil)
    }

    private func stop() {
        request = nil
        progress = nil
        answer = ""
        answerEngine = nil
        quotedQuestion = nil
        fallbackQuestion = nil
        message = "Stopped."
    }

    private func run(_ request: Request) async {
        defer {
            if self.request?.id == request.id {
                self.request = nil
                progress = nil
            }
        }
        await resolve(request)
        guard !Task.isCancelled, self.request?.id == request.id, request.mode != .search else { return }
        await record(request)
    }

    private func record(_ request: Request) async {
        let sourceCount = answer.isEmpty ? evidence.count : min(6, evidence.count)
        let quotes = answer.isEmpty ? quoteIndices : []
        guard !quotes.isEmpty || AnswerCitations.isComplete(answer, sourceCount: sourceCount) else { return }
        let savedSources = evidence.prefix(sourceCount).map { reference in
            let location: AskHistorySource.Location = switch reference {
            case let .archive(source): .archive(id: source.archive.id, path: source.match.path)
            case let .web(source, _): .web(source.id)
            }
            return AskHistorySource(title: reference.title, origin: reference.origin, excerpt: reference.excerpt,
                                    location: location)
        }
        let turn = AskHistoryTurn(question: request.question, answer: answer.isEmpty ? nil : answer,
                                  quoteIndices: quotes, sources: savedSources,
                                  includedHouseholdNotes: request.householdNotes != nil,
                                  modelTitle: answer.isEmpty ? nil : answerEngine?.title)
        do {
            let thread = try await AskHistoryStore.shared.append(turn, to: request.conversationID,
                                                         replacingLastQuote: request.mode == .answerFromPassages)
            if conversationID == thread.id {
                conversationTitle = thread.title
                previousQuestion = thread.turns.last?.question
            }
        } catch is CancellationError {
        } catch {
            historyError = (error as? AskHistoryStore.Error)?.errorDescription ?? "This conversation could not be saved."
        }
    }

    private func resolve(_ request: Request) async {
        if await resolveMapIntent(request.intent, request: request) { return }
        guard isActive(request) else { return }
        if request.mode == .ask, request.interpretsMaps, request.waterContext == nil,
           OfflineMapInterpretation.shouldInterpret(request.question) {
            progress = "Interpreting the map question on this device"
            let interpretation = try? await LibraryAnswer.mapInterpretation(for: request.question, engine: request.engine)
            guard isActive(request) else { return }
            if let interpretation, let intent = mapIntent(for: interpretation),
               intent != request.intent,
               await resolveMapIntent(intent, request: request, interpreted: true) { return }
        }
        guard isActive(request) else { return }
        progress = request.mode == .answerFromPassages ? "Reading the matching passages" : "Searching the library"
        do {
            if request.mode != .answerFromPassages {
                var suggestedQueries: [String] = []
                if request.mode == .ask, request.plansLibraryQueries, request.waterContext == nil,
                   !indexing.archives.isEmpty {
                    progress = "Choosing related search terms on this device"
                    suggestedQueries = (try? await LibraryAnswer.suggestedQueries(
                        for: request.retrievalQuestion, engine: request.engine
                    )) ?? []
                    guard isActive(request) else { return }
                    progress = "Searching the library"
                }
                await refreshSavedContent(for: request.question, waterContext: request.waterContext,
                                          lookupQuestion: request.retrievalQuestion)
                let referenceQuery = request.waterContext?.searchQuestion(request.question) ?? request.retrievalQuestion
                let hasSavedReferenceText = !AskEvidence.combine([], savedAnswers: savedAnswers,
                    savedWebSources: savedWebSources, question: referenceQuery).isEmpty
                var found = try await LibraryPassages.search(
                    question: request.retrievalQuestion, suggestedQueries: suggestedQueries,
                    waterContext: request.waterContext, archives: indexing.archives, library: library
                )
                let retryUntil = ContinuousClock.now + .seconds(12)
                while found.sources.isEmpty, !hasSavedReferenceText, request.mode != .search || receivedText.isEmpty,
                      indexing.hasPendingIndexes, ContinuousClock.now < retryUntil {
                    try Task.checkCancellation()
                    guard self.request?.id == request.id else { return }
                    progress = "Waiting for matching articles to finish indexing"
                    try await Task.sleep(for: .seconds(3))
                    found = try await LibraryPassages.search(
                        question: request.retrievalQuestion, suggestedQueries: suggestedQueries,
                        waterContext: request.waterContext, archives: indexing.archives, library: library
                    )
                }
                try Task.checkCancellation()
                guard self.request?.id == request.id else { return }
                sources = found.sources
                searchedQuestion = request.question
                unreadableArchives = found.unreadableArchives
                updateEvidence(for: request.retrievalQuestion, waterContext: request.waterContext)
            }
            if let context = request.waterContext, request.mode != .search {
                explainWaterOutage(context, question: request.question)
                return
            }
            guard !evidence.isEmpty else {
                if !savedAnswers.isEmpty {
                    message = "Found saved answers, but no matching reference passages."
                    fallbackQuestion = request.question
                    return
                }
                if !receivedText.isEmpty {
                    if request.mode != .search { fallbackQuestion = request.question }
                    return
                }
                message = indexing.hasPendingIndexes
                    ? "No matches in searchable content yet. Indexing is still running."
                    : "No matching passages. Try other terms."
                fallbackQuestion = request.question
                return
            }
            if let engine = request.engine {
                progress = "Reading the matching passages"
                answerEngine = engine
                let answer = try await LibraryAnswer.stream(
                    question: request.question,
                    passages: evidence.prefix(6).map { ($0.title, $0.excerpt) },
                    householdNotes: request.householdNotes,
                    previousQuestion: request.previousQuestion,
                    engine: engine
                ) { partial in
                    if self.request?.id == request.id { self.answer = partial }
                }
                try Task.checkCancellation()
                guard self.request?.id == request.id else { return }
                self.answer = answer ?? ""
                if answer == nil {
                    message = "The matching passages did not support an answer."
                    quotedQuestion = request.question
                    fallbackQuestion = request.question
                }
            } else if request.mode == .ask {
                quotedQuestion = request.question
                fallbackQuestion = request.question
            }
        } catch is CancellationError {
            if self.request?.id == request.id { self.answer = "" }
        } catch {
            guard self.request?.id == request.id else { return }
            answer = ""
            if request.mode != .search, !evidence.isEmpty {
                quotedQuestion = request.question
            }
            message = evidence.isEmpty ? "The library search could not finish." :
                "The on-device answer could not finish. The matching passages are below."
            fallbackQuestion = request.question
        }
    }

    private func mapIntent(for interpretation: OfflineMapInterpretation) -> OfflineAskIntent? {
        switch interpretation {
        case .place(let destination):
            HomeRouteQuestion.endpoint(destination).map(OfflineAskIntent.place)
        case .nearby(let service, let origin, let mode):
            .serviceAt(service, origin: origin, routeMode: mode)
        case .route(let origin, let destination, let mode):
            HomeRouteQuestion.endpoint(destination, mode: mode, origin: origin, allowsLibraryFallback: true)
                .map(OfflineAskIntent.destination)
        }
    }

    private func resolveMapIntent(_ intent: OfflineAskIntent, request: Request, interpreted: Bool = false) async -> Bool {
        guard isActive(request) else { return true }
        switch intent {
        case .reference:
            return false
        case .destination(let question):
            return await answerDestinationRoute(question, request: request)
        case .place(let query):
            return await answerMapLookup(query, request: request, allowFallback: interpreted)
        case .service(let service, let mode):
            if let category = RegionalPlaceIndex.Category(rawValue: service.rawValue) {
                await answerNearby(category, routeModes: mode?.travelModes ?? [], request: request)
            }
        case .serviceAt(let service, let rawOrigin, let mode):
            if let category = RegionalPlaceIndex.Category(rawValue: service.rawValue) {
                do {
                    if case let .found(origin) = try await resolveMapOrigin(rawOrigin, intent: intent, request: request) {
                        await answerNearby(category, routeModes: mode?.travelModes ?? [], request: request, origin: origin)
                    }
                } catch {
                    if isActive(request) { showPlaceSearchError() }
                }
            }
        }
        return true
    }

    private enum MapOrigin {
        case found(MapPlace)
        case handled
        case unknown
    }

    private func resolveMapOrigin(_ raw: String?, intent: OfflineAskIntent, request: Request,
                                  allowFallback: Bool = false) async throws -> MapOrigin {
        if let selected = request.chosenOrigin { return .found(selected) }
        let snapshot = household.snapshot
        guard let raw, let query = HomeRouteQuestion.endpoint(raw), !query.refersToHome else {
            if let home = snapshot.home { return .found(homePlace(home)) }
            if allowFallback { return .unknown }
            showMissingHome()
            return .handled
        }
        let matches = try await lookup(query, in: snapshot, near: nil)
        guard isActive(request) else { return .handled }
        guard let matches, let start = matches.first else {
            if allowFallback { return .unknown }
            showLookupIssue(matches, isOrigin: true)
            return .handled
        }
        if matches.count > 1 {
            originSelection = OriginSelection(places: matches, intent: intent)
            return .handled
        }
        return .found(start)
    }

    /// Returns false for ambiguous wording that did not resolve to a local destination.
    private func answerDestinationRoute(_ question: HomeRouteQuestion, request: Request) async -> Bool {
        let snapshot = household.snapshot
        do {
            let fallback = question.allowsLibraryFallback &&
                (question.origin != nil || knownPlaces(question, in: snapshot) == nil)
            let origin: MapPlace
            switch try await resolveMapOrigin(question.origin, intent: .destination(question),
                                              request: request, allowFallback: fallback) {
            case .found(let start): origin = start
            case .handled: return true
            case .unknown: return false
            }
            if let service = NearbyServiceQuestion.parse(question.rawDestination),
               let category = RegionalPlaceIndex.Category(rawValue: service.rawValue) {
                await answerNearby(category, routeModes: question.mode.travelModes, request: request, origin: origin)
                return true
            }
            if let known = knownPlaces(question, in: snapshot), known.count > 1 {
                message = "More than one saved pin has that name. Rename one in Household to choose a unique destination."
                return true
            }
            let matches = try await lookup(question, in: snapshot, near: origin.coordinate)
            guard isActive(request) else { return true }
            guard let matches, !matches.isEmpty else {
                if question.allowsLibraryFallback { return false }
                if question.refersToHome { showMissingHome() }
                else { showLookupIssue(matches, isOrigin: false) }
                return true
            }
            routeDestinations = matches.map { RouteDestination(place: $0, origin: origin, modes: question.mode.travelModes) }
        } catch {
            guard isActive(request) else { return true }
            if question.allowsLibraryFallback { return false }
            showPlaceSearchError()
        }
        return true
    }

    private func answerMapLookup(_ query: HomeRouteQuestion, request: Request, allowFallback: Bool) async -> Bool {
        let snapshot = household.snapshot
        do {
            let matches = try await lookup(query, in: snapshot, near: snapshot.home?.coordinate)
            guard isActive(request) else { return true }
            if let matches, !matches.isEmpty {
                mapMatches = matches
            } else if query.refersToHome {
                showMissingHome()
            } else if allowFallback {
                return false
            } else {
                showLookupIssue(matches, isOrigin: false)
            }
        } catch {
            guard isActive(request) else { return true }
            if allowFallback { return false }
            showPlaceSearchError()
        }
        return true
    }

    private func knownPlaces(_ query: HomeRouteQuestion, in snapshot: HouseholdSnapshot) -> [MapPlace]? {
        if query.refersToHome { return snapshot.home.map { [homePlace($0)] } ?? [] }
        let pins = query.matchingPins(in: snapshot.pins.map(\.name))
        if !pins.isEmpty { return pins.map { .saved(snapshot.pins[$0]) } }
        if let point = MapCoordinateText.parse(query.rawDestination) {
            let coordinates = MapCoordinateText.decimal(point)
            return [MapPlace(id: coordinates, name: coordinates, kind: "Coordinates",
                             latitude: point.latitude, longitude: point.longitude)]
        }
        return nil
    }

    private func lookup(_ query: HomeRouteQuestion, in snapshot: HouseholdSnapshot,
                        near origin: CLLocationCoordinate2D?) async throws -> [MapPlace]? {
        if let known = knownPlaces(query, in: snapshot) { return known }
        guard let matches = try await RegionalPlaceSearch.destinationsInstalled(
            matching: query, near: origin, storage: RegionalPlaceStorage()
        ) else { return nil }
        return matches.map { match in
            let place = match.place
            let region = match.region.metadata.region
            let name = query.isStreetAddress ? place.address : place.name
            let context = query.isStreetAddress ? place.name : place.address
            let detail: String
            if !context.isEmpty, name != context {
                detail = "\(context) · \(region)"
            } else if matches.count > 1 {
                detail = "\(MapCoordinateText.decimal(place.coordinate)) · \(region)"
            } else {
                detail = region
            }
            return MapPlace(id: match.id, name: name, kind: detail,
                            latitude: place.coordinate.latitude, longitude: place.coordinate.longitude)
        }
    }

    private func homePlace(_ home: HouseholdPlace) -> MapPlace {
        MapPlace(id: home.id.uuidString, name: "Home", kind: home.coordinateText,
                 latitude: home.latitude, longitude: home.longitude)
    }

    private func isActive(_ request: Request) -> Bool {
        self.request?.id == request.id && !Task.isCancelled
    }

    private func showLookupIssue(_ matches: [MapPlace]?, isOrigin: Bool) {
        if matches == nil {
            message = "Import regional place data from Map to look up places offline."
        } else {
            message = isOrigin ? "No exact match for the starting point. Check its name or address, or search in Map."
                : "No exact match in installed place data. Check the name or address, or search in Map."
        }
        needsMapSetup = true
    }

    private func showMissingHome() {
        message = "Press and hold your home location in Map and choose Set as home."
        needsMapSetup = true
    }

    private func showPlaceSearchError() {
        message = "The installed place data could not be searched."
        needsMapSetup = true
    }

    private func answerNearby(_ category: RegionalPlaceIndex.Category, routeModes: [MapTravelMode],
                              request: Request, origin: MapPlace? = nil) async {
        guard isActive(request) else { return }
        guard let origin = origin ?? household.snapshot.home.map(homePlace) else {
            showMissingHome()
            return
        }
        do {
            let result = try await RegionalPlaceSearch.nearestInstalled(category, near: origin.coordinate,
                                                                        storage: RegionalPlaceStorage())
            guard isActive(request) else { return }
            switch result {
            case .noPlaceData:
                message = "Import regional place data from Map to look up nearby services offline."
                needsMapSetup = true
            case .noMatch:
                message = "No matching service near \(origin.name) was found in the installed place data."
                fallbackQuestion = request.question
            case .match(let nearby):
                nearbyResult = NearbyAnswer(nearby: nearby, routeOrigin: origin, routeModes: routeModes)
            }
        } catch {
            if isActive(request) { showPlaceSearchError() }
        }
    }

    private func explainWaterOutage(_ context: WaterOutageContext, question: String) {
        guard let area = context.serviceArea else {
            message = "Enter your water utility or service area to look for a local estimate."
            fallbackQuestion = question
            return
        }
        for (index, reference) in evidence.prefix(6).enumerated() {
            if let quote = context.supportedQuote(in: reference.excerpt, title: reference.title) {
                answer = "A saved reference for \(area) says “\(quote)” [\(index + 1)]"
                message = "Check the source for the facilities and outage conditions it covers."
                return
            }
        }
        message = "The saved references don’t establish how long water service in \(area) would continue during a power outage."
        fallbackQuestion = question
    }

    private func refreshSavedContent(for question: String, waterContext requested: WaterOutageContext? = nil,
                                     lookupQuestion: String? = nil) async {
        let context = requested ?? waterContext
        let answers = (try? await OnlineAskCache.shared.search(question)) ?? []
        let verifiedSources = NearbyPublicWebCatalog.availableSources()
        let webSources = (try? await OnlineAskCache.shared.searchWebSources(
            context?.searchQuestion(question) ?? lookupQuestion ?? question, verifiedSources: verifiedSources)) ?? []
        let nearbyItems = (try? await NearbySharedTextStore.shared.search(question)) ?? []
        guard !Task.isCancelled, currentQuestion == question else { return }
        savedAnswers = answers
        savedWebSources = webSources
        receivedText = nearbyItems
        if request == nil, answer.isEmpty, searchedQuestion == question {
            updateEvidence(for: question, waterContext: context)
            if context == nil, !evidence.isEmpty { message = nil }
        }
    }

    private func updateEvidence(for question: String, waterContext: WaterOutageContext?) {
        let matches = AskEvidence.combine(sources, savedAnswers: savedAnswers, savedWebSources: savedWebSources,
                                          question: waterContext?.searchQuestion(question) ?? question)
        guard let waterContext else { evidence = matches; return }
        let scoped = matches.filter { waterContext.relates($0.excerpt, title: $0.title) }
        let ids = Set(scoped.map(\.id))
        evidence = scoped + matches.filter { !ids.contains($0.id) }
    }

    @ViewBuilder
    private func evidenceDestination(_ evidence: AskEvidence) -> some View {
        switch evidence {
        case let .archive(source):
            ArchiveReaderView(library: library, archive: source.archive, articlePath: source.match.path)
        case let .web(source, _):
            OnlineAskSourceView(source: source)
        }
    }

    private enum Mode: Equatable {
        case search, ask, answerFromPassages
    }

    private struct Request {
        let id = UUID()
        let question: String
        let mode: Mode
        let engine: LibraryAnswer.Engine?
        let plansLibraryQueries: Bool
        let interpretsMaps: Bool
        let waterContext: WaterOutageContext?
        let intent: OfflineAskIntent
        let chosenOrigin: MapPlace?
        let householdNotes: String?
        let conversationID: UUID
        let previousQuestion: String?

        var retrievalQuestion: String {
            guard let previousQuestion else { return question }
            return "\(question.prefix(320)) \(previousQuestion.prefix(180))"
        }
    }

    private struct OriginSelection {
        let places: [MapPlace]
        let intent: OfflineAskIntent
    }

    private struct NearbyAnswer {
        let nearby: RegionalPlaceSearch.Nearby
        let routeOrigin: MapPlace
        let routeModes: [MapTravelMode]
    }

    private struct RouteDestination: Identifiable {
        let place: MapPlace
        let origin: MapPlace
        let modes: [MapTravelMode]

        var id: String { place.id }
    }

    private struct OnlineSheet: Identifiable {
        let id = UUID()
        let question: String?
    }
}

private extension HomeRouteQuestion.Mode {
    var travelModes: [MapTravelMode] {
        switch self {
        case .walking: [.walking]
        case .driving: [.driving]
        case .choose: MapTravelMode.allCases
        }
    }
}
