import Foundation
import Testing
@testable import LamawachtCore

@Suite struct UpdateTests {
    @Test func buildsManifestURLs() {
        #expect(RegistryClient.manifestURL(for: "qwen3:14b")?.absoluteString == "https://registry.ollama.ai/v2/library/qwen3/manifests/14b")
        #expect(RegistryClient.manifestURL(for: "user/model")?.absoluteString == "https://registry.ollama.ai/v2/user/model/manifests/latest")
        #expect(RegistryClient.manifestURL(for: "hf.co/user/model:Q4") == nil)
        #expect(RegistryClient.manifestURL(for: "../x:1") == nil)
    }

    @Test func sumsPullProgress() throws {
        var progress = PullProgress()
        for line in [#"{"status":"pulling manifest"}"#,
                     #"{"status":"pulling a","digest":"sha256:a","total":100,"completed":100}"#,
                     #"{"status":"pulling b","digest":"sha256:b","total":300}"#,
                     #"{"status":"pulling b","digest":"sha256:b","total":300,"completed":100}"#] {
            try progress.apply(JSONDecoder().decode(PullProgress.Event.self, from: Data(line.utf8)))
        }
        #expect(progress.fraction == 0.5)
        #expect(!progress.isFinished)
        try progress.apply(JSONDecoder().decode(PullProgress.Event.self, from: Data(#"{"status":"success"}"#.utf8)))
        #expect(progress.isFinished)
    }

    @Test func reportsPullErrors() throws {
        var progress = PullProgress()
        let event = try JSONDecoder().decode(PullProgress.Event.self, from: Data(#"{"error":"file does not exist"}"#.utf8))
        #expect(throws: OllamaError.pullFailed("file does not exist")) { try progress.apply(event) }
    }
}

/// With `OLLAMA_TEST_HOST`: compares real models with the registry, downloads nothing.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["OLLAMA_TEST_HOST"] != nil))
struct LiveRegistryTests {
    @Test func checksInstalledModels() async throws {
        let host = try #require(OllamaHost(ProcessInfo.processInfo.environment["OLLAMA_TEST_HOST"] ?? ""))
        for model in try await OllamaClient(host: host).availableModels() {
            let state = await RegistryClient().check(model)
            print("Live update: \(model.name) → \(state)")
            if case .failed(let message) = state { Issue.record("\(message)") }
        }
    }
}
