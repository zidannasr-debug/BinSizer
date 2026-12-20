import ARKit
import CoreML
import SwiftUI
import Vision

// MARK: - Crops (shared by both modes)

struct Crop {
    let name: String           // key sent to the PC (Arabic)
    let en: String
    var display: String { tr(name, en) }
    let sizeBounds: [Double]   // mm, class limits
    let dmin: Double
    let dmax: Double
    /// lemons are measured across their short axis, round and flat fruit across the long one
    var minorAxis: Bool { WeightModels.axis(name) == "minor" }
    func grams(_ dmm: Double) -> Double { WeightModels.grams(dmm, crop: name) }
}

/// Weight from diameter for each crop: grams = k * (diameter in cm) ^ b.
/// The values come from the PC (where they are tuned by weighing fruit); built-in ones until then.
enum WeightModels {
    struct Model: Codable { let k: Double; let b: Double; let axis: String? }
    private static let key = "weightModels"
    /// read from the Live Check thread and written from the main thread: guarded by a lock
    private static let lock = NSLock()
    private static let builtIn: [String: Model] = [
        "برتقال": Model(k: 0.87 * 0.97 * Double.pi / 6, b: 3, axis: "major"),
        "يوسفي": Model(k: 0.83 * 0.80 * Double.pi / 6, b: 3, axis: "major"),
        "ليمون": Model(k: 0.90 * 1.30 * Double.pi / 6, b: 3, axis: "minor"),
    ]
    private static var _saved: [String: Model] = {
        if let d = UserDefaults.standard.data(forKey: key), let m = try? JSONDecoder().decode([String: Model].self, from: d) { return m }
        return [:]
    }()
    static var saved: [String: Model] {
        get { lock.lock(); defer { lock.unlock() }; return _saved }
        set { lock.lock(); _saved = newValue; lock.unlock() }
    }
    static func model(_ crop: String) -> Model { saved[crop] ?? builtIn[crop] ?? builtIn["برتقال"]! }
    static func axis(_ crop: String) -> String { model(crop).axis ?? (crop == "ليمون" ? "minor" : "major") }
    static func grams(_ dmm: Double, crop: String) -> Double {
        let m = model(crop)
        return dmm > 0 ? m.k * pow(dmm / 10.0, m.b) : 0
    }
    static func refresh() async {
        guard let m = try? await StatsAPI.get([String: Model].self, "/api/weight_models"), !m.isEmpty else { return }
        await MainActor.run {
            saved = m
            if let d = try? JSONEncoder().encode(m) { UserDefaults.standard.set(d, forKey: key) }
        }
    }
}

enum Crops {
    static let all: [Crop] = [
        Crop(name: "برتقال", en: "Orange", sizeBounds: [55, 65, 75, 85], dmin: 50, dmax: 120),
        Crop(name: "يوسفي", en: "Mandarin", sizeBounds: [45, 55, 65, 75], dmin: 40, dmax: 100),
        Crop(name: "ليمون", en: "Lemon", sizeBounds: [45, 55, 65, 75], dmin: 35, dmax: 100),
    ]
    static func named(_ n: String) -> Crop { all.first { $0.name == n } ?? all[0] }

    static func labels(_ b: [Double]) -> [String] {
        guard let first = b.first, let last = b.last else { return [tr("الكل", "All")] }
        var out = [tr("أقل من \(Int(first))", "< \(Int(first))")]
        for i in 0..<(b.count - 1) { out.append("\(Int(b[i]))–\(Int(b[i + 1]))") }
        out.append("\(Int(last))+")
        return out
    }

    static func classIndex(_ d: Double, _ b: [Double]) -> Int { b.filter { d >= $0 }.count }
}

let classColors: [Color] = [
    Color(red: 0.36, green: 0.62, blue: 0.95), Color(red: 0.25, green: 0.80, blue: 0.78),
    Color(red: 0.45, green: 0.85, blue: 0.40), Color.white,
    Color(red: 0.90, green: 0.45, blue: 0.90), Color(red: 0.95, green: 0.35, blue: 0.35),
]

