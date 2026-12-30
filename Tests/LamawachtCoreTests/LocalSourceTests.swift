import Foundation
import Testing
@testable import LamawachtCore

private let launch = "slot launch_slot_: id  0 | task 301 | processing task, is_child = 0\n"
private let release = "slot      release: id  0 | task 301 | stop processing: n_tokens = 319, truncated = 0\n"
private let chat = #"[GIN] 2026/12/30 - 20:09:45 | 200 |   17.21s | 192.0.2.20 | POST     "/api/chat""# + "\n"

@Suite struct LogTests {
    @Test func parsesRequest() throws {
        var parser = LogParser()
        let entry = try #require(parser.consume(Data(chat.utf8)).first)
        #expect(entry.status == 200)
        #expect(entry.duration == 17.21)
        #expect(entry.clientIP == "192.0.2.20")
        #expect(entry.method == "POST")
        #expect(entry.path == "/api/chat")
        #expect(!entry.isStatusPoll)
    }

    @Test func stripsQueryAndIgnoresOtherLines() {
        var parser = LogParser()
        let text = """
        time=2026-12-30T20:00:00 level=DEBUG msg="prompt" prompt="geheim [GIN] 2026/12/30"
        geheimer Text
        [GIN] 2026/12/30 - 20:09:45 | 200 | 4ms | ::1 | GET "/api/tags?q=geheim"

        """
        let entries = parser.consume(Data(text.utf8))
        #expect(entries.map(\.path) == ["/api/tags"])
        #expect(entries.first?.isStatusPoll == true)
        #expect(!String(describing: parser).contains("geheim"))
    }

    @Test func pollsDoNotPushOutRequests() {
        var parser = LogParser()
        let poll = chat.replacing("POST     \"/api/chat\"", with: "GET      \"/api/ps\"")
        let newestFirst = Array(parser.consume(Data((chat + chat + String(repeating: poll, count: 500)).utf8)).reversed())
        let kept = newestFirst.trimmed(requests: 200, polls: 50)
        #expect(kept.filter { !$0.isStatusPoll }.count == 2)
        #expect(kept.filter(\.isStatusPoll).count == 50)
        #expect(kept.first?.id == 502)
    }

    @Test func tracksSlotsAcrossChunks() {
        var parser = LogParser()
        let bytes = Data((launch + release).utf8)
        _ = parser.consume(bytes.prefix(20))
        #expect(!parser.isGenerating)
        _ = parser.consume(bytes[20..<(launch.utf8.count + 5)])
        #expect(parser.isGenerating)
        _ = parser.consume(bytes[(launch.utf8.count + 5)...])
        #expect(!parser.isGenerating)
    }

    @Test func followsAppendTruncateAndRotate() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "ollama-\(UUID()).log")
        defer { try? FileManager.default.removeItem(at: url) }
        let tailer = LogTailer(path: url.path)
        #expect(await tailer.poll() == nil)

        try Data(chat.utf8).write(to: url)
        #expect(await tailer.poll()?.entries.count == 1)
        #expect(await tailer.poll()?.entries.count == 0)

        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(launch.utf8))
        #expect(await tailer.poll()?.isGenerating == true)

        try handle.truncate(atOffset: 0)
        try handle.close()
        #expect(await tailer.poll()?.isGenerating == false)

        try Data((chat + chat).utf8).write(to: url, options: .atomic)
        #expect(await tailer.poll()?.entries.count == 2)
    }
}

@Suite struct TokenTests {
    private func start(_ slot: Int, _ task: Int) -> String {
        "slot launch_slot_: id  \(slot) | task \(task) | processing task, is_child = 0\n"
    }

    /// Zeilen im Format von llama-server (Ollama 0.40.24).
    private func finish(_ slot: Int, _ task: Int, output: Int = 300) -> String {
        """
        slot   operator(): id  \(slot) | task \(task) | new prompt, n_ctx_slot = 4096, n_keep = 4, task.n_tokens = 20
        slot print_timing: id  \(slot) | task \(task) | prompt eval time =      55.35 ms /     1 tokens (   55.35 ms per token,    18.07 tokens per second)
        slot print_timing: id  \(slot) | task \(task) |        eval time =   12000.00 ms /   \(output) tokens (   40.20 ms per token,    24.88 tokens per second)
        slot print_timing: id  \(slot) | task \(task) |       total time =   12055.35 ms /   301 tokens
        slot      release: id  \(slot) | task \(task) | stop processing: n_tokens = 319, truncated = 0

        """
    }

    private func tokens(_ log: String) -> [TokenUsage?] {
        var parser = LogParser()
        return parser.consume(Data(log.utf8)).map(\.tokens)
    }

    @Test func assignsTokensToRequest() throws {
        let usage = try #require(tokens(start(0, 1) + finish(0, 1) + chat).first ?? nil)
        #expect(usage == TokenUsage(input: 20, evaluated: 1, output: 300, outputRate: 25))
        #expect(usage.cached == 19)
    }

