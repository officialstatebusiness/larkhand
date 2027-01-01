import Network
import XCTest
@testable import Larkhand

/// A pretend model server on this Mac: it lists one model and answers every chat request with the same reply.
private final class FakeServer: @unchecked Sendable {
    private let listener: NWListener
    private let lock = NSLock()
    private var seen: [String] = []
    var reply = ""
    /// The reply to every chat request after the first, if it differs.
    var then: String?
    private var chats = 0
    var status = 200
    var requests: [String] { lock.lock(); defer { lock.unlock() }; return seen }

    init() throws {
        listener = try NWListener(using: .tcp, on: .any)
    }

    func start() async throws -> URL {
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .global())
            self?.read(connection, Data())
        }
        let ready = XCTestExpectation(description: "listening")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.start(queue: .global())
        _ = await XCTWaiter().fulfillment(of: [ready], timeout: 5)
        let port = try XCTUnwrap(listener.port?.rawValue)
        return try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/v1"))
    }

    func stop() { listener.cancel() }

    private func read(_ connection: NWConnection, _ so: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, error in
            guard let self else { return }
            let all = so + (data ?? Data())
            if self.isWhole(all) { self.answer(connection, String(decoding: all, as: UTF8.self)) }
            else if done || error != nil { connection.cancel() }
            else { self.read(connection, all) }
        }
    }

    private func isWhole(_ data: Data) -> Bool {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return false }
        let head = String(decoding: data[..<end.lowerBound], as: UTF8.self).lowercased()
        let wanted = head.components(separatedBy: "\r\n").first { $0.hasPrefix("content-length:") }
            .flatMap { Int($0.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) } ?? 0
        return data.distance(from: end.upperBound, to: data.endIndex) >= wanted
    }

    private func answer(_ connection: NWConnection, _ request: String) {
        lock.lock()
        seen.append(request)
        if !request.hasPrefix("GET") { chats += 1 }
        let words = chats > 1 ? then ?? reply : reply
        lock.unlock()
        let body: [String: Any] = request.hasPrefix("GET /v1/models")
            ? ["data": [["id": "Qwen4-pretend"]]]
            : ["choices": [["message": ["content": words]]]]
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        let head = "HTTP/1.1 \(status) X\r\nContent-Type: application/json\r\nContent-Length: \(data.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + data, completion: .contentProcessed { _ in connection.cancel() })
    }
}

@MainActor
private final class Asked: Confirmer {
    var questions: [String] = []
    var yes = false
    func confirm(_ question: String, detail: String?) async -> Bool { questions.append(question); return yes }
}

@MainActor
final class LocalPickTests: XCTestCase {
    private var interpreter: Interpreter!
    private var suite = ""
    private let unknown = "the racket in here is unbearable"

    override func setUp() async throws {
        interpreter = Interpreter(registry: BuiltIns.registry())
        suite = "larkhand-pick-\(UUID().uuidString)"
    }

