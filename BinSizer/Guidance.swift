import SwiftUI
import CoreMotion

// MARK: - Spirit level: is the phone flat above the bin?
//
// A bin photo is measured best straight from above. Tilting the phone makes the fruit near one side look
// bigger than on the other side, so the level is part of "ready" and auto capture waits for it.

final class LevelMeter: ObservableObject {
    /// degrees away from pointing straight down
    @Published private(set) var tilt: Double = 0
    /// where the bubble sits, -1...1 each way (screen x to the right, y down)
    @Published private(set) var bubble: CGPoint = .zero
    @Published private(set) var available = false
    private let motion = CMMotionManager()

    static let limit = 5.0      // degrees: within this the photo counts as level

    var level: Bool { !available || tilt <= LevelMeter.limit }

    func start() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        available = true
        motion.deviceMotionUpdateInterval = 1.0 / 30.0
        motion.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let self, let g = m?.gravity else { return }
            // screen up (camera looking down): gravity is (0, 0, -1) in the phone's own axes
            let t = acos(max(-1, min(1, -g.z))) * 180 / .pi
            // a bubble floats to the higher side, against gravity; the screen's y axis points down
            let b = CGPoint(x: max(-1, min(1, -g.x * 4)), y: max(-1, min(1, g.y * 4)))
            if abs(t - self.tilt) > 0.2 { self.tilt = t }
            if hypot(b.x - self.bubble.x, b.y - self.bubble.y) > 0.01 { self.bubble = b }
        }
    }

    func stop() {
        if motion.isDeviceMotionActive { motion.stopDeviceMotionUpdates() }
    }
}

/// Bubble level drawn in the middle of the camera picture.
struct LevelBubble: View {
    @ObservedObject var level: LevelMeter
    var size: CGFloat = 64

    var body: some View {
        let ok = level.level
        ZStack {
            Circle().stroke(Color.white.opacity(0.55), lineWidth: 1.5)
            Circle().stroke(Color.white.opacity(0.35), lineWidth: 1).frame(width: size * 0.36, height: size * 0.36)
            Path { p in
                p.move(to: CGPoint(x: size / 2, y: 6)); p.addLine(to: CGPoint(x: size / 2, y: size - 6))
                p.move(to: CGPoint(x: 6, y: size / 2)); p.addLine(to: CGPoint(x: size - 6, y: size / 2))
            }
            .stroke(Color.white.opacity(0.25), lineWidth: 1)
            Circle()
                .fill(ok ? DS.camGood : DS.camWarn)
                .frame(width: size * 0.26, height: size * 0.26)
                .shadow(color: .black.opacity(0.4), radius: 2)
                .offset(x: level.bubble.x * size * 0.37, y: level.bubble.y * size * 0.37)
                .motion(.interactiveSpring(response: 0.2, dampingFraction: 0.8), value: level.bubble)
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel(tr("ميزان مية", "Spirit level"))
        .accessibilityValue(ok ? tr("مستوي", "Level") : String(format: tr("مايل %.0f درجة", "Tilted %.0f degrees"), level.tilt))
    }
}

// MARK: - Where the fruit is in the frame

enum FrameHint: Equatable {
    case ok, left, right, up, down, closer

    var text: String {
        switch self {
        case .ok: return ""
        case .left: return tr("حرّك الموبايل شمال شوية", "Move the phone a little left")
        case .right: return tr("حرّك الموبايل يمين شوية", "Move the phone a little right")
        case .up: return tr("حرّك الموبايل لقدّام شوية", "Move the phone a little forward")
        case .down: return tr("حرّك الموبايل لورا شوية", "Move the phone a little back")
        case .closer: return tr("قرّب علشان الحبات تملا الإطار", "Move closer so the fruit fills the frame")
        }
    }

    /// From the fruit Live Check sees (portrait-normalized boxes): is the bin in the middle and big enough?
    static func from(_ fruits: [LiveFruit]) -> FrameHint {
        guard fruits.count >= 6 else { return .ok }            // not sure what we see: no advice
        let xs = fruits.map { Double($0.rect.midX) }.sorted(), ys = fruits.map { Double($0.rect.midY) }.sorted()
        // the middle 80 % of the fruit, so one stray fruit doesn't move the frame
        let lo = Int(Double(xs.count) * 0.1), hi = max(lo, Int(Double(xs.count) * 0.9) - 1)
        let x0 = xs[lo], x1 = xs[hi], y0 = ys[lo], y1 = ys[hi]
        let cx = (x0 + x1) / 2, cy = (y0 + y1) / 2
        if cx < 0.38 { return .left }
        if cx > 0.62 { return .right }
        if cy < 0.36 { return .up }
        if cy > 0.64 { return .down }
        if x1 - x0 < 0.45 && y1 - y0 < 0.4 { return .closer }
        return .ok
    }
}