// MARK: - On-device detector

struct LiveFruit: Identifiable {
    let id = UUID()
    let rect: CGRect      // portrait image, normalized, top-left origin
    let dmm: Double       // 0 when no depth
}

final class LiveDetector: ObservableObject {
    @Published var fruits: [LiveFruit] = []
    @Published var fps: Double = 0
    @Published var frozen = false
    @Published private(set) var modelError: String?

    var crop: Crop = Crops.all[0]
    var sizeFactor: Double = 1.0
    /// every analysed frame with its fruits (used by the quality check)
    var onResult: ((CVPixelBuffer, [LiveFruit]) -> Void)?
    private var request: VNCoreMLRequest?
    private let queue = DispatchQueue(label: "gsort.live", qos: .userInitiated)
    private var busy = false
    private var last = CACurrentMediaTime()
    // general model: citrus is reported as "orange" (sometimes "apple")
    private let allowed: Set<String> = ["orange", "apple"]

    init() {
        guard let url = Bundle.main.url(forResource: "FruitDetector", withExtension: "mlmodelc") else {
            modelError = tr("موديل الفحص اللايف مش موجود في النسخة دي من التطبيق.", "The Live Check model is missing from this version of the app.")
            return
        }
        do {
            let cfg = MLModelConfiguration()
            cfg.computeUnits = .all            // Neural Engine when available
            let ml = try MLModel(contentsOf: url, configuration: cfg)
            let req = VNCoreMLRequest(model: try VNCoreMLModel(for: ml))
            req.imageCropAndScaleOption = .scaleFill
            request = req
        } catch {
            modelError = tr("الموديل ما اشتغلش: ", "The model failed to start: ") + error.localizedDescription
        }
    }

    func process(_ frame: ARFrame) {
        guard !frozen, !busy, let req = request else { return }
        busy = true
        let pixel = frame.capturedImage
        let depth = frame.sceneDepth?.depthMap
        let k = frame.camera.intrinsics
        let f = Double(k[0][0] + k[1][1]) / 2.0
        let landW = Double(CVPixelBufferGetWidth(pixel))
        let landH = Double(CVPixelBufferGetHeight(pixel))
        let crop = self.crop
        let factor = self.sizeFactor
        queue.async { [weak self] in
            guard let self else { return }
            let handler = VNImageRequestHandler(cvPixelBuffer: pixel, orientation: .right, options: [:])
            try? handler.perform([req])
            let obs = (req.results as? [VNRecognizedObjectObservation]) ?? []
            var out: [LiveFruit] = []
            for o in obs {
                guard let top = o.labels.first, self.allowed.contains(top.identifier), o.confidence > 0.2 else { continue }
                let b = o.boundingBox
                let rect = CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
                // portrait width = landscape height; the size is the equatorial diameter of the crop
                let wpx = Double(b.width) * landH, hpx = Double(b.height) * landW
                let rpx = 0.5 * (crop.minorAxis ? min(wpx, hpx) : max(wpx, hpx))
                var d = 0.0
                if let depth, let z = LiveDetector.depthAt(depth, u: Double(rect.midX), v: Double(rect.midY)) {
                    let s = sin(atan(rpx / f))
                    d = 2.0 * z * s / max(1.0 - s, 1e-6) * 1000.0 * factor
                    if d < crop.dmin * 0.7 || d > crop.dmax * 1.3 { continue }
                }
                out.append(LiveFruit(rect: rect, dmm: d))
            }
            let now = CACurrentMediaTime()
            DispatchQueue.main.async {
                if !self.frozen {
                    self.fruits = out
                    self.onResult?(pixel, out)
                }
                let dt = now - self.last
                self.last = now
                if dt > 0 { self.fps = self.fps * 0.8 + 0.2 / dt }
                self.busy = false
            }
        }
    }