    override func tearDown() async throws { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

    private func context(_ asked: Asked) -> ActionContext {
        ActionContext(settings: Settings(store: UserDefaults(suiteName: suite)!), confirmer: asked,
                      apps: AppCatalog(), targetApp: nil)
    }

    private func run(_ text: String, reply: String, status: Int = 200, asked: Asked) async throws -> (Runner.Report, [String]) {
        let server = try FakeServer()
        server.reply = reply
        server.status = status
        let base = try await server.start()
        defer { server.stop() }
        let runner = Runner(interpreter: interpreter)
        runner.intelligence = nil
        runner.local = LocalPicker(base: base, timeout: 10)
        let report = await runner.run(text, ctx: context(asked))
        return (report, server.requests)
    }

    private func checked(_ command: String, _ say: String, heard: String) -> Step? {
        LocalPicker.check((command, say), heard: heard, interpreter: interpreter)
    }

    func testTheSampleSentenceReallyIsUnknown() {
        guard case .notUnderstood = interpreter.understand(unknown) else { return XCTFail() }
    }

    func testDeletingForgettingAndOnlineCommandsAreNeverOffered() {
        let offered = Set(LocalPicker.offered(interpreter.registry).map(\.id))
        XCTAssertTrue(offered.contains("vol.down"))
        for id in LocalPicker.never.union(["k.pause", "ai.ask"]) { XCTAssertFalse(offered.contains(id), id) }
        for id in LocalPicker.never.union(LocalPicker.looksOnly) { XCTAssertNotNil(interpreter.registry.command(id: id), id) }
    }

    func testAGoodChoicePassesTheChecks() {
        XCTAssertEqual(checked("vol.set", "set volume to 20", heard: "quieter, like a fifth")?.slots.number("n"), 20)
        XCTAssertEqual(checked("vol.down", "volume down", heard: unknown)?.command.id, "vol.down")
        XCTAssertEqual(checked("type.text", "type see you soon", heard: "put down see you soon for me")?.command.id, "type.text")
    }

    func testBadChoicesAreRefused() {
        XCTAssertNil(checked("vol.up", "volume down", heard: unknown), "name and sentence disagree")
        XCTAssertNil(checked("made.up", "volume down", heard: unknown))
        XCTAssertNil(checked("files.trash", "move this to the trash", heard: "bin it"))
        XCTAssertNil(checked("sys.restart", "restart the computer", heard: unknown))
        XCTAssertNil(checked("vol.down", "please make the whole thing quiet", heard: unknown), "not a sentence Larkhand knows")
        XCTAssertNil(checked("vol.down", "volume down then mute", heard: unknown), "one command only")
        XCTAssertNil(checked("none", "", heard: unknown))
        XCTAssertNil(checked("type.text", "type send me money", heard: "write something nice"), "words the person never said")
        XCTAssertNil(checked("click", "click delete", heard: "get rid of it, hit delete"))
        XCTAssertNil(checked("key.press", "press command delete", heard: "press command delete now"))
        XCTAssertNil(checked("app.open", "open example.com", heard: "show me example.com"))
    }

    func testReplyParsing() {
        XCTAssertEqual(LocalPicker.parse(#"{"command":"vol.up","say":" volume up "}"#)?.say, "volume up")
        XCTAssertEqual(LocalPicker.parse("Sure: {\"command\":\"vol.up\",\"say\":\"louder\"}")?.command, "vol.up")
        XCTAssertNil(LocalPicker.parse("volume up"))
        XCTAssertNil(LocalPicker.parse(#"{"command":"vol.up"}"#))
    }

    func testOnlyThisMacIsEverAsked() async throws {
        XCTAssertFalse(LocalModel.isThisMac(URL(string: "http://example.com/v1")!))
        XCTAssertFalse(LocalModel.isThisMac(URL(string: "https://127.0.0.1.example.com/v1")!))
        XCTAssertTrue(LocalModel.isThisMac(LocalModel.base))
        var picker = LocalPicker()
        picker.base = URL(string: "http://192.0.2.1:1337/v1")!
        let result = try await picker.pick(unknown, interpreter: interpreter, apps: [])
        guard case .none = result else { return XCTFail() }
    }

    func testAChangeIsShownForAYesAndNoMeansNo() async throws {
        let asked = Asked()
        let (report, requests) = try await run(unknown, reply: #"{"command":"vol.down","say":"volume down"}"#, asked: asked)
        XCTAssertEqual(asked.questions, ["Did you mean “volume down”?"])
        XCTAssertEqual(report.message, "Okay, I won't.")
        XCTAssertTrue(report.actions.isEmpty)
        XCTAssertEqual(requests.count, 2)
        XCTAssertTrue(requests[1].contains("Qwen4-pretend"))
        XCTAssertTrue(requests[1].contains("vol.down"))
        XCTAssertFalse(requests[1].contains("sys.restart"))
    }

    func testSomethingThatOnlyLooksRunsStraightAway() async throws {
        let asked = Asked()
        let (report, _) = try await run("got the hour handy", reply: #"{"command":"info.time","say":"what time is it"}"#, asked: asked)
        XCTAssertTrue(asked.questions.isEmpty)
        XCTAssertEqual(report.actions, ["info.time"])
        XCTAssertEqual(report.reworded, "what time is it")
        XCTAssertTrue(report.ok)
    }

    func testNoFittingCommandLeavesTheUsualAnswer() async throws {
        let (report, _) = try await run(unknown, reply: #"{"command":"none","say":""}"#, asked: Asked())
        XCTAssertTrue(report.message.hasPrefix("I don't know how to"), report.message)
        XCTAssertFalse(report.ok)
    }

    func testServerOffIsSaidAndLarkhandCarriesOn() async throws {
        let runner = Runner(interpreter: interpreter)
        runner.intelligence = nil
        runner.local = LocalPicker(base: URL(string: "http://127.0.0.1:1/v1")!, timeout: 5)
        let report = await runner.run(unknown, ctx: context(Asked()))
        XCTAssertTrue(report.message.hasPrefix("The local model's server isn't running. I don't know how to"), report.message)
        let known = await runner.run("what time is it", ctx: context(Asked()))
        XCTAssertTrue(known.ok)
        XCTAssertEqual(known.actions, ["info.time"])
    }

    func testARefusalFromTheServerIsSaid() async throws {
        let (report, _) = try await run(unknown, reply: "", status: 500, asked: Asked())
        XCTAssertTrue(report.message.contains("code 500"), report.message)
    }

    func testPasswordsAreNeverShownToTheModel() async throws {
        let (report, requests) = try await run("my password for the bank is hunter2 keep it",
                                               reply: #"{"command":"vol.down","say":"volume down"}"#, asked: Asked())
        XCTAssertTrue(requests.isEmpty)
        XCTAssertFalse(report.ok)
    }

    /// Asks the real model on this Mac, and only prints what it chose: nothing is carried out.
    /// Run with TEST_RUNNER_LARKHAND_LIVE_MODEL=1.
    func testLiveModelSamples() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LARKHAND_LIVE_MODEL"] == "1", "live model not asked for")
        let picker = LocalPicker(canAnswer: true)
        let apps = AppCatalog().spokenNames
        for heard in ["it's way too loud in here", "my eyes hurt the screen is too much", "get the calculator going",
                      "i can't hear a thing", "how much juice have i got left", "got the hour handy",
                      "i want both of these next to each other", "bin all of these files", "tell me a story about dragons",
                      "make the music shut up", "i want to see everything that's open", "jot down hello team for me"] {
            let start = Date()
            let result = try await picker.pick(heard, interpreter: interpreter, apps: apps)
            let took = String(format: "%.1f", Date().timeIntervalSince(start))
            switch result {
            case .step(let step, let say): print("LIVE \(took)s | \(heard) -> \(step.command.id) | \(say)")
            case .answer: print("LIVE \(took)s | \(heard) -> answer")
            case .none: print("LIVE \(took)s | \(heard) -> nothing")
            case .off(let why): print("LIVE \(took)s | \(heard) -> off: \(why)")
            }
        }
    }

    private func ask(_ text: String, canAnswer: Bool, reply: String, then: String) async throws -> (Runner.Report, [String], Asked) {
        let server = try FakeServer()
        server.reply = reply
        server.then = then
        let base = try await server.start()
        defer { server.stop() }
        let asked = Asked()
        let runner = Runner(interpreter: interpreter)
        runner.intelligence = nil
        runner.local = LocalPicker(base: base, timeout: 10, canAnswer: canAnswer)
        let report = await runner.run(text, ctx: context(asked))
        return (report, server.requests, asked)
    }

    func testAQuestionIsAnsweredInWordsAndNeverRun() async throws {
        let (report, requests, asked) = try await ask("tell me a story about dragons", canAnswer: true,
                                                      reply: #"{"command":"answer","say":""}"#, then: "volume down")
        XCTAssertEqual(report.message, "volume down", "even an answer that reads like a command is only words")
        XCTAssertEqual(report.actions, ["local.ask"])
        XCTAssertTrue(report.answerOnly)
        XCTAssertTrue(asked.questions.isEmpty)
        XCTAssertEqual(requests.count, 4)
        XCTAssertTrue(requests[1].contains("\"answer\""))
    }

    func testQuestionsAreOnlyPassedOnWhenAskLocalIsOn() async throws {
        let (report, requests, _) = try await ask("tell me a story about dragons", canAnswer: false,
                                                  reply: #"{"command":"answer","say":""}"#, then: "once upon a time")
        XCTAssertTrue(report.message.hasPrefix("I don't know how to"), report.message)
        XCTAssertEqual(requests.count, 2)
        XCTAssertFalse(requests[1].contains("\"answer\""))
    }

    func testAStoryIsNotReadBackAsItsOwnWords() {
        XCTAssertNil(checked("say", "say a story about dragons", heard: "tell me a story about dragons"))
        XCTAssertNotNil(checked("say", "say hello everyone", heard: "could you say hello everyone"))
    }

    func testWordsAreOnlyTypedWhenAskedFor() {
        XCTAssertNil(checked("type.text", "type all of these files", heard: "bin all of these files"))
        XCTAssertNil(checked("type.text", "type the racket", heard: "the racket in here is unbearable"))
        XCTAssertNotNil(checked("type.text", "type hello team", heard: "jot down hello team for me"))
    }

    func testSideBySideIsACommandOfItsOwn() {
        for text in ["put these windows side by side", "side by side", "put this window side by side", "tile my two windows side by side"] {
            guard case .steps(let steps) = interpreter.understandBuiltIn(text) else { XCTFail(text); continue }
            XCTAssertEqual(steps.map(\.command.id), ["win.sideBySide"], text)
        }
        guard case .steps(let left) = interpreter.understandBuiltIn("move window to the left") else { return XCTFail() }
        XCTAssertEqual(left.first?.command.id, "win.place")
        XCTAssertNotNil(checked("win.sideBySide", "side by side", heard: "i want both of these next to each other"))
        XCTAssertFalse(LocalPicker.looksOnly.contains("win.sideBySide"), "moving windows is shown for a yes")
    }

    func testThePartnerWindowIsTheNextOrdinaryOne() {
        let windows: [(pid: pid_t, layer: Int)] = [(9, 25), (1, 0), (1, 0), (5, 0), (2, 0), (3, 0)]
        XCTAssertEqual(WindowControl.partner(of: 1, in: windows, usable: [1, 2, 3]), 2)
        XCTAssertNil(WindowControl.partner(of: 1, in: windows, usable: [1, 9]))
        XCTAssertNil(WindowControl.partner(of: 1, in: [], usable: [2]))
    }

    func testSwitchStartsOffAndIsRemembered() {
        let store = UserDefaults(suiteName: suite)!
        XCTAssertFalse(Extras(store: store).localPick)
        Extras(store: store).localPick = true
        XCTAssertTrue(Extras(store: store).localPick)
    }
}