    /// Echte Zeilen einer langen Anfrage (Ollama 0.40.24), nur Zahlen.
    @Test func followsProgress() {
        var parser = LogParser()
        func feed(_ line: String) -> [RequestProgress.Phase] {
            _ = parser.consume(Data((line + "\n").utf8))
            return parser.progress.map(\.phase)
        }
        #expect(feed("slot launch_slot_: id  0 | task 7 | processing task, is_child = 0") == [.prompt(fraction: nil, rate: nil)])
        #expect(feed("slot print_timing: id  0 | task 7 | prompt processing, n_tokens =   2560, progress = 0.34, t =   3.92 s / 653.06 tokens per second") == [.prompt(fraction: 0.34, rate: 653.06)])
        #expect(feed("slot init_sampler: id  0 | task 7 | init sampler, took 0.53 ms, tokens: text = 7547, total = 7547") == [.output(tokens: nil, rate: nil)])
        #expect(feed("slot print_timing: id  0 | task 7 | n_gen =    164, tg =  21.51 t/s, tg_3s =  21.28 t/s") == [.output(tokens: 164, rate: 21.51)])
        #expect(feed("slot      release: id  0 | task 7 | stop processing: n_tokens = 319, truncated = 0").isEmpty)
    }

    @Test func otherRequestsDoNotTakeTokens() {
        let poll = chat.replacing("/api/chat", with: "/api/show")
        #expect(tokens(start(0, 1) + finish(0, 1) + poll + chat).map { $0 != nil } == [false, true])
    }

    @Test func ambiguousOverlapShowsNothing() {
        #expect(tokens(start(0, 1) + start(1, 2) + finish(0, 1) + finish(1, 2) + chat + chat) == [nil, nil])
    }

    @Test func clearOverlapIsAssigned() {
        let log = start(0, 1) + start(1, 2) + finish(0, 1, output: 100) + chat + finish(1, 2, output: 200) + chat
        #expect(tokens(log).map { $0?.output } == [100, 200])
    }

    @Test func leftoversAndImplausibleTimesAreDropped() {
        #expect(tokens(start(0, 1) + finish(0, 1) + start(0, 2) + "slot      release: id  0 | task 2 | stop processing: n_tokens = 1, truncated = 0\n" + chat) == [nil])
        #expect(tokens(start(0, 1) + finish(0, 1) + chat.replacing("17.21s", with: "2.5s")) == [nil])
    }
}

@Suite struct ConnectionTests {
    @Test func parsesServerSideAndNamesLocalClients() {
        let output = """
        p888
        collama
        f7
        n127.0.0.1:11434->127.0.0.1:60271
        f8
        n192.0.2.10:11434->192.0.2.20:51000
        f9
        n[::1]:11434->[::1]:60300
        f10
        n127.0.0.1:11434->127.0.0.1:60999
        p32774
        ccurl
        f5
        n127.0.0.1:60271->127.0.0.1:11434
        p4242
        cLamawacht
        f5
        n127.0.0.1:60999->127.0.0.1:11434
        p77
        copencode
        f5
        n192.0.2.10:50123->10.0.0.5:11434
        """
        let result = ConnectionScanner.parse(output, port: 11434, ownPID: 4242)
        #expect(result.map(\.ip) == ["127.0.0.1", "192.0.2.20", "::1"])
        #expect(result.map(\.process) == ["curl", nil, nil])
    }

    @Test func emptyOutputMeansNoClients() {
        #expect(ConnectionScanner.parse("", port: 11434, ownPID: 1).isEmpty)
    }
}

@Suite struct MacmonTests {
    /// Gekürztes Beispiel aus der macmon-Dokumentation.
    static let current = #"{"memory":{"ram_total":25769803776,"ram_usage":20985479168,"swap_total":0,"swap_usage":0},"gpu_active_ratio":0.09,"gpu_power":0.017452,"chip_power":1.413055,"all_power":1.413055}"#
    static let legacy = #"{"memory":{"ram_total":100,"ram_usage":50},"gpu_usage":[461,0.25],"gpu_power":1.5,"all_power":3.5}"#

    @Test func decodesBothFormats() throws {
        let new = try JSONDecoder().decode(PowerMetrics.self, from: Data(Self.current.utf8))
        #expect(new.chipWatts == 1.413055)
        let old = try JSONDecoder().decode(PowerMetrics.self, from: Data(Self.legacy.utf8))
        #expect(old.gpuWatts == 1.5)
        #expect(old.chipWatts == 3.5)
    }

    @Test(.timeLimit(.minutes(1))) func streamStopsProcessOnCancel() async throws {
        let dir = FileManager.default.temporaryDirectory
        let script = dir.appending(path: "macmon-\(UUID())")
        let pidFile = script.path + ".pid"
        defer {
            try? FileManager.default.removeItem(at: script)
            try? FileManager.default.removeItem(atPath: pidFile)
        }
        let body = "#!/bin/sh\necho $$ > '\(pidFile)'\nwhile :; do echo '\(Self.current)'; sleep 0.1; done\n"
        try Data(body.utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        let task = Task {
            var count = 0
            for await _ in Macmon.metrics(executable: script.path) { count += 1 }
            return count
        }
        try await Task.sleep(for: .seconds(1))
        task.cancel()
        #expect(await task.value > 1)
        let text = try String(contentsOfFile: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let pid = try #require(Int32(text))
        try await Task.sleep(for: .seconds(1))
        #expect(kill(pid, 0) != 0)
    }
}

@Suite struct ToolCheckTests {
    @Test func reportsMissingLog() {
        let checks = ToolCheck.run(logPath: "/gibt/es/nicht")
        #expect(checks.first { $0.name == "Ollama-Log" }?.isAvailable == false)
        #expect(checks.first { $0.name == "lsof" }?.isAvailable == true)
    }
}

@Suite struct SystemMetricsTests {
    @Test func readsPlausibleValues() throws {
        let metrics = SystemMetrics.read()
        #expect((0...1).contains(try #require(metrics.gpuUsage)))
        let used = try #require(metrics.ramUsed)
        #expect(used > 1 << 30)
        #expect(used < metrics.ramTotal)
    }
}
