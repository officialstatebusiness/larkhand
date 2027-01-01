import AppKit
import AVFoundation
import Carbon.HIToolbox

/// Camera control of the Mac: turns gestures and head movement into pointer, clicks, scrolling and commands.
/// The camera is off until switched on, and is never switched on by itself when the app starts.
@MainActor
final class HandControl: ObservableObject {
    static let shared = HandControl()

    @Published private(set) var running = false
    @Published private(set) var paused = false
    @Published private(set) var seen = "No hand"
    @Published private(set) var lastGesture = ""
    @Published private(set) var problem = ""
    /// Shapes taught by the person, and what is happening while a new one is taught.
    @Published var shapes: [HandShape] { didSet { if shapes != oldValue { shapeStore.save(shapes) } } }
    @Published private(set) var teaching = ""
    /// What is happening with the eye lesson, or how the last one went.
    @Published private(set) var eyeStatus = ""

    /// Practice: show what is recognised but move and click nothing.
    @Published var practice: Bool { didSet { store.set(practice, forKey: "handPractice") } }
    @Published var headPointer: Bool { didSet { store.set(headPointer, forKey: "headPointer"); head.recentre(); restart() } }
    /// With the head pointer: keeping still for a moment clicks.
    @Published var dwellClick: Bool { didSet { store.set(dwellClick, forKey: "dwellClick") } }
    /// Pointing with a finger: keeping still for a moment clicks.
    @Published var holdClick: Bool { didSet { store.set(holdClick, forKey: "holdClick"); ring.hide() } }
    /// Share of the camera picture that covers the whole screen.
    @Published var reach: Double { didSet { store.set(reach, forKey: "handReach"); restart() } }
    /// What each gesture says to Larkhand. Empty = does nothing.
    @Published var actions: [String: String] { didSet { store.set(actions, forKey: "gestureActions") } }

    static let customGestures: [(key: String, title: String)] = [
        ("swipe.left", "Open hand, flick left"), ("swipe.right", "Open hand, flick right"),
        ("swipe.up", "Open hand, flick up"), ("swipe.down", "Open hand, flick down"),
        ("thumbUp", "Thumbs up (held)"), ("thumbDown", "Thumbs down (held)"),
    ]
    static let defaultActions: [String: String] = [
        "swipe.left": "press control right arrow", "swipe.right": "press control left arrow",
        "swipe.up": "press control up arrow", "swipe.down": "press control down arrow",
        "thumbUp": "", "thumbDown": "",
    ]

    /// Wired to the assistant.
    var runCommand: (String) -> Void = { _ in }
    var startTalking: () -> Void = {}
    var answerIfAsked: (Bool) -> Bool = { _ in false }

