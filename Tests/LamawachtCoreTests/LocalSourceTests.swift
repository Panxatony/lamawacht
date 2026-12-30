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
