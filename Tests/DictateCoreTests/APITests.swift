import DictateCore
import Foundation
import Testing

@Suite struct APITests {
    private func cfg(_ s: APIService, base: String = "", model: String = "m", key: String = "k") -> APIConfig {
        APIConfig(service: s, baseURL: base, model: model, key: key)
    }
    private func json(_ r: URLRequest) throws -> [String: Any] {
        let data = try #require(r.httpBody)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
    private func body(_ s: String) -> Data { Data(s.utf8) }

    // MARK: Requests

    @Test func openAIRequest() throws {
        let r = try #require(cfg(.openai, model: "gpt-x").chatRequest(system: "S", user: "U", effort: "low"))
        #expect(r.url?.absoluteString == "https://api.openai.com/v1/chat/completions")
        #expect(r.httpMethod == "POST")
        #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer k")
        #expect(r.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(r.value(forHTTPHeaderField: "x-api-key") == nil)
        let j = try json(r)
        #expect(Set(j.keys) == ["model", "messages", "stream"]) // no temperature, max_tokens or reasoning fields
        #expect(j["model"] as? String == "gpt-x")
        #expect(j["stream"] as? Bool == false)
        let m = try #require(j["messages"] as? [[String: String]])
        #expect(m == [["role": "system", "content": "S"], ["role": "user", "content": "U"]])
    }

    @Test func emptyKeySendsNoAuthorizationHeader() throws {
        let r = try #require(cfg(.ollama, key: "").chatRequest(system: "S", user: "U", effort: "low"))
        #expect(r.url?.absoluteString == "http://localhost:11434/v1/chat/completions")
        #expect(r.value(forHTTPHeaderField: "Authorization") == nil)
        let spaces = try #require(cfg(.custom, base: "http://x:1/v1", key: " \n").chatRequest(system: "S", user: "U", effort: ""))
        #expect(spaces.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func anthropicRequest() throws {
        let r = try #require(cfg(.anthropic, model: "").chatRequest(system: "S", user: "U", effort: "medium"))
        #expect(r.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(r.value(forHTTPHeaderField: "x-api-key") == "k")
        #expect(r.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
        #expect(r.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(r.value(forHTTPHeaderField: "Authorization") == nil)
        let j = try json(r)
        #expect(Set(j.keys) == ["model", "max_tokens", "system", "messages", "output_config"])
        #expect(j["model"] as? String == ModelCatalog.recommendedModel(.claude)) // empty model: the recommended one
        #expect(j["max_tokens"] as? Int == 16000)
        #expect(j["system"] as? String == "S")
        #expect(j["messages"] as? [[String: String]] == [["role": "user", "content": "U"]])
        #expect(j["output_config"] as? [String: String] == ["effort": "medium"])
    }

    @Test func anthropicEffortOnlyWhenKnown() throws {
        for e in ["low", "medium", "high", "xhigh", "max"] {
            #expect(try json(#require(cfg(.anthropic).chatRequest(system: "", user: "", effort: e)))["output_config"] != nil, "\(e)")
        }
        #expect(try json(#require(cfg(.anthropic).chatRequest(system: "", user: "", effort: "turbo")))["output_config"] == nil)
        #expect(try json(#require(cfg(.anthropic, model: "claude-x").chatRequest(system: "", user: "", effort: "")))["model"] as? String == "claude-x")
    }

    @Test func baseURLIsTrimmedAndChecked() throws {
        let r = try #require(cfg(.custom, base: " https://example.com/v1// ").chatRequest(system: "", user: "", effort: ""))
        #expect(r.url?.absoluteString == "https://example.com/v1/chat/completions")
        for bad in ["", "not a url", "ftp://example.com", "http://"] {
            #expect(cfg(.custom, base: bad).chatRequest(system: "", user: "", effort: "") == nil, "\(bad)")
        }
        #expect(cfg(.ollama, base: "http://localhost:8080/v1").base?.absoluteString == "http://localhost:8080/v1") // overrides the default
        // A leftover address from another service never receives a keyed service's key.
        for s in [APIService.openai, .anthropic, .openrouter] {
            #expect(cfg(s, base: "http://192.168.1.5:8080/v1").base?.absoluteString == s.defaultBaseURL)
        }
    }

    @Test func modelsRequest() throws {
        let o = try #require(cfg(.openrouter).modelsRequest())
        #expect(o.url?.absoluteString == "https://openrouter.ai/api/v1/models")
        #expect(o.httpMethod == "GET" && o.httpBody == nil)
        #expect(o.value(forHTTPHeaderField: "Authorization") == "Bearer k")
        let a = try #require(cfg(.anthropic).modelsRequest())
        #expect(a.url?.absoluteString == "https://api.anthropic.com/v1/models")
        #expect(a.value(forHTTPHeaderField: "x-api-key") == "k")
        #expect(a.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
        #expect(cfg(.lmstudio, key: "").modelsRequest()?.value(forHTTPHeaderField: "Authorization") == nil)
    }

    // MARK: Answers

    @Test func openAIAnswer() {
        let ok = cfg(.openai).answer(status: 200, body: body(#"{"choices":[{"message":{"role":"assistant","content":"  Hello.\n"}}]}"#))
        #expect(ok == .success("Hello."))
    }

    @Test func anthropicAnswerJoinsTextBlocksOnly() {
        let b = body(#"{"stop_reason":"end_turn","content":[{"type":"thinking","thinking":"hmm"},{"type":"text","text":"One "},{"type":"text","text":"two."}]}"#)
        #expect(cfg(.anthropic).answer(status: 200, body: b) == .success("One two."))
    }

    @Test func refusal() {
        let b = body(#"{"stop_reason":"refusal","content":[{"type":"text","text":"I can't."}]}"#)
        #expect(cfg(.anthropic).answer(status: 200, body: b) == .failure(.refused))
    }

    @Test func thinkBlocksAndTranscriptTagsAreRemoved() {
        let b = body(#"{"choices":[{"message":{"content":"<think>let me\nthink</think>\n<transcript>Fixed text.</transcript>"}}]}"#)
        #expect(cfg(.ollama).answer(status: 200, body: b) == .success("Fixed text."))
    }

    @Test func failures() {
        let c = cfg(.openai)
        #expect(c.answer(status: 401, body: body(#"{"error":{"message":"secret text"}}"#)) == .failure(.httpStatus(401)))
        #expect(c.answer(status: 302, body: Data()) == .failure(.httpStatus(302)))
        #expect(c.answer(status: 200, body: body("not json")) == .failure(.badResponse))
        #expect(c.answer(status: 200, body: body(#"{"choices":[]}"#)) == .failure(.emptyAnswer))
        #expect(c.answer(status: 200, body: body(#"{"choices":[{"message":{"content":"<think>only</think> "}}]}"#)) == .failure(.emptyAnswer))
        #expect(cfg(.anthropic).answer(status: 200, body: body(#"{"content":[]}"#)) == .failure(.emptyAnswer))
    }

    @Test func modelsParsing() {
        #expect(APIConfig.models(status: 200, body: body(#"{"data":[{"id":"b"},{"id":"a"},{"nope":1}]}"#)) == ["a", "b"])
        #expect(APIConfig.models(status: 401, body: body(#"{"data":[{"id":"a"}]}"#)) == nil)
        #expect(APIConfig.models(status: 200, body: body("{}")) == nil)
    }

    @Test func answerTextCleaning() {
        #expect(AnswerText.clean(" <transcript>x</transcript> ") == "x")
        #expect(AnswerText.clean("<think>x</think>y") == "<think>x</think>y") // only the API path strips thinking
        #expect(AnswerText.clean("<think>x</think>y", stripThinking: true) == "y")
        #expect(AnswerText.clean("Wrap the reasoning in <think> tags and send it.", stripThinking: true) == "Wrap the reasoning in <think> tags and send it.")
        #expect(AnswerText.clean("Put it inside <transcript> tags") == "Put it inside <transcript> tags")
        #expect(AnswerText.clean(nil) == nil && AnswerText.clean("  ") == nil)
    }

    // MARK: Readiness

    @Test func readiness() {
        #expect(cfg(.openai).isReady)
        #expect(cfg(.openai, key: "").problem == .key)
        #expect(cfg(.openai, key: "  ").problem == .key)
        #expect(cfg(.openai, model: "").problem == .model)
        #expect(cfg(.anthropic, model: "").isReady) // the recommended Claude model
        #expect(cfg(.ollama, key: "").isReady) // no key needed
        #expect(cfg(.custom, base: "http://localhost:1/v1", key: "").isReady) // key optional
        #expect(cfg(.custom, base: "").problem == .address) // no default address
        #expect(cfg(.custom, base: "garbage").problem == .address)
    }

    @Test func cutOffAnswersFail() {
        let openai = body(#"{"choices":[{"finish_reason":"length","message":{"content":"half an ans"}}]}"#)
        #expect(cfg(.openai).answer(status: 200, body: openai) == .failure(.truncated))
        let claude = body(#"{"stop_reason":"max_tokens","content":[{"type":"text","text":"half an ans"}]}"#)
        #expect(cfg(.anthropic).answer(status: 200, body: claude) == .failure(.truncated))
        #expect(AnswerText.clean("<think>still thinking when it stopp", stripThinking: true) == nil) // never pasted as the answer
        #expect(AnswerText.clean("<think>a</think>Hello <think>b", stripThinking: true) == "Hello <think>b") // only a block at the start
    }

    @Test func serviceTable() {
        #expect(APIService.allCases.filter(\.needsKey) == [.openai, .anthropic, .gemini, .openrouter])
        #expect(APIService.allCases.filter { !$0.showsKey } == [.ollama, .lmstudio])
        #expect(APIService.allCases.filter(\.showsAddress) == [.ollama, .lmstudio, .custom])
        #expect(APIService.custom.defaultBaseURL.isEmpty)
        #expect(APIService.allCases.filter { !$0.defaultBaseURL.isEmpty }.allSatisfy { URL(string: $0.defaultBaseURL) != nil })
    }

    @Test func detectsServiceFromKey() {
        #expect(APIService.detect(key: " sk-ant-api03-x ") == .anthropic)
        #expect(APIService.detect(key: "sk-or-v1-x") == .openrouter)
        #expect(APIService.detect(key: "AIzaSyX") == .gemini)
        #expect(APIService.detect(key: "sk-proj-x") == .openai)
        #expect(APIService.detect(key: "abc") == nil)
    }

    @Test func defaultModels() {
        #expect(APIService.openai.defaultModel(from: ["gpt-5", "gpt-5-mini", "gpt-5.1-mini", "gpt-5-mini-audio", "o3-mini", "gpt-5-codex-mini"]) == "gpt-5.1-mini")
        #expect(APIService.openai.defaultModel(from: ["gpt-5"]) == nil)
        #expect(APIService.gemini.defaultModel(from: ["gemini-2.5-pro", "gemini-2.5-flash", "gemini-2.5-flash-image", "gemini-2.0-flash-exp", "gemini-2.0-flash"]) == "gemini-2.5-flash")
        #expect(APIService.openrouter.defaultModel(from: ["openai/gpt-5-mini", "anthropic/claude-haiku-4", "anthropic/claude-haiku-5"]) == "anthropic/claude-haiku-5")
        #expect(APIService.openrouter.defaultModel(from: ["openai/gpt-5-mini", "openai/gpt-5-mini-tts", "x/y"]) == "openai/gpt-5-mini")
        #expect(APIService.openrouter.defaultModel(from: ["x/y"]) == nil)
        #expect(APIService.anthropic.defaultModel(from: ["claude-haiku-5"]) == nil)
        #expect(APIService.ollama.defaultModel(from: ["llama"]) == nil)
    }

    @Test func geminiAndModelPrefix() {
        let g = APIService.gemini
        #expect(g.needsKey && g.showsKey && !g.showsAddress)
        #expect(g.defaultBaseURL == "https://generativelanguage.googleapis.com/v1beta/openai")
        #expect(APIConfig.models(status: 200, body: body(#"{"data":[{"id":"models/gemini-flash"},{"id":"gpt-x"}]}"#)) == ["gemini-flash", "gpt-x"])
    }
}
