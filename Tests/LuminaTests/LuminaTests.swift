import Foundation
import Testing
@testable import Lumina

// The suite uses Swift Testing rather than XCTest so it builds with both a full
// Xcode installation and the Command Line Tools. `scripts/test.sh` adds the
// framework search path needed by CLT-only installs.

// MARK: - Vector math

@Suite("Vector math")
struct VectorMathTests {
    @Test("Normalization produces a unit vector")
    func normalizationProducesUnitLength() {
        let normalized = VectorMath.normalized([3, 4])
        #expect(abs(VectorMath.dot(normalized, normalized) - 1.0) < 0.0001)
        #expect(abs(normalized[0] - 0.6) < 0.0001)
        #expect(abs(normalized[1] - 0.8) < 0.0001)
    }

    @Test("A zero vector stays finite")
    func zeroVectorDoesNotDivideByZero() {
        let normalized = VectorMath.normalized([0, 0, 0])
        let allFinite = normalized.allSatisfy { $0.isFinite }
        #expect(normalized == [0, 0, 0])
        #expect(allFinite)
    }

    @Test("Encoding round-trips and empty data decodes to nothing")
    func encodingRoundTrip() {
        let original: [Float] = [0.125, -1.5, 42, 0, 3.14]
        #expect(VectorMath.decode(VectorMath.encode(original)) == original)
        #expect(VectorMath.decode(Data()).isEmpty)
    }

    @Test("Bounded top-K keeps the highest scores")
    func boundedTopKKeepsHighestScores() {
        var heap = BoundedTopK<String>(limit: 3)
        heap.offer(score: 0.1, element: "a")
        heap.offer(score: 0.9, element: "b")
        heap.offer(score: 0.4, element: "c")
        heap.offer(score: 0.8, element: "d")
        heap.offer(score: 0.2, element: "e")
        #expect(heap.sortedDescending() == ["b", "d", "c"])
        #expect(abs((heap.minimumScore ?? -1) - 0.4) < 0.0001)
    }
}

// MARK: - Chunking

@Suite("Text chunking")
struct TextChunkerTests {
    @Test("Long text becomes overlapping chunks")
    func characterChunksCoverLongTextWithOverlap() {
        let sentence = "Local retrieval keeps private knowledge searchable without a network. "
        let text = String(repeating: sentence, count: 180)
        let chunks = TextChunker.characterChunks(text)
        #expect(chunks.count > 1)
        #expect(chunks.allSatisfy { !$0.isEmpty })
        #expect(chunks.contains { $0.contains("Local retrieval") })
    }

    @Test("Whitespace-only text produces no chunks")
    func characterChunksRejectWhitespaceOnly() {
        #expect(TextChunker.characterChunks(" \n\t ").isEmpty)
    }

    @Test("Line chunks carry line numbers")
    func lineChunksCarryLineNumbers() {
        let text = (1...160).map { "line \($0) contains example content" }.joined(separator: "\n")
        let chunks = TextChunker.lineChunks(text, target: 500, overlapLines: 2)
        #expect(chunks.count > 1)
        #expect(chunks.first?.line == 1)
        #expect(chunks.allSatisfy { ($0.line ?? 0) >= 1 })
        #expect(chunks.allSatisfy { $0.text.contains("line ") })
    }

    @Test("Page chunks attach their page number")
    func pageChunksAttachPageNumber() {
        let chunks = TextChunker.pageChunks(text: "A short page of text for the index.", page: 7)
        #expect(chunks.count == 1)
        #expect(chunks.first?.page == 7)
    }

    @Test("HTML reader drops greater-than signs inside quoted tag attributes")
    func htmlReaderDropsQuotedAttributes() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LuminaHTML-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("attribute.html")
        let html = """
        <p title="a > b">Visible first</p>
        <p data-label='x > y'>Visible second</p>
        """
        try html.write(to: url, atomically: true, encoding: .utf8)
        #expect(try HTMLTextReader.read(url: url) == "Visible first\nVisible second")
    }

    @Test("HTML reader decodes known entities once while retaining literal encoded examples")
    func htmlReaderDecodesEntitiesOnce() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LuminaHTML-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("entities.html")
        let html = "<p>&amp;lt; &lt; &amp;amp; &amp;quot; &quot; &amp;#39; &#39; &unknown;</p>"
        try html.write(to: url, atomically: true, encoding: .utf8)
        #expect(try HTMLTextReader.read(url: url) == "&lt; < &amp; &quot; \" &#39; ' &unknown;")
    }

    @Test("HTML reader removes scripts, styles, and the head")
    func htmlReaderRemovesScriptsAndHead() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LuminaHTML-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("page.html")
        let html = """
        <html><head><title>Ignored</title><style>.x { color: red; }</style></head>
        <body><h1>Local notes</h1><script>alert('no')</script>
        <p>Hello &amp; welcome to Lumina.</p></body></html>
        """
        try html.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: directory) }

        let text = try HTMLTextReader.read(url: url)
        #expect(text.contains("Local notes"))
        #expect(text.contains("Hello & welcome to Lumina."))
        #expect(!text.contains("alert"))
        #expect(!text.contains(".x {"))
        #expect(!text.contains("Ignored"))
    }
}

// MARK: - Model recommendations & endpoint policy

@Suite("Configuration")
struct ConfigurationTests {
    @Test("Recommended models follow unified memory")
    func memoryBasedModelRecommendations() {
        #expect(ModelRecommendation.recommended(forMemory: 8_000_000_000).chatModel == "gemma4:e2b-it-qat")
        #expect(ModelRecommendation.recommended(forMemory: 16_000_000_000).chatModel == "gemma4:12b")
        #expect(ModelRecommendation.recommended(forMemory: 32_000_000_000).chatModel == "gemma4:26b")
        #expect(ModelRecommendation.recommended(forMemory: 64_000_000_000).chatModel == "gemma4:31b")
        #expect(ModelRecommendation.recommended(forMemory: 8_000_000_000).embeddingModel == "embeddinggemma")
        #expect(ModelRecommendation.recommended(forMemory: 8_000_000_000).chatApproxSizeGB == 4.3)
    }

    @Test("Pull commands cover both models")
    func pullCommandsCoverBothModels() {
        let recommendation = ModelRecommendation.recommended(forMemory: 16_000_000_000)
        #expect(recommendation.pullCommands.count == 2)
        #expect(recommendation.pullCommands.contains("ollama pull embeddinggemma"))
        #expect(recommendation.pullCommands.contains("ollama pull gemma4:12b"))
    }

    @Test("Loopback detection accepts only local hosts")
    func loopbackEnforcement() {
        #expect(LocalInferenceClient.isLoopback(URL(string: "http://127.0.0.1:11434")!))
        #expect(LocalInferenceClient.isLoopback(URL(string: "http://localhost:8080")!))
        #expect(LocalInferenceClient.isLoopback(URL(string: "http://[::1]:8080")!))
        #expect(LocalInferenceClient.isLoopback(URL(string: "http://studio.localhost:9000")!))

        #expect(!LocalInferenceClient.isLoopback(URL(string: "https://api.example.com")!))
        #expect(!LocalInferenceClient.isLoopback(URL(string: "http://127.0.0.1.example.com")!))
        #expect(!LocalInferenceClient.isLoopback(URL(string: "http://192.168.1.5:11434")!))
        #expect(!LocalInferenceClient.isLoopback(URL(string: "http://localhost.example.com")!))
    }

    @Test("A remote endpoint is rejected by the client")
    func remoteEndpointIsRejectedByClient() {
        let configuration = InferenceConfiguration(
            runtime: .ollama,
            endpoint: "https://api.example.com",
            embeddingModel: "embeddinggemma",
            chatModel: "gemma4:e2b-it-qat"
        )
        do {
            _ = try LocalInferenceClient(configuration: configuration)
            Issue.record("Expected the client to reject a remote endpoint.")
        } catch let error as InferenceError {
            #expect(error.errorDescription == InferenceError.remoteEndpoint.errorDescription)
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }
}

// MARK: - Streaming parsers

/// Intercepts URLSession requests so the streaming parsers can be tested
/// deterministically without a model runtime.
private final class StreamingStubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var contentType = "application/x-ndjson"

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
              let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: [
                    "Content-Type": Self.contentType,
                    "Content-Length": String(Self.body.count)
                ]
              ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("Streaming inference", .serialized)
struct StreamingInferenceTests {
    private func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StreamingStubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    @Test("Ollama NDJSON chunks become one answer")
    func ollamaNDJSONStreaming() async throws {
        StreamingStubURLProtocol.contentType = "application/x-ndjson"
        StreamingStubURLProtocol.body = Data("""
        {"message":{"role":"assistant","content":"Lum"},"done":false}
        {"message":{"role":"assistant","content":"ina"},"done":false}
        {"message":{"role":"assistant","content":""},"done":true}

        """.utf8)

        let configuration = InferenceConfiguration(
            runtime: .ollama,
            endpoint: "http://127.0.0.1:11434",
            embeddingModel: "embeddinggemma",
            chatModel: "test-chat"
        )
        let client = try LocalInferenceClient(configuration: configuration, session: session())
        let answer = try await client.completeChat(
            model: "test-chat",
            messages: [ChatPromptMessage(role: .user, content: "Say Lumina.")]
        )
        #expect(answer == "Lumina")
    }

