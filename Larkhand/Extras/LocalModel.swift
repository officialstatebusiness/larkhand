import Foundation

/// Asks a model served on this Mac a question. It only ever returns text: the answer is shown and spoken,
/// never read as a command.
enum LocalModel {
    /// Both can be changed: defaults write io.github.officialstatebusiness.larkhand localModelAddress "http://127.0.0.1:8080/v1"
    /// (and localModelName). An address that isn't on this Mac is ignored.
    static var base: URL {
        let usual = URL(string: "http://127.0.0.1:1337/v1")!
        guard let set = UserDefaults.standard.string(forKey: "localModelAddress").flatMap(URL.init(string:)), isThisMac(set) else { return usual }
        return set
    }
    static var address: URL { base.appendingPathComponent("chat/completions") }
    static var model: String { UserDefaults.standard.string(forKey: "localModelName") ?? "Qwen4" }

    /// Only an address on this Mac is ever talked to.
    static func isThisMac(_ url: URL) -> Bool { url.scheme == "http" && ["127.0.0.1", "::1", "localhost"].contains(url.host ?? "") }

    /// One request, straight to this Mac: no proxy, no stored data, no redirects. Returns the body and status code.
    static func send(_ request: URLRequest) async throws -> (Data, Int) {
        guard let url = request.url, isThisMac(url) else { throw LarkhandError.cannotDo("That address isn't on this Mac.") }
        let setup = URLSessionConfiguration.ephemeral
        setup.connectionProxyDictionary = [:]
        let session = URLSession(configuration: setup, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// The name the server lists the model under. Throws if the server can't be reached.
    static func modelName(base: URL = base) async throws -> String {
        let (data, _) = try await send(URLRequest(url: base.appendingPathComponent("models"), timeoutInterval: 5))
        return pick(from: data)
    }

    /// The server lists the model under a longer name ("Qwen4-…"); use that one, or else the first it has.
    static func pick(from data: Data?) -> String {
        guard let data, let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let all = top["data"] as? [[String: Any]] else { return model }
        let names = all.compactMap { $0["id"] as? String }
        return names.first { $0 == model } ?? names.first { $0.hasPrefix(model) } ?? names.first ?? model
    }

    static func request(_ question: String, model: String = model, base: URL = base) throws -> URLRequest {
        var r = URLRequest(url: base.appendingPathComponent("chat/completions"), timeoutInterval: 90)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "stream": false, "max_tokens": 1024,
            "messages": [["role": "system", "content": "Answer briefly, in a few plain sentences. No formatting."],
                         ["role": "user", "content": question]],
        ] as [String: Any])
        return r
    }

    /// The answer's text, without any thinking-out-loud block. Nil if there is none.
    static func answer(from data: Data) -> String? {
        guard let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choice = (top["choices"] as? [[String: Any]])?.first,
              let message = choice["message"] as? [String: Any],
              var text = message["content"] as? String else { return nil }
        text = text.replacingOccurrences(of: "(?s)<think>.*?(</think>|$)", with: "", options: .regularExpression)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    static func ask(_ question: String, base: URL = base) async throws -> String {
        let data: Data, code: Int
        do {
            let name = try? await modelName(base: base)
            try Task.checkCancellation()
            (data, code) = try await send(request(question, model: name ?? model, base: base))
        } catch is CancellationError {
            throw LarkhandError.cancelled
        } catch {
            throw LarkhandError.cannotDo("The local model didn't answer. Check that its server is running on this Mac.")
        }
        guard code == 200 else { throw LarkhandError.cannotDo("The local model refused the question (code \(code)).") }
        guard let text = answer(from: data) else { throw LarkhandError.cannotDo("The local model sent back no answer.") }
        return text
    }

    /// A redirect could point off this Mac, so none is followed.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
