import CoreGraphics
import Foundation

/// Speed-aware smoothing: steady when the hand is still, quick when it moves.
struct SmoothedValue {
    private var value: CGFloat?
    private var speed: CGFloat = 0
    private var time: TimeInterval = 0

    mutating func next(_ x: CGFloat, at t: TimeInterval) -> CGFloat {
        guard let last = value else { value = x; time = t; speed = 0; return x }
        let dt = CGFloat(max(t - time, 0.001))
        time = t
        func alpha(_ cutoff: CGFloat) -> CGFloat { let r = 2 * .pi * cutoff * dt; return r / (r + 1) }
        speed += alpha(1.0) * ((x - last) / dt - speed)
        let smoothed = last + alpha(1.2 + 6 * abs(speed)) * (x - last)
        value = smoothed
        return smoothed
    }

    mutating func reset() { value = nil; speed = 0 }
}

/// Head turning as a pointer. Angles are in radians, measured from where you looked when it started.
struct HeadPointer {
    /// Turn needed to travel from the middle of the screen to its edge.
    var range = CGSize(width: 0.30, height: 0.20)
    private var neutral: (yaw: CGFloat, pitch: CGFloat)?
    private var smoothX = SmoothedValue(), smoothY = SmoothedValue()

    mutating func recentre() { neutral = nil; smoothX.reset(); smoothY.reset() }

    mutating func read(yaw: CGFloat, pitch: CGFloat, at time: TimeInterval) -> CGPoint {
        if neutral == nil { neutral = (yaw, pitch) }
        let n = neutral!
        // Seen through a mirrored view: turning to your left moves the pointer left.
        let x = 0.5 - (yaw - n.yaw) / (range.width * 2)
        let y = 0.5 + (pitch - n.pitch) / (range.height * 2)
        return CGPoint(x: smoothX.next(min(max(x, 0), 1), at: time), y: smoothY.next(min(max(y, 0), 1), at: time))
    }
}

/// With more than one screen, turning your head says which one the hand is pointing on.
/// The first look after switching on counts as facing the main screen.
struct ScreenPicker {
    /// Head turn that crosses to the next screen, and how far back it must come to return.
    var cross = 0.25
    var back = 0.10
    private var neutral: Double?
    /// Screens away from the main one: positive to the left.
    private(set) var turned = 0

    mutating func recentre() { neutral = nil; turned = 0 }

    mutating func read(yaw: Double) {
        if neutral == nil { neutral = yaw }
        let d = yaw - neutral!
        // Come back first, with some slack so it doesn't flicker; then go further.
        while turned > 0 && d < cross * Double(2 * turned - 1) - back { turned -= 1 }
        while turned < 0 && d > back - cross * Double(-2 * turned - 1) { turned += 1 }
        while turned >= 0 && turned < 3 && d > cross * Double(2 * turned + 1) { turned += 1 }
        while turned <= 0 && turned > -3 && d < -cross * Double(-2 * turned + 1) { turned -= 1 }
    }

    /// The screen meant, out of all of them (any order), starting from the main one.
    func screen(of screens: [CGRect], main: CGRect) -> CGRect {
        let row = screens.sorted { $0.midX < $1.midX }
        guard let at = row.firstIndex(of: main) else { return main }
        return row[min(max(at - turned, 0), row.count - 1)]
    }
}