    /// depth (m) near a point given in portrait-normalized coordinates
    static func depthAt(_ buf: CVPixelBuffer, u: Double, v: Double) -> Double? {
        CVPixelBufferLockBaseAddress(buf, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buf, .readOnly) }
        let w = CVPixelBufferGetWidth(buf), h = CVPixelBufferGetHeight(buf)
        guard let base = CVPixelBufferGetBaseAddress(buf) else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(buf)
        let cx = Int(v * Double(w)), cy = Int((1 - u) * Double(h))
        guard cx >= 0, cx < w, cy >= 0, cy < h else { return nil }
        var vals: [Float] = []
        for yy in max(0, cy - 2)...min(h - 1, cy + 2) {
            let row = base.advanced(by: yy * rowBytes).assumingMemoryBound(to: Float32.self)
            for xx in max(0, cx - 2)...min(w - 1, cx + 2) {
                let z = row[xx]
                if z.isFinite && z > 0.1 && z < 5 { vals.append(z) }
            }
        }
        guard !vals.isEmpty else { return nil }
        vals.sort()
        return Double(vals[vals.count / 4])
    }
}

// MARK: - Overlay drawn over the camera picture

struct LiveOverlay: View {
    let fruits: [LiveFruit]
    let crop: Crop
    var quality: LiveQuality? = nil

