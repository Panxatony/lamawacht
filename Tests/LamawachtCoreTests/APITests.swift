import Foundation
import Testing
@testable import LamawachtCore

@Suite struct APITests {
    /// Echte Ausgabe von `/api/ps` (Ollama 0.40.21, M1 Max).
    static let ps = #"{"models":[{"name":"qwen3-coder:30b","model":"qwen3-coder:30b","size":20368337140,"digest":"06c1","details":{"parent_model":"","format":"gguf","family":"qwen3moe","families":["qwen3moe"],"parameter_size":"30.5B","quantization_level":"Q4_K_M"},"expires_at":"2026-12-30T20:34:49.515742+01:00","size_vram":20368337140,"context_length":32768,"runner":"llamacpp"}]}"#

    @Test func decodesRunningModel() throws {
        let model = try #require(JSONDecoder().decode(RunningModelsResponse.self, from: Data(Self.ps.utf8)).models.first)
        #expect(model.name == "qwen3-coder:30b")
        #expect(model.size == 20_368_337_140)
        #expect(model.vramFraction == 1)
        #expect(model.contextLength == 32768)
        #expect(abs(try #require(model.expiresAt).timeIntervalSince1970 - 1_798_659_289.515742) < 0.001)
    }

    @Test func parsesGoDates() {
        #expect(GoTime.date("2026-12-30T19:34:49Z") != nil)
        #expect(GoTime.date("2026-12-30T20:34:49.123456789+01:00") != nil)
        #expect(GoTime.date("2318-01-01T00:00:00.5+01:00") != nil)
        #expect(GoTime.date("gestern") == nil)
    }

    @Test(arguments: [("4ms", 0.004), ("17.21s", 17.21), ("1m23s", 83), ("76.542µs", 0.000076542), ("1h2m3s", 3723), ("250ns", 2.5e-7)])
    func parsesGoDurations(text: String, seconds: Double) throws {
        #expect(abs(try #require(GoTime.duration(text)) - seconds) < 1e-9)
    }

    @Test func rejectsBadDurations() {
        #expect(GoTime.duration("") == nil)
        #expect(GoTime.duration("12") == nil)
        #expect(GoTime.duration("abc") == nil)
    }

    @Test func parsesHosts() throws {
        #expect(OllamaHost("192.0.2.10")?.url.absoluteString == "http://192.0.2.10:11434")
        #expect(OllamaHost(" http://192.0.2.10:11434/api/ps ")?.url.absoluteString == "http://192.0.2.10:11434")
        #expect(OllamaHost("https://ollama.example")?.port == 443)
        #expect(OllamaHost("http://[::1]:11434")?.isLocal == true)
        #expect(OllamaHost("localhost:11434")?.isLocal == true)
        #expect(OllamaHost("203.0.113.7")?.isLocal == false)
        for bad in ["", "ftp://x", "http://", "http://user:pw@host"] { #expect(OllamaHost(bad) == nil) }
    }

    @Test func ownInterfaceAddressIsLocal() throws {
        for address in OllamaHost.interfaceAddresses() where !address.contains(":") {
            #expect(OllamaHost(address)?.isLocal == true)
        }
    }

    @Test func parsesHTTPDate() {
        #expect(OllamaClient.httpDate("Wed, 30 Dec 2026 19:10:34 GMT")?.timeIntervalSince1970 == 1_798_657_834)
    }
}

@Suite struct ActivityDetectorTests {
    let start = Date(timeIntervalSince1970: 1_000_000)

    private func model(expiresIn seconds: Double) -> [RunningModel] {
        [RunningModel(name: "m", expiresAt: start.addingTimeInterval(seconds))]
    }

    @Test func slidingExpiryMeansGenerating() {
        var detector = ActivityDetector()
        let first = detector.update(models: model(expiresIn: 120), serverDate: start, now: start)
        let second = detector.update(models: model(expiresIn: 121.07), serverDate: start, now: start.addingTimeInterval(1.07))
        #expect(!first)
        #expect(second)
    }

    @Test func constantExpiryMeansIdle() {
        var detector = ActivityDetector()
        for step in 0..<5 {
            let now = start.addingTimeInterval(Double(step))
            let busy = detector.update(models: model(expiresIn: 120), serverDate: now, now: now)
            #expect(!busy)
        }
        #expect(detector.lastActivity == nil)
    }

    @Test func jumpIsRecentActivityOnly() {
        var detector = ActivityDetector()
        _ = detector.update(models: model(expiresIn: 120), serverDate: start, now: start)
        let now = start.addingTimeInterval(1)
        let busy = detector.update(models: model(expiresIn: 138), serverDate: now, now: now)
        #expect(!busy)
        #expect(detector.lastActivity == now)
    }

    @Test func overdueExpiryMeansGeneratingInServerTime() {
        var detector = ActivityDetector()
        let busy = detector.update(models: model(expiresIn: -10), serverDate: start, now: start)
        // Lokale Uhr geht 60 s vor, auf dem Server ist noch nichts abgelaufen.
        let skewed = detector.update(models: model(expiresIn: 5), serverDate: start, now: start.addingTimeInterval(60))
        #expect(busy)
        #expect(!skewed)
    }
}

/// Nur mit `OLLAMA_TEST_HOST=http://… swift test`; ausschließlich lesende Aufrufe.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["OLLAMA_TEST_HOST"] != nil))
struct LiveServerTests {
    @Test func readsAllEndpoints() async throws {
        let host = try #require(OllamaHost(ProcessInfo.processInfo.environment["OLLAMA_TEST_HOST"] ?? ""))
        let client = OllamaClient(host: host)
        let version = try await client.version()
        let running = try await client.runningModels()
        let available = try await client.availableModels()
        #expect(!version.isEmpty)
        #expect(running.serverDate != nil)
        #expect(running.models.allSatisfy { $0.expiresAt != nil && $0.contextLength != nil })
        #expect(!available.isEmpty)
        print("Live: \(version), geladen: \(running.models.map(\.name)), verfügbar: \(available.count)")
    }
}