    private var tracker: WebTracker?
    private var panel: NSPanel?
    private var panelWatch: NSObjectProtocol?
    private var aiming = false
    private var moves = 0
    private var head = HeadPointer()
    private var tilt = TiltScroller()
    private var media = MediaGesture()
    private var cover = CurtainGesture()
    private var picker = ScreenPicker()
    private var lesson: EyeLesson?
    /// What is happening with the flick lesson, or how the last one went.
    @Published private(set) var flickStatus = ""
    var handZoom: () -> Bool = { Extras.shared.handZoom }
    /// One step of the front app's own zoom, typed as its usual keys. Silent: steps come quickly.
    var zoomStep: (Bool) -> Void = { inward in
        try? Keyboard.press(KeyCombo.make(inward ? kVK_ANSI_Equal : kVK_ANSI_Minus, .maskCommand, "zoom"))
    }
    var learnedFlicks: () -> Bool = { Extras.shared.learnedFlicks }
    var flickStore = FlickStore()
    private(set) lazy var flicks: FlickFilter? = flickStore.load()
    private var flickTrail = FlickTrail()
    private var flickLesson: FlickLesson?
    /// What is happening with the zoom lesson, or how the last one went.
    @Published private(set) var zoomStatus = ""
    private var zoomLesson: ZoomLesson?
    /// The swipe practice, while it runs, and what its screen shows.
    private var trial: SwipePractice?
    @Published private(set) var trialPrompt = ""
    @Published private(set) var trialMarks: [SwipePractice.Mark?] = []
    var trialStore = SwipePracticeStore()
    var showTrial: (HandControl) -> Void = { SwipePracticeWindow.shared.show($0) }
    var clock: () -> TimeInterval = { CACurrentMediaTime() }
    /// When the eyes last said where they look.
    private var gazeAt: TimeInterval = 0
    var deskSwipe: () -> Bool = { Extras.shared.deskSwipe }
    /// The arrow that moves one desktop, with Control held.
    var desktopKey: (Int) -> Void = { try? Keyboard.press(KeyCombo.make($0, .maskControl, "arrow")) }
    private var deskAt: TimeInterval = -10
    private let eyeDot = EyeDot()
    var eyePointing: () -> Bool = { Extras.shared.eyePointing }
    /// The screens, main one first. Tests give their own.
    var screens: () -> [CGRect] = {
        var ids = [CGDirectDisplayID](repeating: 0, count: 8), count: UInt32 = 0
        CGGetActiveDisplayList(8, &ids, &count)
        let main = CGMainDisplayID()
        return [CGDisplayBounds(main)] + ids.prefix(Int(count)).filter { $0 != main }.map { CGDisplayBounds($0) }
    }
    private let shapeStore: HandShapeStore
    private var shapeReader = HandShapeReader()
    private var recorder: (name: String, words: String, run: HandShapeRecorder)?
    /// Whether the open camera page was asked for the face, for head pointer or tilt scrolling.
    private var openedWithFace = false
    private var openedWith = HandSwitches()
    /// While true, flicks turn slides instead of saying their usual words.
    var presenting = false
    var tapKey: (Int) -> Void = { try? Keyboard.press(KeyCombo.make($0, [], "arrow")) }
    /// The left button is held down by a pinch that is carrying something.
    private(set) var dragging = false
    /// Down, dragged and up of one drag carry the same number; some apps and system versions drop a drag without it.
    private var dragNumber: Int64?
    private var drags: Int64 = 0
    private var heardAt: TimeInterval = 0
    /// Where mouse events go, and whether they may be made at all. Tests replace both.
    var mayControl: () -> Bool = { Permissions.accessibilityWorks() }
    /// The optional click magnet: where a click that just misses a button should land.
    var magnetOn: () -> Bool = { Extras.shared.clickMagnet }
    var magnet: (CGPoint) -> CGPoint? = { ClickMagnet.live($0) }
    /// Larkhand is listening or speaking: an open mouth is talk, not a click.
    var talking: () -> Bool = { false }
    var sendEvent: (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }
    private let store: UserDefaults

    private var pointer = CGPoint.zero
    private var lastClick: (time: TimeInterval, point: CGPoint, count: Int64) = (0, .zero, 0)
    private var clickCount: Int64 = 1
    private var posted: [CGPoint] = []
    private var target: CGPoint?
    private var glide: Timer?
    private let ring = HoldRing()
    private var yieldUntil: TimeInterval = 0
    private var dwell: (point: CGPoint, since: TimeInterval, done: Bool) = (.zero, 0, false)

    /// Set from the moment the camera is asked for until it opens; turning off clears it.
    private var starting: UUID?
    private var lockWatch: LockWatch?
    var askCamera: (@escaping @Sendable (Bool) -> Void) -> Void = { AVCaptureDevice.requestAccess(for: .video, completionHandler: $0) }
    /// Tests only: stands in for opening the camera window.
    var cameraOpener: (() -> Void)?

