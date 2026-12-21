import SwiftUI
import ARKit
import UIKit

// MARK: - LiDAR calibration with the blue balls of known size
//
// The phone finds the blue balls in the live camera picture and measures them the way Live Check measures fruit,
// which gives the Live Check factor. A full-resolution photo is sent to the PC, which measures them the way it
// measures fruit in bin photos, which gives the PC factor. Both are applied with one button.

struct LiveBall: Identifiable {
    let id = UUID()
    let u: Double      // portrait 0..1
    let v: Double
    let r: Double      // radius, 0..1 of the portrait width
    let dmm: Double    // raw diameter (no correction)
}

final class BallFinder: ObservableObject {
    @Published var balls: [LiveBall] = []
    /// recent raw readings, to average out noise
    private(set) var recent: [Double] = []
    private var busy = false
    private var last = 0.0
    private let queue = DispatchQueue(label: "gsort.balls", qos: .userInitiated)

    var average: Double? {
        guard recent.count >= 6 else { return nil }
        let s = recent.sorted()
        let mid = s[s.count / 4..<max(s.count / 4 + 1, s.count * 3 / 4)]      // middle half
        return mid.reduce(0, +) / Double(mid.count)
    }

    func reset() { recent.removeAll(); balls = [] }

    func process(_ frame: ARFrame) {
        let now = CACurrentMediaTime()
        guard !busy, now - last > 0.25 else { return }
        busy = true
        last = now
        let pixel = frame.capturedImage
        let depth = frame.sceneDepth?.depthMap
        let k = frame.camera.intrinsics
        let f = Double(k[0][0] + k[1][1]) / 2.0
        queue.async { [weak self] in
            guard let self else { return }
            let found = BallFinder.find(pixel: pixel, depth: depth, f: f)
            DispatchQueue.main.async {
                self.balls = found
                for b in found where b.dmm > 0 { self.recent.append(b.dmm) }
                if self.recent.count > 40 { self.recent.removeFirst(self.recent.count - 40) }
                self.busy = false
            }
        }
    }

    /// Blue = high Cb, low Cr in the camera's YCbCr picture. Works on the half-size colour plane, every 2nd point.
    static func find(pixel: CVPixelBuffer, depth: CVPixelBuffer?, f: Double) -> [LiveBall] {
        guard CVPixelBufferGetPlaneCount(pixel) >= 2 else { return [] }
        CVPixelBufferLockBaseAddress(pixel, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixel, .readOnly) }
        let W = Double(CVPixelBufferGetWidth(pixel)), H = Double(CVPixelBufferGetHeight(pixel))   // landscape
        let cw = CVPixelBufferGetWidthOfPlane(pixel, 1), ch = CVPixelBufferGetHeightOfPlane(pixel, 1)
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pixel, 1) else { return [] }
        let row = CVPixelBufferGetBytesPerRowOfPlane(pixel, 1)
        let step = 2
        let gw = cw / step, gh = ch / step
        var mask = [Bool](repeating: false, count: gw * gh)
        for gy in 0..<gh {
            let line = base.advanced(by: gy * step * row).assumingMemoryBound(to: UInt8.self)
            for gx in 0..<gw {
                let cb = Int(line[gx * step * 2]), cr = Int(line[gx * step * 2 + 1])
                mask[gy * gw + gx] = cb > 150 && cr < 120 && cb - cr > 45
            }
        }
        // connected groups of blue points
        var seen = [Bool](repeating: false, count: gw * gh)
        var blobs: [(n: Int, x0: Int, y0: Int, x1: Int, y1: Int, sx: Int, sy: Int)] = []
        var stack: [Int] = []
        for i in 0..<(gw * gh) where mask[i] && !seen[i] {
            var n = 0, x0 = gw, y0 = gh, x1 = 0, y1 = 0, sx = 0, sy = 0
            stack.append(i); seen[i] = true
            while let j = stack.popLast() {
                let x = j % gw, y = j / gw
                n += 1; sx += x; sy += y
                x0 = min(x0, x); y0 = min(y0, y); x1 = max(x1, x); y1 = max(y1, y)
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    let nx = x + dx, ny = y + dy
                    if nx >= 0, ny >= 0, nx < gw, ny < gh {
                        let q = ny * gw + nx
                        if mask[q] && !seen[q] { seen[q] = true; stack.append(q) }
                    }
                }
            }
            if n >= 40 { blobs.append((n, x0, y0, x1, y1, sx, sy)) }
        }
        let scale = Double(step) * (W / Double(cw))     // grid point -> full picture pixels
        var out: [LiveBall] = []
        for b in blobs.sorted(by: { $0.n > $1.n }).prefix(2) {
            let bw = Double(b.x1 - b.x0 + 1), bh = Double(b.y1 - b.y0 + 1)
            let fill = Double(b.n) / (bw * bh)
            guard fill > 0.6, max(bw, bh) / min(bw, bh) < 1.35 else { continue }   // round-ish
            let rpx = sqrt(Double(b.n) / Double.pi) * scale                      // radius from the area
            let lx = Double(b.sx) / Double(b.n) * scale, ly = Double(b.sy) / Double(b.n) * scale
            let u = 1 - ly / H, v = lx / W                                          // landscape -> portrait
            var d = 0.0
            if let depth, let z = LiveDetector.depthAt(depth, u: u, v: v) {
                let s = sin(atan(rpx / f))
                d = 2.0 * z * s / max(1.0 - s, 1e-6) * 1000.0
            }
            out.append(LiveBall(u: u, v: v, r: rpx / H, dmm: d))
        }
        return out
    }
}

