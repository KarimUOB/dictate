import Foundation

// MARK: - T3 backend

struct T3Error: Error, CustomStringConvertible {
    let description: String
}

final class T3Backend {
    private lazy var token: String? = Keychain.read() // lazy: a Keychain prompt must never block launch

    private func origin() -> String {
        let url = t3Home.appendingPathComponent("server-runtime.json")
        if let d = try? Data(contentsOf: url),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let o = j["origin"] as? String { return o }
        return "http://127.0.0.1:3773"
    }

    private func clientSettings() -> [String: Any] {
        let url = t3Home.appendingPathComponent("client-settings.json")
        guard let d = try? Data(contentsOf: url),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        return j
    }

    /// Mint a scoped bearer token with the t3 CLI and keep it only in the Keychain.
    private func mintToken() throws -> String {
        let p = Process()
        p.executableURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".t3/bin/t3")
        p.arguments = ["auth", "session", "issue", "--scope", "orchestration:operate", "--scope", "orchestration:read",
                       "--ttl", "365d", "--label", "Dictate menu bar app", "--token-only"]
        let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
        try p.run(); p.waitUntilExit()
        let tok = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard p.terminationStatus == 0, tok.count > 40, !tok.contains(" ") else {
            throw T3Error(description: "Could not get a T3 token (is T3 Code running?)")
        }
        Keychain.write(tok)
        log("minted new T3 token")
        return tok
    }

    private func post(_ path: String, body: Data, contentType: String, timeout: TimeInterval) async throws -> [String: Any] {
        for attempt in 0..<2 {
            if token == nil { token = try mintToken() }
            var req = URLRequest(url: URL(string: origin() + path)!)
            req.httpMethod = "POST"
            req.timeoutInterval = timeout
            req.setValue("Bearer \(token!)", forHTTPHeaderField: "Authorization")
            req.setValue(contentType, forHTTPHeaderField: "Content-Type")
            req.httpBody = body
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if (code == 401 || code == 403) && attempt == 0 { token = nil; continue }
            guard code == 200 else {
                throw T3Error(description: "T3 \(path) HTTP \(code): \(String(data: data.prefix(200), encoding: .utf8) ?? "")")
            }
            return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        }
        throw T3Error(description: "T3 auth failed")
    }

    private func customWords(_ s: [String: Any]) -> Any { WordDictionary.shared.forTranscriber() }

    func transcribe(_ samples: [Float]) async throws -> String {
        let s = clientSettings()
        var opts: [String: Any] = [
            "speechLanguage": s["speechLanguage"] ?? "auto",
            "speechTranslateToEnglish": s["speechTranslateToEnglish"] ?? false,
            "speechCustomWords": customWords(s),
            "speechRemoveFillerWords": s["speechRemoveFillerWords"] ?? true,
            "speechSilenceFiltering": s["speechSilenceFiltering"] ?? true,
        ]
        if let cw = s["speechCorrectionWord"] as? String, !cw.trimmingCharacters(in: .whitespaces).isEmpty {
            opts["speechCorrectionWord"] = cw
        }
        let optsData = try JSONSerialization.data(withJSONObject: opts)
        var body = Data()
        var len = UInt32(optsData.count).littleEndian
        body.append(Data(bytes: &len, count: 4))
        body.append(optsData)
        samples.withUnsafeBufferPointer { body.append(Data(buffer: $0)) }
        let j = try await post("/api/voice/transcribe", body: body, contentType: "application/octet-stream", timeout: 120)
        return (j["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cleanup(_ transcript: String) async throws -> String {
        let s = clientSettings()
        var options: [String: Any] = [
            "speechCustomWords": customWords(s),
            "speechPostProcessingPrompt": s["speechPostProcessingPrompt"] ?? ["mode": "default", "customInstructions": ""],
        ]
        if let cw = s["speechCorrectionWord"] as? String, !cw.trimmingCharacters(in: .whitespaces).isEmpty {
            options["speechCorrectionWord"] = cw
        }
        let payload: [String: Any] = [
            "transcript": transcript,
            "draft": ["text": "", "selection": ["start": 0, "end": 0]],
            "options": options,
        ]
        let j = try await post("/api/voice/post-process", body: try JSONSerialization.data(withJSONObject: payload),
                               contentType: "application/json", timeout: 60)
        let t = (j["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? transcript : t
    }
}