    init(store: UserDefaults = .standard, shapes shapeStore: HandShapeStore = HandShapeStore(),
         lockCenter: NotificationCenter = DistributedNotificationCenter.default()) {
        self.store = store
        self.shapeStore = shapeStore
        shapes = shapeStore.load()
        practice = store.object(forKey: "handPractice") as? Bool ?? true
        headPointer = store.bool(forKey: "headPointer")
        dwellClick = store.bool(forKey: "dwellClick")
        holdClick = store.object(forKey: "holdClick") as? Bool ?? true
        reach = store.object(forKey: "handReach") as? Double ?? 0.5
        actions = store.dictionary(forKey: "gestureActions") as? [String: String] ?? HandControl.defaultActions
        // Sleep, screen lock or a user switch: the camera goes off and stays off.
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.stop() }
            }
        }
        // Locking the screen sends none of those by itself.
        lockWatch = LockWatch(lockCenter) { [weak self] in
            Task { @MainActor in self?.stop() }
        }
    }

    // MARK: On and off

    func start() {
        guard !running, starting == nil else { return }
        problem = ""
        let token = UUID()
        starting = token
        askCamera { [weak self] allowed in
            Task { @MainActor in
                // Turned off, or locked, while macOS was still asking: the camera stays off.
                guard let self, self.starting == token else { return }
                self.starting = nil
                guard allowed else {
                    self.problem = "The camera isn't allowed. Turn it on in System Settings › Privacy & Security › Camera."
                    return
                }
                self.running = true
                self.paused = false
                self.head.recentre()
                if let opener = self.cameraOpener { opener() } else { self.open() }
            }
        }
    }

    /// The camera and hand tracking live in a small floating window, so you can always see when it is looking.
    private func open() {
        let tracker = WebTracker(root: Bundle.main.resourceURL!.appendingPathComponent("web"))
        tracker.onMessage = { [weak self] m in self?.take(m) }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
                            styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "Larkhand camera"
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = tracker.view
        if let screen = NSScreen.main?.visibleFrame { panel.setFrameOrigin(NSPoint(x: screen.maxX - 340, y: screen.minY + 20)) }
        panelWatch = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: panel, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
        panel.orderFrontRegardless()
        self.tracker = tracker
        self.panel = panel
        if Curtain.shared.isUp { curtainChanged(true) }
        openedWithFace = needsFace
        picker.recentre()
        openedWith = Extras.shared.handSwitches
        tilt.reset()
        var page = openedWith
        page.zoomStep = store.double(forKey: ZoomLesson.key)
        tracker.start(reach: reach, face: openedWithFace, extras: page, eyes: eyePointing() ? eyeModel : nil)
    }

    private func close() {
        stopSwipePractice()
        release()
        stopGliding()
        ring.hide()
        if let panelWatch { NotificationCenter.default.removeObserver(panelWatch) }
        panelWatch = nil
        tracker?.stop()
        tracker = nil
        panel?.close()
        panel = nil
    }

    /// The face model is loaded only when something reads the head.
    private var needsFace: Bool {
        let e = Extras.shared
        return headPointer || e.tiltScroll || e.mouthClick || e.headPicksScreen || e.eyePointing
    }

    private func restart() {
        guard running else { return }
        close()
        open()
    }

    /// The camera page is reopened only if a switch changed what it has to do.
    func refreshExtras() {
        if openedWithFace != needsFace || openedWith != Extras.shared.handSwitches { restart() }
    }

    /// The camera window stays above the curtain, so it can still be seen (and so macOS keeps it running).
    func curtainChanged(_ up: Bool) {
        panel?.level = up ? NSWindow.Level(rawValue: Curtain.level.rawValue + 1) : .floating
        if up { release(); stopGliding(); ring.hide(); panel?.orderFrontRegardless() }
    }

    func stop() {
        starting = nil
        running = false
        seen = "No hand"
        if recorder != nil { recorder = nil; teaching = "" }
        if lesson != nil { endLesson("Stopped.") }
        stopLearningFlicks()
        stopLearningZoom()
        flickTrail.clear()
        close()
    }

    // MARK: Each picture

    private static let poses = ["Open_Palm": "Open hand", "Closed_Fist": "Fist", "Victory": "Two fingers",
                                "Thumb_Up": "Thumbs up", "Thumb_Down": "Thumbs down", "Pointing_Up": "Pointing"]

    /// Tests only: act as if the camera were on, without opening it.
    func beginWithoutCamera() { running = true; paused = false }

    func take(_ m: [String: Any]) {
        guard running else { return }
        if let line = m["stats"] as? String {
            HandControl.log(line + " pointerMoves=\(moves) allowed=\(Permissions.accessibilityWorks()) practice=\(practice) paused=\(paused)")
            moves = 0
            return
        }
        if let delegate = m["ready"] as? String { HandControl.log("tracking ready on \(delegate)") }
        if let error = m["error"] as? String {
            HandControl.log("error: \(error)")
            problem = "Hand tracking stopped (\(error))."
            stop()
            return
        }
        if m["looked"] != nil, lesson != nil {
            lesson?.done(at: CACurrentMediaTime())
            nextDot()
            return
        }
        if let good = m["good"] as? Bool, lesson != nil {
            if good, let model = m["learned"], JSONSerialization.isValidJSONObject(model),
               let data = try? JSONSerialization.data(withJSONObject: model) {
                store.set(data, forKey: "eyeModel")
                endLesson("Learned. The pointer follows your eyes when no hand is pointing.")
            } else {
                endLesson("That didn't come out well. Sit still, face a light, and try again.")
            }
            return
        }
        guard m["t"] != nil else { return }
        let now = CACurrentMediaTime()
        heardAt = now
        let pose = m["pose"] as? String ?? ""
        let pinched = m["pinched"] as? Bool ?? false
        let aim = m["aim"] as? [String: Double]
        aiming = aim != nil
        seen = m["hand"] as? Bool != true ? "No hand" : pinched ? "Pinch" : aiming ? "Pointing" : HandControl.poses[pose] ?? "Hand"
        if m["armed"] as? Bool == false && m["hand"] as? Bool == true { seen = "Hold an open hand still to start" }

        let acts = m["acts"] as? [String] ?? []
        let shape = (m["shape"] as? [Double]).flatMap(HandShape.features)
        if let point = m["point"] as? [String: Double], let x = point["x"], let y = point["y"] {
            flickTrail.add(x: x, y: y, at: now)
        } else {
            flickTrail.clear()
        }
        // While flicks are being learned, the hand only shows them: nothing is scrolled or opened.
        if flickLesson != nil {
            if !pinched { for act in acts where FlickLesson.ways.contains(act) { flickLesson?.take(act, path: flickTrail.path(at: now), at: now) } }
            target = nil
            release()
            dwell = (.zero, now, true)
            showFlickLesson(at: now)
            return
        }
        // While swipes are being practised, the hand only shows them: nothing on the Mac moves.
        if trial != nil {
            if let seen = m["trial"] as? [String: Any] { trial?.take(seen["way"] as? String, hand: seen["hand"], at: clock()) }
            target = nil
            release()
            dwell = (.zero, now, true)
            showTrialState()
            return
        }
        // While the zoom is being fitted, the hand only shows how far it likes to travel.
        if zoomLesson != nil {
            if let span = m["span"] as? Double, m["hand"] as? Bool == true { zoomLesson?.take(span, at: now) }
            target = nil
            release()
            dwell = (.zero, now, true)
            showZoomLesson(at: now)
            return
        }
        // While the dots are showing, the hand does nothing: you are looking, not pointing.
        if let current = lesson {
            target = nil
            release()
            dwell = (.zero, now, true)
            if current.stuck(at: now) { endLesson("I couldn't see your eyes. Try again facing a light.") }
            return
        }
        // While a new shape is being shown, the hand does nothing else.
        if recorder != nil {
            record(shape, at: now)
            target = nil
            release()
            dwell = (.zero, now, true)
            tracker?.note(teaching)
            return
        }
        if Extras.shared.curtain && !paused {
            let point = m["point"] as? [String: Double]
            let open = pose == "Open_Palm" && m["upright"] as? Bool == true && !pinched && !aiming && m["armed"] as? Bool != false
            if cover.read(open: open, at: CGPoint(x: point?["x"] ?? 0, y: point?["y"] ?? 0), time: now) {
                if Curtain.shared.isUp { note("Open hand held: uncovered"); Curtain.shared.hide() }
                else if practice { note("Open hand held: would cover the screens") }
                else { note("Open hand held: covered"); Curtain.shared.show() }
            }
        }
        // While covered, nothing else the hand does reaches the hidden screens.
        if Curtain.shared.isUp {
            target = nil
            dwell = (.zero, now, true)
            tracker?.note("Curtain up · " + seen)
            return
        }
        // A fist held pauses or wakes camera control, whatever else is going on.
        if acts.contains("back") {
            paused.toggle()
            if paused { release() }
            note(paused ? "Fist: paused" : "Fist: working again")
        } else if !paused {
            if Extras.shared.headPicksScreen, let yaw = (m["head"] as? [String: Double])?["yaw"] { picker.read(yaw: yaw) }
            if let aim, let x = aim["x"], let y = aim["y"] { move(to: CGPoint(x: x, y: y), at: now) }
            else if !headPointer && !eyePointing() { target = nil }
            if aiming && !pinched && holdClick { checkDwell(at: now, after: 0.9) }
            else if !(headPointer || eyePointing()) || aiming || pinched { dwell = (.zero, now, true); ring.hide() }
            for act in acts { handle(act, pose: pose, pinched: pinched, at: now) }
            if Extras.shared.handShapes, !shapes.isEmpty {
                // A hand that is pointing, pinching or making one of the built-in signs is not a taught shape.
                let free = !aiming && !pinched && HandControl.poses[pose] == nil
                let match = free ? shape.flatMap { HandShape.match($0, in: shapes) } : nil
                if let held = shapeReader.read(match, at: now) {
                    note("\(held.name): \(held.words)")
                    if !practice && !held.words.isEmpty { runCommand(held.words) }
                }
            }
            // Eyes, when switched on and learned, take the place of the head pointer.
            if eyePointing(), !aiming, !pinched, let gaze = m["gaze"] as? [String: Double], let x = gaze["x"], let y = gaze["y"] {
                move(to: CGPoint(x: x, y: y), at: now)
                // Eyes back after a rest (shut, or looking away): the hold to click starts again from now.
                if now - gazeAt > 0.4 { dwell.since = now }
                gazeAt = now
                if dwellClick { checkDwell(at: now, after: 1.6) }
            } else if eyePointing(), !aiming, !pinched, now - gazeAt > 0.4 {
                ring.hide()
            }
            if headPointer, !eyePointing(), !aiming, !pinched, let h = m["head"] as? [String: Double], let yaw = h["yaw"], let pitch = h["pitch"] {
                move(to: head.read(yaw: yaw, pitch: pitch, at: now), at: now)
                if dwellClick { checkDwell(at: now, after: 1.2) }
            }
            if Extras.shared.mediaGesture, let point = m["point"] as? [String: Double], let y = point["y"],
               let action = media.read(pose: pose, y: y, at: now) {
                sound(action, at: now)
            }
            if Extras.shared.tiltScroll, !aiming, !pinched, let roll = (m["head"] as? [String: Double])?["roll"] {
                tiltScroll(roll, at: now)
            }
        }
        tracker?.note((practice ? "Practice · " : "") + (paused ? "Paused · " : "") + seen + (lastGesture.isEmpty ? "" : " · last: \(lastGesture)"))
    }

    private func sound(_ action: MediaGesture.Action, at now: TimeInterval) {
        switch action {
        case .playPause:
            note("Three-finger hold: play or pause")
            if canAct(at: now) { try? Keyboard.tap(.playPause) }
        case .louder, .quieter:
            note(action == .louder ? "Volume up" : "Volume down")
            guard !practice, let level = try? SoundLevel.get() else { return }
            try? SoundLevel.set(max(0, min(100, level + (action == .louder ? 6 : -6))))
        }
    }

    private func tiltScroll(_ roll: Double, at now: TimeInterval) {
        let dy = tilt.read(roll: roll, at: now)
        guard dy != 0 else { return }
        note(dy < 0 ? "Head tilt: scroll down" : "Head tilt: scroll up")
        guard canAct(at: now) else { return }
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
    }

    private func handle(_ act: String, pose: String, pinched: Bool, at now: TimeInterval) {
        switch act {
        case "click":
            note("Pinch: click")
            click(.left, at: now)
        case "mouth":
            guard !talking() else { return }
            note("Mouth open: click")
            click(.left, at: now)
        case "long":
            note("Long pinch: right click")
            click(.right, at: now)
        case "swipeleft", "swiperight":
            // From a plugged-in swipe reader (Web/swipes.js).
            guard !pinched else { return }
            let left = act == "swipeleft"
            run(left ? "swipe.left" : "swipe.right", label: left ? "Swipe left" : "Swipe right")

        case "left", "right", "up", "down":
            guard pinched else {
                if learnedFlicks(), let flicks, let path = flickTrail.path(at: now), !flicks.keeps(act, path) {
                    note("Ignored a stray flick")
                    return
                }
                run("swipe.\(act)", label: "Flick \(act)")
                return
            }
            note("Pinch and drag: scrolling")
            guard canAct(at: now) else { return }
            let dy: Int32 = act == "down" ? 120 : act == "up" ? -120 : 0
            let dx: Int32 = act == "right" ? 120 : act == "left" ? -120 : 0
            CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)?.post(tap: .cghidEventTap)
        case "pick":
            note("Pinch and move: dragging")
            guard canAct(at: now) else { return }
            pointer = HandControl.mouseLocation()
            clickCount = 1
            dragging = true
            drags += 1
            dragNumber = drags
            post(.leftMouseDown, at: pointer)
        case "drop":
            guard dragging else { return }
            note("Let go: dropped")
            if let target { pointer = target; post(.leftMouseDragged, at: pointer) }
            release()
            dwell = (pointer, now, true)
        case "edgeleft", "edgeright", "edgeup", "edgedown":
            guard let move = HandSwitches.edgeScroll(act) else { return }
            note("Edge: scrolling")
            guard canAct(at: now) else { return }
            if let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: move.dy, wheel2: move.dx, wheel3: 0) { sendEvent(e) }
        case "zoomin", "zoomout":
            guard handZoom() else { return }
            note(act == "zoomin" ? "Three fingers: zoom in" : "Three fingers: zoom out")
            guard canAct(at: now) else { return }
            zoomStep(act == "zoomin")
        case "menu":
            note("Two fingers: listening")
            if !practice { startTalking() }
        case "ok", "no":
            // "ok" also comes from a quick pinch without pointing: that only clicks, and never answers a question.
            if act == "ok" && pose != "Thumb_Up" { note("Pinch: click"); click(.left, at: now); return }
            let yes = act == "ok"
            if !practice, answerIfAsked(yes) { note(yes ? "Thumbs up: yes" : "Thumbs down: no") }
            else { run(yes ? "thumbUp" : "thumbDown", label: yes ? "Thumbs up" : "Thumbs down") }
        default:
            break
        }
    }

    /// Lets go of a drag. Safe to call at any time.
    private func release() {
        guard dragging else { return }
        dragging = false
        post(.leftMouseUp, at: pointer)
        dragNumber = nil
    }

    private func click(_ button: CGMouseButton, at now: TimeInterval) {
        guard canAct(at: now) else { return }
        pointer = HandControl.mouseLocation()
        dwell = (pointer, now, true)
        ring.hide()
        if button == .left {
            pullToButton()
            let near = hypot(pointer.x - lastClick.point.x, pointer.y - lastClick.point.y) < 30
            clickCount = near && now - lastClick.time < NSEvent.doubleClickInterval ? min(lastClick.count + 1, 3) : 1
            lastClick = (now, pointer, clickCount)
        } else {
            clickCount = 1
        }
        post(button == .left ? .leftMouseDown : .rightMouseDown, at: pointer, button: button)
        post(button == .left ? .leftMouseUp : .rightMouseUp, at: pointer, button: button)
    }

    /// Start learning a shape: a countdown, then two seconds of holding it in view.
    func teach(name: String, words: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard running, !name.isEmpty else {
            teaching = name.isEmpty ? "Give the shape a name first." : "Turn hand control on first."
            return
        }
        recorder = (name, words.trimmingCharacters(in: .whitespacesAndNewlines), HandShapeRecorder(at: CACurrentMediaTime()))
        teaching = "Get ready…"
    }

    func forget(_ shape: HandShape) { shapes.removeAll { $0.id == shape.id } }

    private func record(_ features: [Double]?, at now: TimeInterval) {
        guard var current = recorder else { return }
        let step = current.run.take(features, at: now)
        recorder = current
        switch step {
        case .getReady(let seconds): teaching = "Show “\(current.name)” in \(seconds)…"
        case .hold: teaching = "Hold it still…"
        case .done(let samples):
            recorder = nil
            shapes.removeAll { $0.name.caseInsensitiveCompare(current.name) == .orderedSame }
            shapes.append(HandShape(name: current.name, words: current.words, samples: samples))
            teaching = "Learned “\(current.name)”."
        case .failed:
            recorder = nil
            teaching = "I didn't see the hand well enough. Try again."
        }
    }

    /// Flick each way a few times, then move about: what you didn't mean is learned.
    func learnFlicks() {
        guard running else { flickStatus = "Turn hand control on first."; return }
        stopGliding()
        flickLesson = FlickLesson(at: CACurrentMediaTime())
        flickStatus = flickLesson?.prompt ?? ""
    }

    func stopLearningFlicks() {
        guard flickLesson != nil else { return }
        flickLesson = nil
        flickStatus = "Stopped."
    }

    func forgetFlicks() {
        flickStore.forget()
        flicks = nil
        flickStatus = "Forgotten."
    }

    private func showFlickLesson(at now: TimeInterval) {
        flickLesson?.tick(at: now)
        guard let current = flickLesson else { return }
        if current.done {
            let filter = FlickFilter(examples: current.examples)
            flickLesson = nil
            flickStatus = filter.report
            if filter.worthUsing { flickStore.save(filter); flicks = filter }
        } else {
            flickStatus = current.prompt
        }
        tracker?.note(flickStatus)
    }

    /// Ten cued swipes, each marked. Saves where the hand was, on this Mac.
    func startSwipePractice() {
        guard running else { trialPrompt = "Turn hand control on first."; return }
        stopSwipePractice()
        stopGliding()
        release()
        ring.hide()
        trial = SwipePractice(at: clock())
        tracker?.run("practise(true)")
        showTrialState()
        showTrial(self)
    }

    /// Ends the practice, keeping what was done so far.
    func stopSwipePractice() {
        guard let current = trial else { return }
        trial = nil
        tracker?.run("practise(false)")
        trialStore.save(current)
        trialPrompt = current.done(at: clock()) ? current.report : "Stopped. " + current.report
    }

    private func showTrialState() {
        guard trial != nil else { return }
        trial?.settle(at: clock())
        guard let current = trial else { return }
        if trialMarks != current.marks { trialMarks = current.marks }
        if current.done(at: clock()) { return stopSwipePractice() }
        let words = current.prompt(at: clock())
        if trialPrompt != words { trialPrompt = words }
    }

    /// Move the hand nearer and farther as you would to zoom: one step is fitted to how far you like to go.
    func learnZoom() {
        guard running else { zoomStatus = "Turn hand control on first."; return }
        stopGliding()
        zoomLesson = ZoomLesson(at: CACurrentMediaTime())
        zoomStatus = zoomLesson?.prompt ?? ""
    }

    func stopLearningZoom() {
        guard zoomLesson != nil else { return }
        zoomLesson = nil
        zoomStatus = "Stopped."
    }

    func forgetZoom() {
        store.removeObject(forKey: ZoomLesson.key)
        zoomStatus = "Forgotten."
        restart()
    }

    private func showZoomLesson(at now: TimeInterval) {
        guard let current = zoomLesson else { return }
        if current.done(at: now) {
            zoomLesson = nil
            if let step = current.step {
                store.set(step, forKey: ZoomLesson.key)
                zoomStatus = "Fitted. One zoom step is now \(Int(((step - 1) * 100).rounded())) percent nearer or farther."
                restart()
            } else {
                zoomStatus = "Your hand didn't travel far enough to tell. Nothing changed."
            }
        } else {
            zoomStatus = current.prompt
        }
        tracker?.note(zoomStatus)
    }

    /// Show the dots, one after another, and learn from them.
    func learnEyes() {
        guard running, eyePointing() else { eyeStatus = "Turn hand control and eye pointing on first."; return }
        stopGliding()
        lesson = EyeLesson(at: CACurrentMediaTime())
        eyeStatus = "Look at each red dot and keep your head still."
        nextDot()
    }

    func stopLearningEyes() { if lesson != nil { endLesson("Stopped.") } }

    private func nextDot() {
        guard let dot = lesson?.dot else {
            eyeDot.hide()
            tracker?.run("learnEyes()")
            return
        }
        eyeDot.show(at: dot)
        tracker?.run("lookAt(\(Double(dot.x)), \(Double(dot.y)))")
    }

    private func endLesson(_ words: String) {
        lesson = nil
        eyeDot.hide()
        tracker?.run("stopLearning()")
        eyeStatus = words
    }

    /// The learned eyes, as text the tracking page can read.
    private var eyeModel: String? {
        guard let data = store.data(forKey: "eyeModel"), (try? JSONSerialization.jsonObject(with: data)) != nil else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func pullToButton() {
        guard magnetOn(), let better = magnet(pointer) else { return }
        pointer = better
        post(.mouseMoved, at: better)
    }

    private func run(_ key: String, label: String) {
        if presenting && key.hasPrefix("swipe.") {
            // A flick to the left turns forward, like turning a page. Up and down do nothing on stage.
            guard key == "swipe.left" || key == "swipe.right" else { return }
            let forward = key == "swipe.left"
            note(forward ? "\(label): next slide" : "\(label): previous slide")
            if !practice && mayControl() { tapKey(forward ? kVK_RightArrow : kVK_LeftArrow) }
            return
        }
        if deskSwipe() && (key == "swipe.left" || key == "swipe.right") {
            desktop(leftSwipe: key == "swipe.left", label: label)
            return
        }
        let normal = (actions[key] ?? "").trimmingCharacters(in: .whitespaces)
        let words = Extras.shared.gestureWords(key, app: NSWorkspace.shared.frontmostApplication?.bundleIdentifier, normal: normal)
        note(words.isEmpty ? label : "\(label): \(words)")
        if !practice && !words.isEmpty { runCommand(words) }
    }

    /// Like a swipe on the trackpad: the hand going left brings in the desktop on the right. One at a time.
    private func desktop(leftSwipe: Bool, label: String) {
        let now = CACurrentMediaTime()
        guard now - deskAt >= 0.8 else { return }
        deskAt = now
        note(leftSwipe ? "\(label): next desktop" : "\(label): previous desktop")
        if canAct(at: now) { desktopKey(leftSwipe ? kVK_RightArrow : kVK_LeftArrow) }
    }

    private func note(_ text: String) { if lastGesture != text { lastGesture = text } }

    private func canAct(at now: TimeInterval) -> Bool {
        if practice || now < yieldUntil { return false }
        if !mayControl() {
            problem = "To move and click, turn on Accessibility for Larkhand (Settings › Permissions)."
            return false
        }
        return true
    }

    private func move(to p: CGPoint, at now: TimeInterval) {
        guard canAct(at: now) else { target = nil; return }
        let all = screens()
        let main = all.first ?? CGDisplayBounds(CGMainDisplayID())
        let screen = Extras.shared.headPicksScreen ? picker.screen(of: all, main: main) : main
        target = CGPoint(x: screen.minX + p.x * (screen.width - 1), y: screen.minY + p.y * (screen.height - 1))
        if glide == nil {
            pointer = HandControl.mouseLocation()
            posted = [pointer]
            glide = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.step() }
            }
        }
    }

    /// The camera looks about 30 times a second; the pointer is drawn towards the newest place 60 times a second.
    private func step() {
        guard let target, running, !paused else { release(); stopGliding(); return }
        // A camera that has gone quiet must not leave the button held.
        if dragging && CACurrentMediaTime() - heardAt > 1.5 { release() }
        // The real mouse or trackpad always wins: it is somewhere the pointer was not put lately.
        let current = HandControl.mouseLocation()
        if !posted.isEmpty && posted.allSatisfy({ hypot(current.x - $0.x, current.y - $0.y) > 40 }) {
            yieldUntil = CACurrentMediaTime() + 1.5
            release()
            stopGliding()
            return
        }
        let gap = hypot(target.x - pointer.x, target.y - pointer.y)
        guard gap > 0.7 else { return }
        let share: CGFloat = gap > 120 ? 0.45 : 0.28
        pointer = CGPoint(x: pointer.x + (target.x - pointer.x) * share, y: pointer.y + (target.y - pointer.y) * share)
        post(dragging ? .leftMouseDragged : .mouseMoved, at: pointer)
        moves += 1
    }

    private func stopGliding() {
        glide?.invalidate()
        glide = nil
        target = nil
        posted = []
    }

    private func checkDwell(at now: TimeInterval, after hold: TimeInterval) {
        guard canAct(at: now) else { ring.hide(); return }
        let spot = target ?? pointer
        if hypot(spot.x - dwell.point.x, spot.y - dwell.point.y) > (dwell.done ? 60 : 35) {
            dwell = (spot, now, false)
            ring.hide()
        } else if !dwell.done {
            if now - dwell.since < hold {
                ring.show(at: pointer, progress: (now - dwell.since) / hold)
                return
            }
            dwell.done = true
            ring.hide()
            clickCount = 1
            pullToButton()
            post(.leftMouseDown, at: pointer)
            post(.leftMouseUp, at: pointer)
            if !Extras.shared.isQuiet() { NSSound(named: "Tink")?.play() }
            note("Held still: click")
        }
    }

    private func post(_ type: CGEventType, at p: CGPoint, button: CGMouseButton = .left) {
        guard let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: button) else { return }
        if type != .mouseMoved { e.setIntegerValueField(.mouseEventClickState, value: clickCount) }
        if type != .mouseMoved, let dragNumber { e.setIntegerValueField(.mouseEventNumber, value: dragNumber) }
        sendEvent(e)
        posted = Array((posted + [p]).suffix(8))
    }

    /// Numbers about the tracking only, for finding faults: ~/Library/Logs/Larkhand-hands.log
    static func log(_ line: String) {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Larkhand-hands.log")
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let text = (old.split(separator: "\n").suffix(200) + ["\(Date().formatted(.iso8601)) \(line)"]).joined(separator: "\n")
        try? (text + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    static func mouseLocation() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }
}

/// Hears the screen being locked. Asks for delivery at once: a menu bar app is rarely the active one, and
/// notices between apps are otherwise held until it is.
final class LockWatch: NSObject {
    static let locked = Notification.Name("com.apple.screenIsLocked")
    static let unlocked = Notification.Name("com.apple.screenIsUnlocked")
    private let center: NotificationCenter
    private let onLock: () -> Void
    private let onUnlock: () -> Void

    init(_ center: NotificationCenter, onUnlock: @escaping () -> Void = {}, onLock: @escaping () -> Void) {
        self.center = center
        self.onLock = onLock
        self.onUnlock = onUnlock
        super.init()
        for (name, heard) in [(Self.locked, #selector(isLocked)), (Self.unlocked, #selector(isUnlocked))] {
            if let between = center as? DistributedNotificationCenter {
                between.addObserver(self, selector: heard, name: name, object: nil, suspensionBehavior: .deliverImmediately)
            } else {
                center.addObserver(self, selector: heard, name: name, object: nil)
            }
        }
    }

    deinit { center.removeObserver(self) }

    @objc private func isLocked() { onLock() }
    @objc private func isUnlocked() { onUnlock() }

    /// What the system itself says right now, in case a notice was missed.
    static var screenIsLockedNow: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
}