    var body: some View {
        GeometryReader { g in
            // the camera picture (3:4 portrait) fills the screen and is cropped at the sides
            let s = max(g.size.width / 1440.0, g.size.height / 1920.0)
            let ox = (g.size.width - 1440.0 * s) / 2
            let oy = (g.size.height - 1920.0 * s) / 2
            ZStack(alignment: .topLeading) {
                ForEach(fruits) { fr in
                    let cx = ox + fr.rect.midX * 1440.0 * s
                    let cy = oy + fr.rect.midY * 1920.0 * s
                    let r = 0.25 * (fr.rect.width * 1440.0 + fr.rect.height * 1920.0) * s
                    let col = fr.dmm > 0 ? classColors[Crops.classIndex(fr.dmm, crop.sizeBounds) % classColors.count] : Color.white.opacity(0.6)
                    Circle()
                        .stroke(col, lineWidth: 2.5)
                        .frame(width: 2 * r, height: 2 * r)
                        .position(x: cx, y: cy)
                    if let v = quality?.verdict(near: CGPoint(x: fr.rect.midX, y: fr.rect.midY)) {
                        if v.isGood {
                            Circle().fill(Color.green).frame(width: 8, height: 8)
                                .position(x: cx, y: cy - r + 6)
                        } else {
                            Text(v.name)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(Color.red.opacity(0.85), in: Capsule())
                                .position(x: cx, y: cy + min(r * 0.62, r - 8))
                            Circle()
                                .stroke(Color.red, style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                                .frame(width: 2 * r + 8, height: 2 * r + 8)
                                .position(x: cx, y: cy)
                        }
                    }
                    if fr.dmm > 0 && r > 30 {
                        Text("\(Int(crop.grams(fr.dmm).rounded()))" + tr("جم", "g"))
                            .font(.system(size: max(9, min(12, r * 0.3)), weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 3)
                            .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 3))
                            .position(x: cx, y: cy + max(12, min(18, r * 0.42)))
                    }
                    if fr.dmm > 0 && r > 14 {
                        Text("\(Int(fr.dmm.rounded()))")
                            .font(.system(size: max(10, min(15, r * 0.45)), weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 4))
                            .position(x: cx, y: cy)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .environment(\.layoutDirection, .leftToRight)
    }
}

// MARK: - Live statistics panel

struct LiveStatsPanel: View {
    let fruits: [LiveFruit]
    let crop: Crop
    let frozen: Bool
    let fps: Double
    var quality: LiveQuality? = nil
    var sizeFactor: Double = 1.0
    var onCalibrate: (() -> Void)? = nil
    let onFreeze: () -> Void

    private var defectLine: String? {
        guard let q = quality, !q.verdicts.isEmpty else { return nil }
        let bad = q.verdicts.filter { !$0.isGood }
        var counts: [String: Int] = [:]
        for v in bad { counts[v.name, default: 0] += 1 }
        let top = counts.sorted { $0.value > $1.value }.prefix(2).map { "\($0.key) \($0.value)" }.joined(separator: " · ")
        let pct = 100.0 * Double(bad.count) / Double(q.verdicts.count)
        return tr("معيوبة \(String(format: "%.0f", pct))%", "Defective \(String(format: "%.0f", pct))%") + (top.isEmpty ? "" : " — " + top)
    }

    private var avgGrams: Double {
        let gs = fruits.filter { $0.dmm > 0 }.map { crop.grams($0.dmm) }
        return gs.isEmpty ? 0 : gs.reduce(0, +) / Double(gs.count)
    }

    private var stats: (labels: [String], counts: [Int], mean: Double) {
        let ds = fruits.map { $0.dmm }.filter { $0 > 0 }
        let mean = ds.isEmpty ? 0 : ds.reduce(0, +) / Double(ds.count)
        let labels = Crops.labels(crop.sizeBounds)
        var counts = Array(repeating: 0, count: labels.count)
        for d in ds { counts[min(Crops.classIndex(d, crop.sizeBounds), labels.count - 1)] += 1 }
        return (labels, counts, mean)
    }

    var body: some View {
        let st = stats
        let labels = st.labels
        let counts = st.counts
        let mean = st.mean
        let mx = max(1, counts.max() ?? 1)
        VStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(fruits.count)")
                        .font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText())
                    Text(tr("حبة", "fruits")).font(.caption).foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                VStack(alignment: .leading, spacing: 0) {
                    Text(String(format: "%.1f", mean))
                        .font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText())
                    Text(tr("متوسط القطر (مم)", "Mean diameter (mm)")).font(.caption).foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                VStack(alignment: .leading, spacing: 0) {
                    Text(avgGrams > 0 ? "\(Int(avgGrams.rounded()))" : "—")
                        .font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText())
                    Text(tr("متوسط الوزن (جم)", "Mean weight (g)")).font(.caption).foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                Button(action: onFreeze) {
                    Image(systemName: frozen ? "play.fill" : "pause.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.black)
                        .frame(width: 56, height: 56)
                        .background(Color.white, in: Circle())
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(PressableStyle(scale: 0.9))
                .accessibilityLabel(frozen ? tr("كمّل", "Resume") : tr("ثبّت", "Freeze"))
            }
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(Array(labels.enumerated()), id: \.offset) { pair in
                    let i = pair.offset
                    VStack(spacing: 3) {
                        Text("\(counts[i])").font(.caption2.weight(.semibold)).monospacedDigit()
                        RoundedRectangle(cornerRadius: 3)
                            .fill(classColors[i % classColors.count])
                            .frame(height: max(3, 34 * CGFloat(counts[i]) / CGFloat(mx)))
                        Text(pair.element).font(.system(size: 9)).foregroundStyle(.white.opacity(0.65)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 64)
            if let line = defectLine {
                Text(line)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(red: 1.0, green: 0.55, blue: 0.5))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Text(frozen ? tr("الصورة متثبّتة", "Frozen")
                     : (quality?.source == "pc" ? tr("العيوب من الكمبيوتر (أحدث موديل)", "Defects from the PC (newest model)")
                        : (quality?.source == "phone" ? tr("العيوب على الآيفون نفسه", "Defects on this iPhone") : tr("فحص على الآيفون نفسه", "Running on this iPhone"))))
                Spacer()
                if let onCalibrate {
                    Button(action: onCalibrate) {
                        Label(String(format: "× %.2f", sizeFactor), systemImage: "ruler")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Color.white.opacity(0.15), in: Capsule())
                    }
                    .accessibilityLabel(tr("معايرة الحجم", "Size calibration"))
                }
                Text(String(format: "%.0f fps", fps)).monospacedDigit()
            }
            .font(.caption2)
            .foregroundStyle(.white.opacity(0.5))
        }
        .foregroundStyle(.white)
        .motion(DS.quick, value: fruits.count)
        .task { await WeightModels.refresh() }
    }
}