    @Test("OpenAI-compatible SSE chunks become one answer")
    func openAISSEStreaming() async throws {
        StreamingStubURLProtocol.contentType = "text/event-stream"
        StreamingStubURLProtocol.body = Data("""
        data: {"choices":[{"delta":{"content":"Lum"}}]}

        data: {"choices":[{"delta":{"content":"ina"}}]}

        data: [DONE]

        """.utf8)

        let configuration = InferenceConfiguration(
            runtime: .openAICompatible,
            endpoint: "http://127.0.0.1:8080",
            embeddingModel: "embeddinggemma",
            chatModel: "test-chat"
        )
        let client = try LocalInferenceClient(configuration: configuration, session: session())
        let answer = try await client.completeChat(
            model: "test-chat",
            messages: [ChatPromptMessage(role: .user, content: "Say Lumina.")]
        )
        #expect(answer == "Lumina")
    }

    private func client(runtime: RuntimeKind, body: String) throws -> LocalInferenceClient {
        StreamingStubURLProtocol.contentType = runtime == .ollama ? "application/x-ndjson" : "text/event-stream"
        StreamingStubURLProtocol.body = Data(body.utf8)
        return try LocalInferenceClient(configuration: InferenceConfiguration(
            runtime: runtime, endpoint: "http://127.0.0.1:8080",
            embeddingModel: "test-embed", chatModel: "test-chat"
        ), session: session())
    }

    @Test("Clean EOF without a completion marker rejects the partial answer")
    func prematureChatEOF() async throws {
        for (runtime, body) in [
            (RuntimeKind.ollama, "{\"message\":{\"content\":\"partial\"},\"done\":false}\n"),
            (RuntimeKind.openAICompatible, "data: {\"choices\":[{\"delta\":{\"content\":\"partial\"}}]}\n\n")
        ] {
            let inference = try client(runtime: runtime, body: body)
            do {
                _ = try await inference.completeChat(model: "test-chat", messages: [
                    ChatPromptMessage(role: .user, content: "Synthetic")
                ])
                Issue.record("Premature EOF reported as success")
            } catch InferenceError.invalidResponse {
                // Expected.
            }
        }
    }

    @Test("OpenAI compatible finish_reason is a valid terminal marker")
    func compatibleFinishReason() async throws {
        let inference = try client(runtime: .openAICompatible, body:
            "data: {\"choices\":[{\"delta\":{\"content\":\"complete\"},\"finish_reason\":\"stop\"}]}\n\n")
        let answer = try await inference.completeChat(model: "test-chat", messages: [])
        #expect(answer == "complete")
    }

    @Test("A model pull requires success confirmation before Ready")
    func modelPullCompletion() async throws {
        let unfinished = try client(runtime: .ollama, body: "{\"status\":\"downloading\",\"completed\":1,\"total\":2}\n")
        var events: [PullProgress] = []
        do {
            for try await event in unfinished.pullModel("test-chat") { events.append(event) }
            Issue.record("Unfinished model pull reported as success")
        } catch InferenceError.invalidResponse {
            #expect(!events.contains { $0.phase == .complete })
        }
        let finished = try client(runtime: .ollama, body: "{\"status\":\"success\"}\n")
        var final: PullProgress?
        for try await event in finished.pullModel("test-chat") { final = event }
        #expect(final?.phase == .complete)
        #expect(final?.status == "Ready")
    }

    @Test("Cancelled chat collection cannot return success")
    func cancelledChatCollection() async throws {
        let inference = try client(runtime: .ollama, body: "{\"message\":{\"content\":\"synthetic\"},\"done\":true}\n")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await inference.completeChat(model: "test-chat", messages: [])
        }
        do {
            _ = try await task.value
            Issue.record("Cancelled completion returned success")
        } catch is CancellationError {
            // Expected.
        } catch let error as URLError where error.code == .cancelled {
            // Foundation can cancel the underlying task first.
        }
    }

    @Test("Download setup refuses missing installed models")
    func modelInstallVerification() throws {
        let installed = [LocalModel(name: "synthetic:latest", sizeBytes: 1, modifiedAt: nil,
            family: "", parameterSize: "", isEmbedding: false)]
        try AppModel.requireInstalled(["synthetic"], in: installed)
        #expect(throws: InferenceError.self) {
            try AppModel.requireInstalled(["synthetic", "missing"], in: installed)
        }
    }
}

// MARK: - Markdown blocks

@Suite("Markdown blocks")
struct MarkdownBlockTests {
    @Test("Headings, lists, tables, and code keep their structure")
    func blockStructure() {
        let source = """
        # Field notes

        A first line
        continues here.

        - one
        - two

        1. first
        2. second

        | Name | Value |
        | --- | --- |
        | A | 1 |

        ```swift
        let x = 1
        ```
        """
        let blocks = MarkdownBlock.parse(source)
        #expect(blocks.contains(.heading(level: 1, text: "Field notes")))
        #expect(blocks.contains(.paragraph("A first line continues here.")))
        #expect(blocks.contains(.bullets(["one", "two"])))
        #expect(blocks.contains(.numbered(["first", "second"])))
        #expect(blocks.contains(.table(header: ["Name", "Value"], rows: [["A", "1"]])))
        #expect(blocks.contains(.code("let x = 1")))
    }

    @Test("Quotes and rules do not swallow the next paragraph")
    func quoteAndRule() {
        let blocks = MarkdownBlock.parse("""
        > A private thought.
        > A second line.

        ---

        After the rule.
        """)
        #expect(blocks == [
            .quote("A private thought. A second line."),
            .rule,
            .paragraph("After the rule.")
        ])
    }
}

// MARK: - Search query construction

@Suite("Search query construction")
struct SearchQueryTests {
    @Test("Search terms are lowercased and deduplicated")
    func searchTermsAreDeduplicatedAndLowercased() {
        #expect(
            IndexStore.searchTerms(in: "Invoice invoice Q4, total: 42")
                == ["invoice", "q4", "total", "42"]
        )
    }

    @Test("FTS query joins quoted terms with OR")
    func ftsQueryUsesOrAndQuotesTerms() {
        #expect(
            IndexStore.ftsQuery(from: "quarterly invoice", exactPhrase: false)
                == "\"quarterly\" OR \"invoice\""
        )
    }

    @Test("Exact phrase mode quotes the whole phrase")
    func ftsQueryExactPhrase() {
        #expect(
            IndexStore.ftsQuery(from: "quarterly invoice", exactPhrase: true)
                == "\"quarterly invoice\""
        )
    }

    @Test("Exact phrase queries preserve repeated tokens")
    func exactPhrasePreservesRepeats() {
        #expect(IndexStore.ftsQuery(from: "very very good", exactPhrase: true) == "\"very very good\"")
        #expect(IndexStore.ftsQuery(from: "the, the fog", exactPhrase: true) == "\"the the fog\"")
        #expect(IndexStore.ftsQuery(from: "very very good", exactPhrase: false) == "\"good\"")
    }

    @Test("Embedded quotes are stripped")
    func ftsQueryEscapesEmbeddedQuotes() {
        #expect(
            IndexStore.ftsQuery(from: "say \"hello\"", exactPhrase: true)
                == "\"say hello\""
        )
    }

    @Test("Empty query produces no FTS query")
    func emptyQueryProducesNoFTSQuery() {
        #expect(IndexStore.ftsQuery(from: " — ", exactPhrase: false) == nil)
    }

    @Test("Stop words are omitted from keyword matching")
    func stopWordsAreOmitted() {
        #expect(
            IndexStore.meaningfulTerms(in: "What did the keeper record about the fog?")
                == ["keeper", "record", "fog"]
        )
        #expect(
            IndexStore.ftsQuery(from: "what did the keeper record", exactPhrase: false)
                == "\"keeper\" OR \"record\""
        )
        #expect(
            IndexStore.ftsQuery(from: "the fog", exactPhrase: true)
                == "\"the fog\""
        )
        #expect(
            IndexStore.ftsQuery(from: "what is the", exactPhrase: false) == nil
        )
    }
}

// MARK: - Semantic relevance

@Suite("Semantic relevance")
struct SemanticRelevanceTests {
    private func match(_ similarity: Double, id: Int64) -> SemanticMatch {
        SemanticMatch(
            chunkID: id,
            file: IndexedFile(
                id: id,
                folderID: nil,
                path: "/demo/\(id).txt",
                name: "\(id).txt",
                kind: .text,
                fileSize: 10,
                modifiedAt: Date(),
                indexedAt: Date(),
                pageCount: nil,
                duration: nil,
                thumbnailPath: nil,
                chunkCount: 1,
                isPinned: false,
                hasEmbeddings: true,
                errorMessage: nil
            ),
            text: "passage",
            locator: ContentLocator(),
            similarity: similarity
        )
    }

    @Test("Only the cluster near the best cosine survives")
    func keepsTopCluster() {
        let matches = [
            match(0.62, id: 1),
            match(0.57, id: 2),
            match(0.51, id: 3),
            match(0.34, id: 4)
        ]
        #expect(
            SearchService.relevantSemanticMatches(matches).map(\.chunkID) == [1, 2]
        )
        #expect(SearchService.relevantSemanticMatches([]).isEmpty)
        #expect(SearchService.relevantSemanticMatches([match(0, id: 1)]).isEmpty)
    }
}

// MARK: - Database