struct CalibOverlay: View {
    let balls: [LiveBall]
    let factor: Double

    var body: some View {
        GeometryReader { g in
            let s = max(g.size.width / 1440.0, g.size.height / 1920.0)
            let ox = (g.size.width - 1440.0 * s) / 2, oy = (g.size.height - 1920.0 * s) / 2
            ForEach(balls) { b in
                let cx = ox + b.u * 1440.0 * s, cy = oy + b.v * 1920.0 * s, r = b.r * 1440.0 * s
                Circle().stroke(Color.yellow, lineWidth: 3)
                    .frame(width: 2 * r, height: 2 * r).position(x: cx, y: cy)
                if b.dmm > 0 {
                    Text(verbatim: String(format: "%.1f", b.dmm * factor))
                        .font(.system(size: 15, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(.black)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.yellow, in: RoundedRectangle(cornerRadius: 5))
                        .position(x: cx, y: cy)
                }
            }
        }
        .allowsHitTesting(false)
        .environment(\.layoutDirection, .leftToRight)
    }
}

struct CalibResult: Decodable {
    struct Ball: Decodable { let d_raw: Double; let d_now: Double; let z_cm: Double }
    let ok: Bool
    let message: String?
    let balls: [Ball]?
    let ball_mm: Double?
    let current: Double?
    let factor: Double?
    let now_mm: Double?
    let after_mm: Double?
    let warning: String?
}

enum CalibAPI {
    static func measure(_ p: CapturePacket, host: String) async -> CalibResult? {
        guard let u = API.url(host, "/api/calibrate_balls"),
              let meta = try? JSONSerialization.data(withJSONObject: p.meta) else { return nil }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        let boundary = "GSortCal-" + UUID().uuidString
        req.setValue("multipart/form-data; boundary=" + boundary, forHTTPHeaderField: "Content-Type")
        var body = Data()
        func text(_ s: String) { body.append(s.data(using: .utf8)!) }
        func file(_ name: String, _ data: Data) {
            text("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"\(name).bin\"\r\n")
            text("Content-Type: application/octet-stream\r\n\r\n")
            body.append(data); text("\r\n")
        }
        file("image", p.jpeg)
        if let d = p.depth { file("depth", d) }
        if let c = p.confidence { file("confidence", c) }
        if let d = p.depths { file("depths", d) }
        if let c = p.confs { file("confs", c) }
        text("--\(boundary)\r\nContent-Disposition: form-data; name=\"meta\"\r\n\r\n")
        body.append(meta)
        text("\r\n--\(boundary)--\r\n")
        guard let (data, _) = try? await URLSession.shared.upload(for: req, from: body) else { return nil }
        return try? JSONDecoder().decode(CalibResult.self, from: data)
    }

    static func apply(_ factor: Double, host: String) async -> Bool {
        guard let u = API.url(host, "/api/calibrate_balls/apply") else { return false }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["factor": factor])
        guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200,
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return (j["ok"] as? Bool) == true
    }
}

/// The result after the calibration photo: what was measured, the new factors, and one button to apply both.
struct CalibResultView: View {
    let result: CalibResult
    let liveRaw: Double?          // Live Check reading of the balls before correction
    let ballMM: Double
    let host: String
    @Binding var liveFactor: Double
    var close: () -> Void
    @State private var saving = false
    @State private var done: String? = nil
    @State private var applied = false
    /// the phone's own bin analysis uses the same correction as the PC
    @AppStorage("phoneSizeFactor") private var phoneFactor: Double = 1.0

    private var newLive: Double? {
        guard let r = liveRaw, r > 0 else { return nil }
        let f = ballMM / r
        return (0.6...1.5).contains(f) ? f : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                if result.ok, let f = result.factor {
                    Section {
                        if let u = API.url(host, "/api/calibrate_balls/last.jpg") {
                            AsyncImage(url: u) { $0.resizable().scaledToFit() } placeholder: { ProgressView() }
                                .frame(maxHeight: 260)
                        }
                        ForEach(Array((result.balls ?? []).enumerated()), id: \.offset) { p in
                            HStack {
                                Text(tr("الكورة \(p.offset + 1)", "Ball \(p.offset + 1)"))
                                Spacer()
                                Text(verbatim: String(format: "%.1f", p.element.d_now) + " " + tr("مم", "mm")).monospacedDigit()
                                Text(verbatim: "· " + String(format: "%.0f", p.element.z_cm) + " " + tr("سم", "cm"))
                                    .foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                        if let w = result.warning, !w.isEmpty {
                            Label(w, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.footnote)
                        }
                    } header: {
                        Text(tr("القياس دلوقتي (المفروض \(Int(ballMM)) مم)", "Measured now (should be \(Int(ballMM)) mm)"))
                    }
                    Section {
                        row(tr("تصوير الصناديق (الكمبيوتر)", "Bin photos (PC)"), result.current ?? 1, f,
                            tr("بعد التصحيح: \(String(format: "%.1f", result.after_mm ?? 0)) مم", "After: \(String(format: "%.1f", result.after_mm ?? 0)) mm"))
                        if let nl = newLive {
                            row("Live Check", liveFactor, nl,
                                tr("بعد التصحيح: \(String(format: "%.1f", (liveRaw ?? 0) * nl)) مم", "After: \(String(format: "%.1f", (liveRaw ?? 0) * nl)) mm"))
                        } else {
                            Text(tr("Live Check: ملقتش الكور في الكاميرا كفاية علشان أعايره. وجّه الكاميرا عليهم ثواني قبل ما تصوّر.",
                                    "Live Check: the balls were not seen long enough to calibrate it. Point the camera at them for a few seconds first."))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    } header: {
                        Text(tr("معامل التصحيح", "Correction factor"))
                    }
                    Section {
                        Button {
                            Task { await apply(f) }
                        } label: {
                            if saving { ProgressView() } else { Text(tr("طبّق المعايرة", "Apply calibration")).bold() }
                        }
                        .disabled(saving || applied)     // a failed try can be tried again
                        if let done {
                            Label(done, systemImage: applied ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(applied ? DS.success : DS.warning)
                                .transition(.opacity)
                        }
                    } footer: {
                        Text(tr("المعامل الجديد بيتطبّق على الصور الجديدة. الصناديق القديمة تقدر تعدّلها من صفحة المعايرة في الداشبورد.",
                                "The new factor applies to new photos. Old bins can be updated from the Calibration page of the dashboard."))
                    }
                } else {
                    Section {
                        Label(result.message ?? tr("حصلت مشكلة", "Something went wrong"), systemImage: "xmark.octagon.fill")
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(tr("نتيجة المعايرة", "Calibration result"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("قفل", "Close"), action: close) } }
        }
    }

    private func row(_ title: String, _ old: Double, _ new: Double, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                Spacer()
                Text(verbatim: String(format: "× %.3f  →  × %.3f", old, new)).monospacedDigit().bold()
            }
            Text(note).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func apply(_ f: Double) async {
        saving = true
        let ok = await CalibAPI.apply(f, host: host)
        if ok, let nl = newLive { liveFactor = nl }
        if ok { phoneFactor = f }
        saving = false
        if ok { Haptics.success() } else { Haptics.error() }
        animate {
            applied = ok
            done = ok ? tr("اتطبّقت المعايرة", "Calibration applied") : tr("مقدرتش أوصل للكمبيوتر، جرّب تاني", "Couldn't reach the PC, try again")
        }
    }
}