@Suite("Indexing pipeline")
final class IndexingPipelineTests {
    private let directory: URL
    private let store: IndexStore
    private let engine: IndexingEngine

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LuminaPipeline-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = try IndexStore(databaseURL: directory.appendingPathComponent("index.sqlite"))
        let thumbnails = directory.appendingPathComponent("thumbnails", isDirectory: true)
        try FileManager.default.createDirectory(at: thumbnails, withIntermediateDirectories: true)
        engine = IndexingEngine(store: store, thumbnailsDirectory: thumbnails)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    @Test("Plain text is indexed and searchable without a model")
    func indexesPlainTextWithoutModels() async throws {
        let folderURL = directory.appendingPathComponent("Docs", isDirectory: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        try """
        The lighthouse keeper records every ship that passes the point.
        The log mentions the Aurora on a foggy Tuesday.
        """.write(
            to: folderURL.appendingPathComponent("notes.txt"),
            atomically: true,
            encoding: .utf8
        )

        let folder = try await store.addFolder(path: folderURL.path, bookmark: nil)
        let configuration = InferenceConfiguration(
            runtime: .ollama,
            endpoint: "http://127.0.0.1:1",
            embeddingModel: "embeddinggemma",
            chatModel: "gemma4:e2b-it-qat"
        )

        let summary = await engine.run(
            folders: [folder],
            options: .default,
            configuration: configuration,
            force: true
        )

        #expect(summary.processed == 1)
        #expect(summary.failed == 0)
        #expect(!summary.warnings.isEmpty)
        let stats = try await store.stats()
        #expect(stats.fileCount == 1)
        #expect(stats.chunkCount >= 1)
        #expect(stats.embeddedChunkCount == 0)

        let hits = try await store.keywordSearch(query: "lighthouse", filters: SearchFilters())
        #expect(hits.count == 1)
        #expect(hits.first?.file.name == "notes.txt")

        let progress = await engine.snapshot()
        #expect(progress.phase == .idle)
    }

    @Test("Scanner recognizes known extensionless build files only with code enabled")
    func scannerRecognizesExtensionlessBuildFiles() async throws {
        let root = directory.appendingPathComponent("BuildFiles", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["Dockerfile", "Makefile", "README", "keep.txt"] {
            try "fixture content".write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let folder = try await store.addFolder(path: root.path, bookmark: nil)

        let enabled = try FileScanner.scan(folder: folder, rules: ExclusionRules(),
                                           maxFileSizeBytes: 1024, includeCode: true)
        #expect(Set(enabled.candidates.filter { $0.kind == .code }.map(\.name)) == Set(["Dockerfile", "Makefile"]))
        #expect(enabled.unsupported == 1)

        let disabled = try FileScanner.scan(folder: folder, rules: ExclusionRules(),
                                            maxFileSizeBytes: 1024, includeCode: false)
        #expect(disabled.candidates.map(\.name) == ["keep.txt"])

        let excluded = try FileScanner.scan(folder: folder, rules: ExclusionRules(userPatterns: ["Makefile"]),
                                            maxFileSizeBytes: 1024, includeCode: true)
        #expect(!excluded.candidates.contains { $0.name == "Makefile" })
    }

    @Test("Scanner skips sensitive names, dependency folders, and excluded patterns")
    func scannerHonorsExclusions() async throws {
        let folderURL = directory.appendingPathComponent("Mixed", isDirectory: true)
        let modules = folderURL.appendingPathComponent("node_modules", isDirectory: true)
        try FileManager.default.createDirectory(at: modules, withIntermediateDirectories: true)
        try "Lighthouse notes stay searchable.".write(
            to: folderURL.appendingPathComponent("keep.md"),
            atomically: true,
            encoding: .utf8
        )
        try "Dependency noise should never enter the index.".write(
            to: modules.appendingPathComponent("package.txt"),
            atomically: true,
            encoding: .utf8
        )
        try "credentials".write(
            to: folderURL.appendingPathComponent("credentials.json"),
            atomically: true,
            encoding: .utf8
        )
        try "excluded".write(
            to: folderURL.appendingPathComponent("draft.psd"),
            atomically: true,
            encoding: .utf8
        )

        let folder = try await store.addFolder(path: folderURL.path, bookmark: nil)
        let configuration = InferenceConfiguration(
            runtime: .ollama,
            endpoint: "http://127.0.0.1:1",
            embeddingModel: "embeddinggemma",
            chatModel: "gemma4:e2b-it-qat"
        )
        var options = IndexingOptions.default
        options.excludedPatterns = ["*.psd"]

        let summary = await engine.run(
            folders: [folder],
            options: options,
            configuration: configuration,
            force: true
        )

        #expect(summary.processed == 1)
        let files = try await store.recentFiles(limit: 20)
        #expect(files.count == 1)
        #expect(files.first?.name == "keep.md")
        let noise = try await store.keywordSearch(query: "dependency", filters: SearchFilters())
        #expect(noise.isEmpty)
    }
}

// MARK: - Opt-in live runtime

/// Run with `LUMINA_LIVE_OLLAMA=1 ./scripts/test.sh` to check the real
/// onboarding path against an Ollama instance on this Mac. Skipped by default
/// so the suite stays deterministic on machines without a local runtime.
@Suite("Live Ollama", .enabled(if: ProcessInfo.processInfo.environment["LUMINA_LIVE_OLLAMA"] == "1"))
struct LiveOllamaTests {
    @Test("Onboarding sees the runtime and its installed models")
    func onboardingSeesRuntimeAndModels() async throws {
        let configuration = InferenceConfiguration(
            runtime: .ollama,
            endpoint: "http://127.0.0.1:11434",
            embeddingModel: "embeddinggemma",
            chatModel: "gemma4:e2b-it-qat"
        )
        let client = try LocalInferenceClient(configuration: configuration)
        let version = try await client.health()
        #expect(version?.isEmpty == false)

        let models = try await client.listModels()
        #expect(!models.isEmpty)
        #expect(models.contains { !$0.isEmbedding })
        #expect(models.allSatisfy { $0.sizeBytes >= 0 })

        let snapshot = await RuntimeDiscovery.snapshot(configuration: configuration)
        #expect(snapshot.isReachable)
        #expect(snapshot.error == nil)
        #expect(!snapshot.models.isEmpty)
    }

    @Test("Local embeddings power semantic indexing end to end")
    func localEmbeddingsPowerSemanticIndexing() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LuminaLive-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = try IndexStore(databaseURL: directory.appendingPathComponent("index.sqlite"))
        let thumbnails = directory.appendingPathComponent("thumbnails", isDirectory: true)
        try FileManager.default.createDirectory(at: thumbnails, withIntermediateDirectories: true)
        let engine = IndexingEngine(store: store, thumbnailsDirectory: thumbnails)

        let folderURL = directory.appendingPathComponent("Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        try """
        The Aurora passed the lighthouse on a foggy Tuesday.
        The keeper logged the time, the cargo, and the tide.
        """.write(
            to: folderURL.appendingPathComponent("notes.txt"),
            atomically: true,
            encoding: .utf8
        )

        let folder = try await store.addFolder(path: folderURL.path, bookmark: nil)
        let configuration = InferenceConfiguration(
            runtime: .ollama,
            endpoint: "http://127.0.0.1:11434",
            embeddingModel: "embeddinggemma",
            chatModel: "gemma4:e2b-it-qat"
        )

        let summary = await engine.run(
            folders: [folder],
            options: .default,
            configuration: configuration,
            force: true
        )
        #expect(summary.failed == 0)
        #expect(summary.processed == 1)

        let stats = try await store.stats()
        #expect(stats.fileCount == 1)
        #expect(stats.embeddedChunkCount >= 1)

        let client = try LocalInferenceClient(configuration: configuration)
        let vectors = try await client.embed(
            texts: ["a ship passing the lighthouse at night"],
            model: "embeddinggemma"
        )
        let query = try #require(vectors.first)
        #expect(!query.isEmpty)

        let hits = try await store.semanticSearch(
            queryVector: query,
            model: LocalInferenceClient.canonicalModelName("embeddinggemma"),
            filters: SearchFilters()
        )
        #expect(hits.contains { $0.file.name == "notes.txt" })
    }

    @Test("A grounded answer streams from a local chat model")
    func groundedAnswerStreams() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LuminaLiveChat-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = try IndexStore(databaseURL: directory.appendingPathComponent("index.sqlite"))
        let thumbnails = directory.appendingPathComponent("thumbnails", isDirectory: true)
        try FileManager.default.createDirectory(at: thumbnails, withIntermediateDirectories: true)
        let engine = IndexingEngine(store: store, thumbnailsDirectory: thumbnails)

        let folderURL = directory.appendingPathComponent("Logs", isDirectory: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        try """
        On 14 October, the keeper lit the lantern at 04:10.
        The aurora watch that night recorded a KP index of 6.
        """.write(
            to: folderURL.appendingPathComponent("keeper.txt"),
            atomically: true,
            encoding: .utf8
        )

        let folder = try await store.addFolder(path: folderURL.path, bookmark: nil)
        let base = InferenceConfiguration(
            runtime: .ollama,
            endpoint: "http://127.0.0.1:11434",
            embeddingModel: "embeddinggemma",
            chatModel: "gemma4:e2b-it-qat"
        )
        let summary = await engine.run(
            folders: [folder],
            options: .default,
            configuration: base,
            force: true
        )
        #expect(summary.failed == 0)

        let models = try await LocalInferenceClient(configuration: base).listModels()
        let chatModel = try #require(
            models.first { $0.name == "gemma4:e2b-it-qat" }
                ?? models.first { !$0.isEmbedding && $0.sizeBytes < 6_000_000_000 },
            "Install gemma4:e2b-it-qat or another chat model under 6 GB to run this test."
        )
        let configuration = InferenceConfiguration(
            runtime: .ollama,
            endpoint: "http://127.0.0.1:11434",
            embeddingModel: "embeddinggemma",
            chatModel: chatModel.name
        )

        let rag = RAGService(store: store)
        let request = await rag.prepare(
            question: "When did the keeper light the lantern, and what was the KP index?",
            mode: .answer,
            history: [],
            configuration: configuration
        )
        #expect(request.hasSources)
        #expect(!request.citations.isEmpty)

        var answer = ""
        for try await token in try await rag.stream(request, configuration: configuration) {
            answer += token
        }
        #expect(!answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        let normalized = answer.lowercased()
        #expect(normalized.contains("04:10") || normalized.contains("4:10"))
        #expect(normalized.contains("6") || normalized.contains("six"))
    }
}

// MARK: - Database

@Suite("Index store")
final class IndexStoreTests {
    private let directory: URL
    private let store: IndexStore

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LuminaTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = try IndexStore(databaseURL: directory.appendingPathComponent("index.sqlite"))
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    @Test("Exact phrase FTS excludes a file with only one occurrence of a repeated word")
    func repeatedWordPhraseSearch() async throws {
        let folder = try await store.addFolder(path: directory.path, bookmark: nil)
        let match = try await saveFile(
            folderID: folder.id, name: "Repeated.txt", kind: .text, text: "This is very very good."
        )
        _ = try await saveFile(
            folderID: folder.id, name: "Ordinary.txt", kind: .text, text: "This is very good."
        )
        var filters = SearchFilters()
        filters.exactPhrase = true
        let hits = try await store.keywordSearch(query: "very very good", filters: filters)
        #expect(hits.map { $0.file.id } == [match])
    }

    @Test("Exact phrase is enforced through the actual search service")
    func exactPhraseSearchServiceFiltersFallbacks() async throws {
        let folder = try await store.addFolder(path: directory.path, bookmark: nil)
        let matching = try await saveFile(
            folderID: folder.id, name: "Evidence.txt", kind: .text,
            text: "The thick fog covers the harbor."
        )
        let partialName = try await saveFile(
            folderID: folder.id, name: "Fog.txt", kind: .text,
            text: "The harbor is clear; nothing else here."
        )
        let service = SearchService(store: store)
        // Deliberately invalid endpoint must not be consulted in exact mode.
        let configured = InferenceConfiguration(
            runtime: .ollama, endpoint: "invalid endpoint",
            embeddingModel: "synthetic-model", chatModel: ""
        )
        var filters = SearchFilters()
        filters.exactPhrase = true
        let exact = await service.search(
            query: "thick fog", filters: filters, configuration: configured
        )
        #expect(exact.hits.map { $0.file.id } == [matching])
        #expect(!exact.semanticUsed)
        #expect(exact.warning == nil)
        // Ordinary search retains the model-free filename fallback.
        var noModel = configured
        noModel.embeddingModel = ""
        let ordinary = await service.search(
            query: "thick fog", filters: SearchFilters(), configuration: noModel
        )
        #expect(Set(ordinary.hits.map { $0.file.id }) == Set([matching, partialName]))
    }

    @Test("Keyword, semantic, filename, and filtered search work together")
    func keywordSemanticAndFilenameSearch() async throws {
        let folder = try await store.addFolder(
            path: directory.appendingPathComponent("Documents").path,
            bookmark: nil
        )
        let invoiceID = try await saveFile(
            folderID: folder.id,
            name: "Invoice Q4.pdf",
            kind: .pdf,
            text: "Quarterly invoice total is 1,240 dollars and payment is due Friday.",
            embedding: [1, 0, 0],
            model: "test-embed",
            page: 2
        )
        _ = try await saveFile(
            folderID: folder.id,
            name: "Budget notes.txt",
            kind: .text,
            text: "The budget draft mentions travel and a new laptop.",
            embedding: [0, 1, 0],
            model: "test-embed"
        )
        _ = try await saveFile(
            folderID: folder.id,
            name: "Field Recording.m4a",
            kind: .audio,
            text: "Wind across the dune grass.",
            embedding: [0, 0, 1],
            model: "test-embed"
        )

        let keyword = try await store.keywordSearch(query: "invoice", filters: SearchFilters())
        #expect(keyword.count == 1)
        #expect(keyword.first?.file.id == invoiceID)
        #expect(keyword.first?.locator.page == 2)
        #expect(
            keyword.first?.snippet.contains("[[invoice]]") == true
                || keyword.first?.snippet.contains("[[Invoice]]") == true
        )

        let semantic = try await store.semanticSearch(
            queryVector: [1, 0, 0],
            model: "test-embed",
            filters: SearchFilters()
        )
        #expect(semantic.count == 1)
        #expect(semantic.first?.file.id == invoiceID)
        #expect(abs((semantic.first?.similarity ?? 0) - 1) < 0.0001)

        let filenames = try await store.filenameMatches(query: "budget", filters: SearchFilters())
        #expect(filenames.count == 1)
        #expect(filenames.first?.kind == .text)

        // "4a" must not match the ".m4a" extension when longer terms exist.
        let shortToken = try await store.filenameMatches(
            query: "budget 4a",
            filters: SearchFilters()
        )
        #expect(shortToken.map(\.name) == ["Budget notes.txt"])

        let filtered = try await store.keywordSearch(
            query: "invoice",
            filters: SearchFilters(kinds: [.text])
        )
        #expect(filtered.isEmpty)
    }

    @Test("Folder and date filters narrow keyword results")
    func folderAndDateFilters() async throws {
        let folder = try await store.addFolder(
            path: directory.appendingPathComponent("Notes").path,
            bookmark: nil
        )
        let fileID = try await saveFile(
            folderID: folder.id,
            name: "Meeting notes.txt",
            kind: .text,
            text: "Decisions from the planning meeting."
        )

        let inFolder = try await store.keywordSearch(
            query: "meeting",
            filters: SearchFilters(folderIDs: [folder.id])
        )
        #expect(inFolder.first?.file.id == fileID)

        let otherFolder = try await store.keywordSearch(
            query: "meeting",
            filters: SearchFilters(folderIDs: [folder.id + 999])
        )
        #expect(otherFolder.isEmpty)

        let future = try await store.keywordSearch(
            query: "meeting",
            filters: SearchFilters(dateFrom: Date().addingTimeInterval(3_600))
        )
        #expect(future.isEmpty)
    }

    @Test("Pins, notes, conversations, stats, and timeline persist")
    func statsPinsNotesAndConversations() async throws {
        let folder = try await store.addFolder(
            path: directory.appendingPathComponent("Mixed").path,
            bookmark: nil
        )
        let fileID = try await saveFile(
            folderID: folder.id,
            name: "Plan.md",
            kind: .code,
            text: "Ship the local search index this week."
        )

        _ = try await store.togglePin(fileID: fileID)
        let pinned = try await store.pinnedFiles()
        #expect(pinned.first?.id == fileID)

        let note = try await store.addNote(fileID: fileID, text: "Follow up with the team.")
        let notes = try await store.notes(forFileID: fileID)
        #expect(notes.first?.id == note.id)
        #expect(notes.first?.file?.name == "Plan.md")

        let conversation = try await store.createConversation(mode: .answer)
        let user = try await store.appendMessage(
            conversationID: conversation.id,
            role: .user,
            content: "What is planned?"
        )
        #expect(!user.content.isEmpty)
        _ = try await store.appendMessage(
            conversationID: conversation.id,
            role: .assistant,
            content: "The local search index ships this week [1].",
            citations: []
        )

        let messages = try await store.messages(conversationID: conversation.id)
        #expect(messages.count == 2)
        #expect(messages.last?.role == .assistant)

        let stats = try await store.stats()
        #expect(stats.fileCount == 1)
        #expect(stats.folderCount == 1)

        let timeline = try await store.timeline()
        #expect(timeline.contains { $0.kind == .note })
        #expect(timeline.contains { $0.kind == .conversation })
    }

    @Test("Resetting the index clears derived content and keeps selected folders and originals")
    func resetIndexKeepsFolders() async throws {
        let folder = try await store.addFolder(
            path: directory.appendingPathComponent("Keep").path,
            bookmark: nil
        )
        let original = directory.appendingPathComponent("Disposable.txt")
        let originalText = "Temporary searchable content."
        try originalText.write(to: original, atomically: true, encoding: .utf8)
        let fileID = try await saveFile(
            folderID: folder.id,
            name: "Disposable.txt",
            kind: .text,
            text: originalText,
            embedding: [1, 0],
            model: "test-embedding"
        )
        _ = try await store.togglePin(fileID: fileID)
        _ = try await store.addNote(fileID: fileID, text: "Linked note")
        _ = try await store.addNote(fileID: nil, text: "Standalone note")
        let conversation = try await store.createConversation(mode: .answer)
        let citation = Citation(
            chunkID: 1, fileID: fileID, fileName: "Disposable.txt",
            filePath: original.path, kind: .text, locator: ContentLocator(),
            quote: originalText, relevance: 1
        )
        _ = try await store.appendMessage(
            conversationID: conversation.id,
            role: .assistant,
            content: "Synthetic response [1]",
            citations: [citation]
        )
        let before = try await store.messages(conversationID: conversation.id)
        #expect(before.first?.citations.count == 1)

        try await store.resetIndex()
        let stats = try await store.stats()
        #expect(stats.fileCount == 0)
        #expect(stats.chunkCount == 0)
        #expect(stats.embeddedChunkCount == 0)
        let notes = try await store.notes()
        let conversations = try await store.conversations()
        let messages = try await store.messages(conversationID: conversation.id)
        let pinned = try await store.pinnedFiles()
        let hits = try await store.keywordSearch(query: "searchable", filters: SearchFilters())
        #expect(notes.isEmpty)
        #expect(conversations.isEmpty)
        #expect(messages.isEmpty)
        #expect(pinned.isEmpty)
        #expect(hits.isEmpty)
        let folders = try await store.folders()
        #expect(folders.count == 1)
        #expect(folders.first?.id == folder.id)
        let preserved = try String(contentsOf: original, encoding: .utf8)
        #expect(preserved == originalText)
    }

    @Test("Erasing all content clears files, folders, notes, and conversations")
    func eraseAllContentClearsEverything() async throws {
        let folder = try await store.addFolder(
            path: directory.appendingPathComponent("Erase").path,
            bookmark: nil
        )
        _ = try await saveFile(
            folderID: folder.id,
            name: "Gone.txt",
            kind: .text,
            text: "This should disappear."
        )
        _ = try await store.addNote(fileID: nil, text: "A private note.")
        let conversation = try await store.createConversation(mode: .summarize)
        _ = try await store.appendMessage(
            conversationID: conversation.id,
            role: .user,
            content: "Hello"
        )

        try await store.eraseAllContent()

        let stats = try await store.stats()
        #expect(stats.fileCount == 0)
        let folders = try await store.folders()
        let notes = try await store.notes()
        let conversations = try await store.conversations()
        #expect(folders.isEmpty)
        #expect(notes.isEmpty)
        #expect(conversations.isEmpty)
    }

    private func saveFile(
        folderID: Int64,
        name: String,
        kind: ContentKind,
        text: String,
        embedding: [Float]? = nil,
        model: String? = nil,
        page: Int? = nil
    ) async throws -> Int64 {
        let input = FileWriteInput(
            folderID: folderID,
            path: directory.appendingPathComponent(name).path,
            name: name,
            kind: kind,
            fileSize: Int64(text.count),
            modifiedAt: Date(),
            pageCount: page,
            duration: nil,
            thumbnailPath: nil,
            featurePrint: nil,
            embeddingModel: model
        )
        return try await store.saveFile(input, chunks: [
            ChunkWriteInput(
                index: 0,
                text: text,
                locator: ContentLocator(page: page),
                embedding: embedding.map(VectorMath.normalized)
            )
        ])
    }
}

// MARK: - Chat request ownership

/// Intentionally suspends selected preparation calls even after cancellation,
/// exposing late-completion races without a real model server.
private actor ControlledRAGService: RAGServing {
    private let blocked: Set<String>
    private var waiting: [String: CheckedContinuation<Void, Never>] = [:]
    private var continuations: [String: AsyncThrowingStream<String, Error>.Continuation] = [:]
    private var histories: [String: [ChatMessage]] = [:]

    init(blocked: Set<String>) { self.blocked = blocked }

    func prepare(question: String, mode: ChatMode, history: [ChatMessage],
                 configuration: InferenceConfiguration) async -> RAGRequest {
        histories[question] = history
        if blocked.contains(question) {
            await withCheckedContinuation { continuation in
                waiting[question] = continuation
            }
        }
        let file = IndexedFile(
            id: 1, folderID: nil, path: "/synthetic/test.txt", name: "test.txt",
            kind: .text, fileSize: 10, modifiedAt: Date(), indexedAt: Date(),
            pageCount: nil, duration: nil, thumbnailPath: nil, chunkCount: 1,
            isPinned: false, hasEmbeddings: false, errorMessage: nil
        )
        let hit = SearchHit(
            id: 1, file: file, snippet: "Sample", fullText: "Sample",
            locator: ContentLocator(), semanticScore: nil, keywordScore: nil,
            score: 1, matchCount: 1, isExactNameMatch: false
        )
        return RAGRequest(
            sources: [hit], citations: [hit.citation],
            messages: [ChatPromptMessage(role: .user, content: question)], warning: nil
        )
    }

    func stream(_ request: RAGRequest,
                configuration: InferenceConfiguration) async throws -> AsyncThrowingStream<String, Error> {
        let key = request.messages.last?.content ?? ""
        let pair = AsyncThrowingStream<String, Error>.makeStream()
        continuations[key] = pair.continuation
        return pair.stream
    }

    func history(for question: String) -> [ChatMessage] { histories[question] ?? [] }
    func isWaiting(_ question: String) -> Bool { waiting[question] != nil }
    func isStreaming(_ question: String) -> Bool { continuations[question] != nil }
    func release(_ question: String) { waiting.removeValue(forKey: question)?.resume() }
    func yield(_ token: String, for question: String) { continuations[question]?.yield(token) }
    func finish(_ question: String) { continuations.removeValue(forKey: question)?.finish() }

    func releaseAll() {
        for continuation in waiting.values { continuation.resume() }
        waiting.removeAll()
        for continuation in continuations.values { continuation.finish() }
        continuations.removeAll()
    }
}

@MainActor
@Suite("Chat request ownership")
struct ChatOwnershipTests {
    private func waitUntil(_ predicate: @MainActor () async -> Bool) async -> Bool {
        for _ in 0..<300 {
            if await predicate() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    private func makeModel(service: ControlledRAGService) throws -> (AppModel, URL, UserDefaults, String) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LuminaChatTests-\(UUID().uuidString)", isDirectory: true)
        let suite = "LuminaChatTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let model = try AppModel(supportDirectory: directory, defaults: defaults, ragService: service)
        return (model, directory, defaults, suite)
    }

    @Test("New conversation isolates late cancellation from the replacement stream")
    func newConversationIsolatesCancelledRequest() async throws {
        let service = ControlledRAGService(blocked: ["First"])
        let (model, directory, defaults, suite) = try makeModel(service: service)
        defer {
            Task { await service.releaseAll() }
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        model.sendMessage("First")
        let firstWaiting = await waitUntil { await service.isWaiting("First") }
        try #require(firstWaiting)
        let first = try #require(model.activeConversation)

        model.newConversation()
        model.sendMessage("Second")
        let secondStarted = await waitUntil { await service.isStreaming("Second") }
        try #require(secondStarted)
        let second = try #require(model.activeConversation)
        await service.yield("Second partial", for: "Second")
        let partialShown = await waitUntil { model.streamingText == "Second partial" }
        try #require(partialShown)

        await service.release("First")
        let firstStopped = await waitUntil {
            model.conversations.first(where: { $0.id == first.id })?.messageCount == 2
        }
        try #require(firstStopped)
        #expect(model.activeConversation?.id == second.id)
        #expect(model.isStreaming)
        #expect(model.streamingText == "Second partial")
        #expect(model.chatMessages.allSatisfy { $0.conversationID == second.id })

        await service.yield(" answer", for: "Second")
        await service.finish("Second")
        let secondFinished = await waitUntil { !model.isStreaming }
        try #require(secondFinished)
        #expect(model.chatMessages.last?.content == "Second partial answer")
        await model.selectConversation(first)
        #expect(model.chatMessages.map(\.content) == ["First", "Stopped."])
    }

    @Test("Selecting another conversation isolates cancelled preparation and new sends")
    func selectingConversationIsolatesCancelledRequest() async throws {
        let service = ControlledRAGService(blocked: ["Delayed"])
        let (model, directory, defaults, suite) = try makeModel(service: service)
        defer {
            Task { await service.releaseAll() }
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        model.sendMessage("Seed")
        let seedStarted = await waitUntil { await service.isStreaming("Seed") }
        try #require(seedStarted)
        await service.yield("Seed response", for: "Seed")
        await service.finish("Seed")
        let seedFinished = await waitUntil { !model.isStreaming }
        try #require(seedFinished)
        let seed = try #require(model.activeConversation)

        model.newConversation()
        model.sendMessage("Delayed")
        let delayedWaiting = await waitUntil { await service.isWaiting("Delayed") }
        try #require(delayedWaiting)
        let delayed = try #require(model.activeConversation)
        await model.selectConversation(seed)
        model.sendMessage("Continuation")
        let continuationStarted = await waitUntil { await service.isStreaming("Continuation") }
        try #require(continuationStarted)
        await service.yield("New response", for: "Continuation")
        let newResponseShown = await waitUntil { model.streamingText == "New response" }
        try #require(newResponseShown)

        await service.release("Delayed")
        let delayedStopped = await waitUntil {
            model.conversations.first(where: { $0.id == delayed.id })?.messageCount == 2
        }
        try #require(delayedStopped)
        #expect(model.isStreaming)
        #expect(model.streamingText == "New response")
        #expect(model.chatMessages.allSatisfy { $0.conversationID == seed.id })
        await service.finish("Continuation")
        let continuationFinished = await waitUntil { !model.isStreaming }
        try #require(continuationFinished)
        #expect(model.chatMessages.last?.content == "New response")
        await model.selectConversation(delayed)
        #expect(model.chatMessages.map(\.content) == ["Delayed", "Stopped."])
    }

    @Test("Reopening a conversation waits for its retired response before follow-up")
    func reselectWaitsForRetiredResponse() async throws {
        let service = ControlledRAGService(blocked: ["First"])
        let (model, directory, defaults, suite) = try makeModel(service: service)
        defer {
            Task { await service.releaseAll() }
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        model.sendMessage("First")
        let firstWaiting = await waitUntil { await service.isWaiting("First") }
        try #require(firstWaiting)
        let first = try #require(model.activeConversation)
        model.newConversation()

        let selecting = Task { @MainActor in await model.selectConversation(first) }
        let loading = await waitUntil { model.isLoadingConversation }
        try #require(loading)
        #expect(model.activeConversation?.id == first.id)
        model.sendMessage("Should not send while loading")
        #expect(!model.isStreaming)

        await service.release("First")
        await selecting.value
        #expect(!model.isLoadingConversation)
        #expect(model.chatMessages.map(\.content) == ["First", "Stopped."])

        model.sendMessage("Follow-up")
        let started = await waitUntil { await service.isStreaming("Follow-up") }
        try #require(started)
        let history = await service.history(for: "Follow-up")
        #expect(history.map(\.content) == ["First", "Stopped."])
        await service.yield("Follow-up answer", for: "Follow-up")
        await service.finish("Follow-up")
        let finished = await waitUntil { !model.isStreaming }
        try #require(finished)
        #expect(model.chatMessages.last?.content == "Follow-up answer")
    }

    @Test("A failed privacy reset still settles a cancelled chat stream")
    func failedResetDoesNotLeaveChatBusy() async throws {
        let service = ControlledRAGService(blocked: [])
        let (model, directory, defaults, suite) = try makeModel(service: service)
        defer {
            Task { await service.releaseAll() }
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        model.sendMessage("Reset failure")
        let started = await waitUntil { await service.isStreaming("Reset failure") }
        try #require(started)
        await service.yield("Partial", for: "Reset failure")
        let partialShown = await waitUntil { model.streamingText == "Partial" }
        try #require(partialShown)

        // Force a transactional reset failure only in this disposable fixture.
        let db = try SQLiteDatabase(url: directory.appendingPathComponent("lumina.sqlite"))
        try db.execute("""
            CREATE TRIGGER reject_test_reset BEFORE DELETE ON messages
            BEGIN SELECT RAISE(ABORT, 'synthetic reset failure'); END;
            """)
        await model.resetIndex()
        #expect(model.errorBanner != nil)
        #expect(!model.isStreaming)
        #expect(!model.isLoadingConversation)
        #expect(model.streamingText.isEmpty)
        #expect(model.chatMessages.last?.content.contains("Stopped.") == true)
        #expect(try db.scalarInt("SELECT COUNT(*) FROM conversations") == 1)
    }

    @Test("Privacy reset drains retired and current chat writers")
    func resetDrainsChatWriters() async throws {
        let service = ControlledRAGService(blocked: ["Retired", "Current"])
        let (model, directory, defaults, suite) = try makeModel(service: service)
        defer {
            Task { await service.releaseAll() }
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        model.sendMessage("Retired")
        let retiredWaiting = await waitUntil { await service.isWaiting("Retired") }
        try #require(retiredWaiting)
        model.newConversation()
        model.sendMessage("Current")
        let currentWaiting = await waitUntil { await service.isWaiting("Current") }
        try #require(currentWaiting)
        let reset = Task { @MainActor in await model.resetIndex() }
        await Task.yield()
        await service.release("Retired")
        await service.release("Current")
        await reset.value
        #expect(model.conversations.isEmpty)
        #expect(model.chatMessages.isEmpty)
        #expect(model.chatSources.isEmpty)
        #expect(model.activeConversation == nil)
        let store = try IndexStore(databaseURL: directory.appendingPathComponent("lumina.sqlite"))
        let conversations = try await store.conversations()
        #expect(conversations.isEmpty)
    }
}

// MARK: - Indexing cancellation

private actor SuspendedEmbeddingService: IndexingEmbeddingServing {
    private var waiter: CheckedContinuation<Void, Never>?
    private var released = false

    func hasModel(_ name: String) async throws -> Bool { true }
    func embed(texts: [String], model: String) async throws -> [[Float]] {
        if !released {
            await withCheckedContinuation { continuation in waiter = continuation }
        }
        throw URLError(.cancelled)
    }
    func isWaiting() -> Bool { waiter != nil }
    func release() {
        released = true
        waiter?.resume()
        waiter = nil
    }
}

private struct SuccessfulEmbeddingService: IndexingEmbeddingServing {
    func hasModel(_ name: String) async throws -> Bool { true }
    func embed(texts: [String], model: String) async throws -> [[Float]] {
        texts.map { _ in [1, 0] }
    }
}

private struct FailingEmbeddingService: IndexingEmbeddingServing {
    func hasModel(_ name: String) async throws -> Bool { true }
    func embed(texts: [String], model: String) async throws -> [[Float]] {
        throw InferenceError.invalidResponse("Synthetic model failure")
    }
}

@Suite("Indexing cancellation")
struct IndexingCancellationTests {
    private let configuration = InferenceConfiguration(
        runtime: .ollama, endpoint: "invalid-test-endpoint",
        embeddingModel: "embeddinggemma", chatModel: "unused"
    )

    @Test("Cancellation in final file does not replace existing content or vectors")
    func cancellationPreservesExistingFile() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LuminaCancelTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceDirectory = directory.appendingPathComponent("Sources", isDirectory: true)
        let thumbnails = directory.appendingPathComponent("Thumbnails", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: thumbnails, withIntermediateDirectories: true)
        let source = sourceDirectory.appendingPathComponent("Document.txt")
        try "Existing vector-backed passage.".write(to: source, atomically: true, encoding: .utf8)
        let store = try IndexStore(databaseURL: directory.appendingPathComponent("index.sqlite"))
        let folder = try await store.addFolder(path: sourceDirectory.path, bookmark: nil)
        // Seed with the same real scanner as the replacement run. Foundation
        // can canonicalize temporary-directory paths differently from a
        // manually constructed URL on macOS.
        let seedEngine = IndexingEngine(store: store, thumbnailsDirectory: thumbnails,
                                        embeddingService: SuccessfulEmbeddingService())
        let seeded = await seedEngine.run(folders: [folder], options: .default,
                                          configuration: configuration, force: true)
        #expect(seeded.processed == 1)
        let originalFiles = try await store.libraryFiles()
        let id = try #require(originalFiles.first?.id)
        let before = try await store.stats()
        #expect(before.embeddedChunkCount == 1)
        try "Replacement text for the synthetic fixture.".write(to: source, atomically: true, encoding: .utf8)
        let service = SuspendedEmbeddingService()
        defer { Task { await service.release() } }
        let engine = IndexingEngine(store: store, thumbnailsDirectory: thumbnails, embeddingService: service)
        let task = Task {
            await engine.run(folders: [folder], options: .default, configuration: configuration, force: true)
        }
        var waiting = false
        for _ in 0..<300 {
            if await service.isWaiting() { waiting = true; break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        task.cancel()
        await service.release()
        let summary = await task.value
        try #require(waiting)
        #expect(summary.cancelled)
        #expect(summary.processed == 0)
        let progress = await engine.snapshot()
        #expect(progress.phase == .cancelled)
        let chunks = try await store.chunks(forFileID: id)
        #expect(chunks.map(\.text) == ["Existing vector-backed passage."])
        let stats = try await store.stats()
        #expect(stats.embeddedChunkCount == 1)
    }

    @Test("Model failure still saves keyword-indexed text")
    func embeddingOutageFallsBackToKeywordIndex() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LuminaOutageTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceDirectory = directory.appendingPathComponent("Sources", isDirectory: true)
        let thumbnails = directory.appendingPathComponent("Thumbnails", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: thumbnails, withIntermediateDirectories: true)
        try "Fallback searchable text.".write(to: sourceDirectory.appendingPathComponent("Notes.txt"),
                                             atomically: true, encoding: .utf8)
        let store = try IndexStore(databaseURL: directory.appendingPathComponent("index.sqlite"))
        let folder = try await store.addFolder(path: sourceDirectory.path, bookmark: nil)
        let engine = IndexingEngine(store: store, thumbnailsDirectory: thumbnails,
                                    embeddingService: FailingEmbeddingService())
        let summary = await engine.run(folders: [folder], options: .default,
                                       configuration: configuration, force: true)
        #expect(!summary.cancelled)
        #expect(summary.processed == 1)
        #expect(!summary.warnings.isEmpty)
        let hits = try await store.keywordSearch(query: "searchable", filters: SearchFilters())
        #expect(hits.count == 1)
        let stats = try await store.stats()
        #expect(stats.embeddedChunkCount == 0)
    }
}

// MARK: - Exclusion reconciliation

private struct NoEmbeddingService: IndexingEmbeddingServing {
    func hasModel(_ name: String) async throws -> Bool { false }
    func embed(texts: [String], model: String) async throws -> [[Float]] {
        throw InferenceError.modelMissing(model)
    }
}

@Suite("Exclusion reconciliation")
struct ExclusionReconciliationTests {
    private let configuration = InferenceConfiguration(
        runtime: .ollama, endpoint: "invalid-test-endpoint",
        embeddingModel: "embeddinggemma", chatModel: "unused"
    )

    private func fixture() throws -> (URL, URL, IndexStore, IndexingEngine) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LuminaExclusionTests-\(UUID().uuidString)", isDirectory: true)
        let docs = root.appendingPathComponent("Documents", isDirectory: true)
        let thumbnails = root.appendingPathComponent("Thumbnails", isDirectory: true)
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: thumbnails, withIntermediateDirectories: true)
        let store = try IndexStore(databaseURL: root.appendingPathComponent("index.sqlite"))
        let engine = IndexingEngine(store: store, thumbnailsDirectory: thumbnails,
                                    embeddingService: NoEmbeddingService())
        return (root, docs, store, engine)
    }

    @Test("New name and size exclusions remove old searchable rows without deleting originals")
    func exclusionsRemoveIndexedContent() async throws {
        let (root, docs, store, engine) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let sample = docs.appendingPathComponent("sample.txt")
        let small = docs.appendingPathComponent("keep.txt")
        try "Previously searchable sample content.".write(to: sample, atomically: true, encoding: .utf8)
        try "Keep".write(to: small, atomically: true, encoding: .utf8)
        let folder = try await store.addFolder(path: docs.path, bookmark: nil)
        let first = await engine.run(folders: [folder], options: .default,
                                     configuration: configuration, force: true)
        #expect(first.processed == 2)
        var options = IndexingOptions.default
        options.excludedPatterns = ["sample.txt"]
        let excluded = await engine.run(folders: [folder], options: options,
                                        configuration: configuration, force: false)
        #expect(excluded.removed == 1)
        let excludedHits = try await store.keywordSearch(query: "sample", filters: SearchFilters())
        #expect(excludedHits.isEmpty)
        #expect(FileManager.default.fileExists(atPath: sample.path))
        let remaining = try await store.libraryFiles()
        #expect(remaining.map(\.name) == ["keep.txt"])

        // Removing an exclusion restores eligibility; then a smaller maximum
        // file size should retire that same material again.
        _ = await engine.run(folders: [folder], options: .default,
                             configuration: configuration, force: false)
        options = .default
        options.maxFileSizeBytes = 8
        let oversized = await engine.run(folders: [folder], options: options,
                                         configuration: configuration, force: false)
        #expect(oversized.removed == 1)
        let final = try await store.libraryFiles()
        #expect(final.map(\.name) == ["keep.txt"])
        #expect(FileManager.default.fileExists(atPath: sample.path))
    }

    @Test("An unavailable source folder retains its previously indexed material")
    func unavailableFolderRetainsIndex() async throws {
        let (root, docs, store, engine) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try "Retain this synthetic text.".write(to: docs.appendingPathComponent("sample.txt"),
                                                 atomically: true, encoding: .utf8)
        let folder = try await store.addFolder(path: docs.path, bookmark: nil)
        let first = await engine.run(folders: [folder], options: .default,
                                     configuration: configuration, force: true)
        #expect(first.processed == 1)
        // Simulate an unavailable volume using only the isolated test folder.
        try FileManager.default.moveItem(at: docs, to: root.appendingPathComponent("Offline"))
        var options = IndexingOptions.default
        options.excludedPatterns = ["sample.txt"]
        let unavailable = await engine.run(folders: [folder], options: options,
                                           configuration: configuration, force: false)
        #expect(unavailable.removed == 0)
        #expect(!unavailable.warnings.isEmpty)
        let hits = try await store.keywordSearch(query: "synthetic", filters: SearchFilters())
        #expect(hits.count == 1)
    }

    @Test("Overlapping selection retains the same indexed file and notes when another root admits it")
    func overlappingRootKeepsEligibleFile() async throws {
        let (root, docs, store, engine) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let nested = docs.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try "Sample useful text.".write(to: nested.appendingPathComponent("sample.txt"),
                                          atomically: true, encoding: .utf8)
        let parent = try await store.addFolder(path: docs.path, bookmark: nil)
        let child = try await store.addFolder(path: nested.path, bookmark: nil)
        // Seed existing semantic data through a successful synthetic service,
        // then use the fixture's no-model engine for the ownership transfer.
        let seedEngine = IndexingEngine(
            store: store, thumbnailsDirectory: root.appendingPathComponent("Thumbnails", isDirectory: true),
            embeddingService: SuccessfulEmbeddingService()
        )
        let first = await seedEngine.run(folders: [parent, child], options: .default,
                                         configuration: configuration, force: true)
        #expect(first.processed == 1)
        let earlier = try await store.libraryFiles()
        let file = try #require(earlier.first)
        #expect(file.folderID == parent.id)
        #expect(file.hasEmbeddings)
        let originalChunks = try await store.chunks(forFileID: file.id)
        let originalStats = try await store.stats()
        #expect(originalStats.embeddedChunkCount == 1)
        _ = try await store.addNote(fileID: file.id, text: "Synthetic note")
        _ = try await store.togglePin(fileID: file.id)
        var options = IndexingOptions.default
        options.excludedPatterns = ["nested/sample.txt"]
        let next = await engine.run(folders: [parent, child], options: options,
                                    configuration: configuration, force: false)
        #expect(next.removed == 0)
        #expect(next.skipped == 1)
        #expect(next.processed == 0)
        let later = try await store.libraryFiles()
        #expect(later.count == 1)
        #expect(later.first?.id == file.id)
        #expect(later.first?.folderID == child.id)
        #expect(later.first?.isPinned == true)
        #expect(later.first?.hasEmbeddings == true)
        let notes = try await store.notes(forFileID: file.id)
        #expect(notes.count == 1)
        let transferredChunks = try await store.chunks(forFileID: file.id)
        #expect(transferredChunks.map(\.chunkID) == originalChunks.map(\.chunkID))
        #expect(transferredChunks.map(\.text) == originalChunks.map(\.text))
        let transferredStats = try await store.stats()
        #expect(transferredStats.embeddedChunkCount == originalStats.embeddedChunkCount)
        let semantic = try await store.semanticSearch(
            queryVector: [1, 0], model: "embeddinggemma", filters: SearchFilters()
        )
        #expect(semantic.count == 1)
        #expect(semantic.first?.file.folderID == child.id)
    }
}


@Suite("Local inference transport policy")
struct LocalInferenceTransportTests {
    @Test("HTTP redirect delegate rejects local and remote targets without dispatching requests")
    func rejectsEveryRedirect() async throws {
        let local = try #require(URL(string: "http://127.0.0.1:8080/v1/models"))
        let session = URLSession(configuration: .ephemeral)
        let task = session.dataTask(with: local)
        defer { session.invalidateAndCancel() }
        let response = try #require(HTTPURLResponse(url: local, statusCode: 307, httpVersion: "HTTP/1.1", headerFields: nil))
        for address in ["http://127.0.0.1:9000/other", "https://example.invalid/"] {
            let url = try #require(URL(string: address))
            let redirected: URLRequest? = await withCheckedContinuation { continuation in
                LocalInferenceRedirectPolicy().urlSession(session, task: task,
                    willPerformHTTPRedirection: response, newRequest: URLRequest(url: url)) {
                    continuation.resume(returning: $0)
                }
            }
            #expect(redirected == nil)
        }
        #expect(!LocalInferenceClient.isLoopback(URL(string: "ftp://localhost/")!))
        #expect(!LocalInferenceClient.isLoopback(URL(string: "http://user@localhost/")!))
    }

    @Test("Compatible API prefix is normalized with root, proxy, and trailing-slash bases")
    func compatiblePaths() throws {
        for (base, prefix) in [
            ("http://localhost:8080", "/v1"),
            ("http://localhost:8080/", "/v1"),
            ("http://localhost:8080/v1", "/v1"),
            ("http://localhost:8080/v1/", "/v1"),
            ("http://localhost:8080/proxy/v1/", "/proxy/v1"),
            ("http://localhost:8080/proxy/", "/proxy/v1")
        ] {
            let client = try LocalInferenceClient(configuration: InferenceConfiguration(
                runtime: .openAICompatible, endpoint: base, embeddingModel: "synthetic", chatModel: "synthetic"
            ))
            for endpoint in ["/models", "/embeddings", "/chat/completions"] {
                let request = try client.makeRequest(path: "/v1" + endpoint)
                #expect(request.url?.path == prefix + endpoint)
            }
        }
    }
}

@Suite("Grounded context budget")
struct GroundedContextTests {
    private func hit(_ id: Int64, text: String) -> SearchHit {
        let file = IndexedFile(id: id, folderID: nil, path: "/synthetic/\(id).txt", name: "\(id).txt",
            kind: .text, fileSize: Int64(text.utf8.count), modifiedAt: Date(), indexedAt: Date(),
            pageCount: nil, duration: nil, thumbnailPath: nil, chunkCount: 1, isPinned: false,
            hasEmbeddings: false, errorMessage: nil)
        return SearchHit(id: id, file: file, snippet: text, fullText: text, locator: ContentLocator(),
            semanticScore: nil, keywordScore: 1, score: 1, matchCount: 1, isExactNameMatch: false)
    }

    @Test("Answer and Compare retrieval counts only cite included blocks")
    func contextSourcesMatch() {
        for count in [8, 10] {
            let hits = (1...count).map { hit(Int64($0), text: String(repeating: "x", count: 1400)) }
            let (sources, blocks) = RAGService.boundedContext(hits: hits)
            #expect(sources.count == 6)
            #expect(sources.map(\.citation.chunkID) == Array(Int64(1)...Int64(6)))
            #expect(blocks.joined(separator: "\n\n").count <= 9000)
            #expect(blocks.last?.hasPrefix("[6]") == true)
        }
    }

    @Test("Oversized first source is truncated along with its citation")
    func oversizedSource() {
        let (sources, blocks) = RAGService.boundedContext(hits: [hit(1, text: String(repeating: "A", count: 9_500))], limit: 64)
        #expect(sources.count == 1)
        #expect(blocks.joined(separator: "\n\n").count == 64)
        #expect(sources.first?.fullText == sources.first?.citation.quote)
        #expect(blocks.first?.hasSuffix(sources.first?.fullText ?? "") == true)
    }
}

@Suite("Office package safety")
struct OfficePackageTests {
    private func fixture(_ directory: URL, invalidTarget: Bool = false) throws -> URL {
        let content = directory.appendingPathComponent("package")
        let slideNamespace = "http://schemas.openxmlformats.org/presentationml/2006/main"
        let relationshipNamespace = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let xml = """
        <p:presentation xmlns:p="\(slideNamespace)" xmlns:rel="\(relationshipNamespace)">
          <p:sldIdLst><p:sldId id="258" rel:id="r2"/><p:sldId id="257" rel:id="r1"/></p:sldIdLst>
        </p:presentation>
        """
        let relationships = """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="r1" Type="\(relationshipNamespace)/slide" Target="slides/slide1.xml"/>
          <Relationship Id="r2" Type="\(relationshipNamespace)/slide" Target="\(invalidTarget ? "missing.xml" : "slides/slide2.xml")"/>
        </Relationships>
        """
        var entries = ["ppt/presentation.xml": xml, "ppt/_rels/presentation.xml.rels": relationships]
        for (name, text) in [("slide1", "Second displayed"), ("slide2", "First displayed"), ("slide3", "Unreferenced")] {
            entries["ppt/slides/\(name).xml"] = "<a:p xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\"><a:t>\(text)</a:t></a:p>"
        }
        for (name, text) in entries {
            let file = content.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        let archive = directory.appendingPathComponent("sample.pptx")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = content
        process.arguments = ["-q", "-r", archive.path, "ppt"]
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
        return archive
    }

    @Test("DOCX preserves adjacent formatted text runs and true paragraph separators")
    func documentRunBoundaries() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let content = directory.appendingPathComponent("package")
        let file = content.appendingPathComponent("word/document.xml")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let xml = """
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
        <w:body><w:p><w:r><w:t>micro</w:t></w:r><w:r><w:t>scope</w:t></w:r>
        <w:r><w:t xml:space="preserve"> works</w:t></w:r></w:p>
        <w:p><w:r><w:t>Second paragraph</w:t></w:r></w:p></w:body></w:document>
        """
        try xml.write(to: file, atomically: true, encoding: .utf8)
        let archive = directory.appendingPathComponent("sample.docx")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = content
        process.arguments = ["-q", "-r", archive.path, "word"]
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
        let sections = try OfficeTextExtractor.sections(url: archive)
        #expect(sections.map(\.text) == ["microscope works\nSecond paragraph"])
    }

    private func spreadsheetFixture(_ directory: URL, badIndex: Bool = false) throws -> URL {
        let package = directory.appendingPathComponent("package")
        let ns = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let strings = """
        <sst xmlns="\(ns)"><si><t>Alpha</t></si><si><r><t>Be</t></r><r><t>ta</t></r></si><si><t></t></si><si><t>Unused</t></si></sst>
        """
        let sheet = """
        <worksheet xmlns="\(ns)"><sheetData>
        <row r="1"><c r="A1" t="s"><v>\(badIndex ? "99" : "1")</v></c>
        <c r="B1"><v>42</v></c><c r="C1" t="inlineStr"><is><r><t>micro</t></r><r><t>scope</t></r></is></c></row>
        <row r="2"><c r="A2" t="s"><v>0</v></c><c r="B2" t="s"><v>2</v></c><c r="C2" t="b"><v>1</v></c></row>
        </sheetData></worksheet>
        """
        for (name, text) in ["xl/sharedStrings.xml": strings, "xl/worksheets/sheet1.xml": sheet] {
            let file = package.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        let archive = directory.appendingPathComponent("sample.xlsx")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = package
        process.arguments = ["-q", "-r", archive.path, "xl"]
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
        return archive
    }

    @Test("Spreadsheet resolves shared and inline strings in their original row and cell")
    func spreadsheetCells() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = try spreadsheetFixture(directory)
        let sections = try OfficeTextExtractor.sections(url: archive)
        #expect(sections.count == 1)
        #expect(sections.first?.page == 1)
        #expect(sections.first?.text == "A1: Beta | B1: 42 | C1: microscope\nA2: Alpha | B2:  | C2: TRUE")
        #expect(sections.first?.text.contains("Unused") == false)
    }

    @Test("Invalid shared string indices reject rather than fabricating numbers")
    func invalidSpreadsheetIndex() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = try spreadsheetFixture(directory, badIndex: true)
        #expect(throws: OfficeExtractionError.self) {
            try OfficeTextExtractor.sections(url: archive)
        }
    }

    @Test("Presentation order follows relationships and ignores unreferenced slides")
    func orderedSlides() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = try fixture(directory)
        let sections = try OfficeTextExtractor.sections(url: archive)
        #expect(sections.map(\.text) == ["First displayed", "Second displayed"])
        #expect(sections.map(\.page) == [1, 2])
    }

    @Test("Missing slide relationship is rejected")
    func malformedRelationships() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = try fixture(directory, invalidTarget: true)
        #expect(throws: OfficeExtractionError.self) { try OfficeTextExtractor.sections(url: archive) }
    }

    @Test("Archive limits are enforced using a tiny synthetic package")
    func archiveLimits() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = try fixture(directory)
        for limits in [
            OfficeTextExtractor.ArchiveLimits(memberBytes: 16),
            OfficeTextExtractor.ArchiveLimits(totalBytes: 32),
            OfficeTextExtractor.ArchiveLimits(entries: 1),
            OfficeTextExtractor.ArchiveLimits(seconds: 0)
        ] {
            do {
                _ = try OfficeTextExtractor.sections(url: archive, limits: limits)
                Issue.record("Expected safe resource limit")
            } catch OfficeExtractionError.resourceLimit {
                // Expected; no expanded data retained.
            }
        }
        #expect(FileManager.default.fileExists(atPath: archive.path))
    }

    @Test("Cancelled Office indexing throws cancellation")
    func cancelledArchive() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = try fixture(directory)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try OfficeTextExtractor.sections(url: archive)
        }
        do {
            _ = try await task.value
            Issue.record("Expected cancellation")
        } catch is CancellationError {
            // Expected.
        }
    }
}


@MainActor
@Suite("Embedding model coverage")
struct EmbeddingModelCoverageTests {
    @Test("Mixed or differently cased stored identifiers require reindexing")
    func mixedModels() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LuminaModelCoverage-\(UUID().uuidString)", isDirectory: true)
        let suite = "LuminaModelCoverage.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let model = try AppModel(supportDirectory: directory, defaults: defaults)
        model.settings.embeddingModel = "embeddinggemma:latest"
        #expect(!model.embeddingModelMismatch)
        model.stats.embeddedChunkCount = 2
        model.indexedEmbeddingModels = ["embeddinggemma"]
        #expect(!model.embeddingModelMismatch)
        model.indexedEmbeddingModels = ["embeddinggemma", "old-model"]
        #expect(model.embeddingModelMismatch)
        model.indexedEmbeddingModels = ["EmbeddingGemma"]
        #expect(model.embeddingModelMismatch)
    }
}


@MainActor
@Suite("Keyword-only automatic indexing")
struct KeywordAutomaticIndexingTests {
    @Test("Adding a folder automatically indexes text without installed models and respects opt-out")
    func autoIndexesWithoutModels() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LuminaAutoIndex-\(UUID().uuidString)", isDirectory: true)
        let sourceDirectory = directory.appendingPathComponent("Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDirectory, withIntermediateDirectories: true)
        try "Synthetic lighthouse notes.".write(
            to: sourceDirectory.appendingPathComponent("Notes.txt"),
            atomically: true, encoding: .utf8
        )
        let suite = "LuminaAutoIndex.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let model = try AppModel(supportDirectory: directory.appendingPathComponent("Support"),
                                 defaults: defaults, embeddingService: NoEmbeddingService())
        #expect(!model.isFullyConfigured)
        model.settings.autoIndexEnabled = false
        await model.addFolder(url: sourceDirectory)
        #expect(!model.isIndexing)
        #expect(model.lastIndexSummary == nil)
        let folder = try #require(model.folders.first)
        await model.setFolderEnabled(folder, enabled: false)
        model.settings.autoIndexEnabled = true
        await model.setFolderEnabled(folder, enabled: true)
        for _ in 0..<300 {
            if !model.isIndexing, model.stats.fileCount == 1 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.lastIndexSummary?.processed == 1)
        #expect(model.stats.fileCount == 1)
        #expect(model.stats.embeddedChunkCount == 0)
        let store = try IndexStore(databaseURL: model.dataDirectory.appendingPathComponent("lumina.sqlite"))
        let hits = try await store.keywordSearch(query: "lighthouse", filters: SearchFilters())
        #expect(hits.count == 1)
        // A second newly selected folder should trigger the same automatic path.
        let second = directory.appendingPathComponent("More", isDirectory: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        try "Synthetic searchable harbor.".write(
            to: second.appendingPathComponent("More.txt"), atomically: true, encoding: .utf8
        )
        await model.addFolder(url: second)
        for _ in 0..<300 {
            if !model.isIndexing, model.stats.fileCount == 2 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.stats.fileCount == 2)
        #expect(model.stats.embeddedChunkCount == 0)
    }
}
