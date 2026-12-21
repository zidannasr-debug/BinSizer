import SwiftUI
import UIKit
import CoreML
import Vision
import ImageIO

// MARK: - Full bin analysis on the iPhone (no PC needed)
//
// The small (s) copies of the PC models run on the phone's Neural Engine:
//   FruitSegmenter  - outline of every fruit (YOLO segmentation, like FastSAM on the PC)
//   DefectSegmenter - the defect model trained from your marked photos (optional)
//   QualityModel    - sound / defect type per fruit (optional)
// Sizes use the same geometry as the PC: LiDAR distance to the top of the fruit, the fruit's outline seen
// head-on (fruits near the corners look stretched), and the ball formula. It is a first reading in the field;
// the PC still analyses the same photo with its big models and that stays the final result.

struct DeviceFruit: Identifiable, Codable {
    let id: Int
    let x: Double, y: Double          // centre, portrait-normalized 0..1
    let a: Double, b: Double          // ellipse semi-axes, portrait-normalized by width
    let angle: Double                 // radians, portrait
    let full: Bool
    let dmm: Double                   // 0 when not measured
    var defects: [String] = []
    var quality: String? = nil        // key from the quality model
}

struct DeviceResult: Identifiable, Codable {
    var id = UUID()
    let time: Date
    let bin: String
    let lot: String
    let crop: String
    let fruits: [DeviceFruit]
    let distanceCM: Double
    let ms: Int
    let hasDefectModel: Bool
    let hasQualityModel: Bool

    var count: Int { fruits.count }
    var measuredFruits: [DeviceFruit] { fruits.filter { $0.full && $0.dmm > 0 } }
    var measured: Int { measuredFruits.count }
    var mean: Double { let d = measuredFruits.map(\.dmm); return d.isEmpty ? 0 : d.reduce(0, +) / Double(d.count) }
    var std: Double {
        let d = measuredFruits.map(\.dmm); guard d.count > 1 else { return 0 }
        let m = mean; return sqrt(d.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(d.count))
    }
    var minD: Double { measuredFruits.map(\.dmm).min() ?? 0 }
    var maxD: Double { measuredFruits.map(\.dmm).max() ?? 0 }
    var defectivePct: Double {
        let m = fruits.filter(\.full); guard !m.isEmpty else { return 0 }
        let bad = m.filter { !$0.defects.isEmpty || ($0.quality.map { $0 != "good" } ?? false) }.count
        return 100.0 * Double(bad) / Double(m.count)
    }
    var sizeClasses: [NamedCount] {
        let c = Crops.named(crop)
        let labels = Crops.labels(c.sizeBounds)
        var n = [Int](repeating: 0, count: labels.count)
        for f in measuredFruits { n[min(labels.count - 1, Crops.classIndex(f.dmm, c.sizeBounds))] += 1 }
        return zip(labels, n).map { NamedCount(name: $0.0, n: $0.1) }
    }
    var defectCounts: [NamedCount] {
        var d: [String: Int] = [:]
        for f in fruits where f.full {
            for k in f.defects { d[k, default: 0] += 1 }
            if let q = f.quality, q != "good", f.defects.isEmpty { d[LiveQuality.displayName(q), default: 0] += 1 }
        }
        return d.sorted { $0.value > $1.value }.map { NamedCount(name: $0.key, n: $0.value) }
    }
}

// MARK: models

/// Reads a classification model's answer. YOLO classifiers exported to CoreML give a plain list of scores
/// (not Apple's classifier type), with the class names kept in the model's metadata.
enum Classifier {
    static func names(_ ml: MLModel) -> [String] {
        let meta = ml.modelDescription.metadata[.creatorDefinedKey] as? [String: String] ?? [:]
        guard let s = meta["names"] else { return [] }
        // "{0: 'creasing', 1: 'cuts', ...}"
        var out: [Int: String] = [:]
        let rx = try? NSRegularExpression(pattern: #"(\d+)\s*:\s*'([^']*)'"#)
        for m in rx?.matches(in: s, range: NSRange(s.startIndex..., in: s)) ?? [] {
            if let a = Range(m.range(at: 1), in: s), let b = Range(m.range(at: 2), in: s), let i = Int(s[a]) { out[i] = String(s[b]) }
        }
        return (0..<(out.keys.max().map { $0 + 1 } ?? 0)).map { out[$0] ?? "\($0)" }
    }

    /// (class name, confidence) of the best class, or nil.
    static func top(_ req: VNCoreMLRequest, names: [String]) -> (String, Float)? {
        if let c = (req.results as? [VNClassificationObservation])?.first { return (c.identifier, c.confidence) }
        guard let arr = (req.results as? [VNCoreMLFeatureValueObservation])?.first?.featureValue.multiArrayValue else { return nil }
        let v = MLShapedArray<Float>(converting: arr).scalars
        guard !v.isEmpty else { return nil }
        return best(v, names: names)
    }

    static func best(_ scores: [Float], names: [String]) -> (String, Float)? {
        guard !scores.isEmpty else { return nil }
        var p = scores
        let sum = p.reduce(0, +)
        // already probabilities when they lie in 0...1 and add up to 1; otherwise turn them into some
        if !(p.allSatisfy { $0 >= 0 && $0 <= 1 } && abs(sum - 1) < 0.02) {
            let mx = p.max() ?? 0
            p = p.map { exp($0 - mx) }
            let t = p.reduce(0, +)
            p = p.map { $0 / t }
        }
        guard let i = p.indices.max(by: { p[$0] < p[$1] }) else { return nil }
        return (i < names.count ? names[i] : "\(i)", p[i])
    }
}

/// A YOLO segmentation model exported to CoreML (no NMS inside): outputs [1, 4+classes+32, N] and [1, 32, H/4, W/4].
final class SegModel {
    let model: MLModel
    let size: Int
    private let request: VNCoreMLRequest

    init?(_ name: String) {
        guard let url = Bundle.main.url(forResource: name, withExtension: "mlmodelc") else { return nil }
        let cfg = MLModelConfiguration()
        cfg.computeUnits = .all
        guard let ml = try? MLModel(contentsOf: url, configuration: cfg), let vm = try? VNCoreMLModel(for: ml) else { return nil }
        model = ml
        let input = ml.modelDescription.inputDescriptionsByName.values.first
        size = Int(input?.imageConstraint?.pixelsWide ?? 640)
        request = VNCoreMLRequest(model: vm)
        request.imageCropAndScaleOption = .scaleFill       // the picture is letterboxed to the exact size first
    }

    struct Det {
        var box: CGRect        // model input pixels
        var score: Float
        var cls: Int
        var coeff: [Float]
    }

    struct Output {
        var dets: [Det]
        var protos: [Float]    // 32 x ph x pw
        var ph: Int
        var pw: Int
    }

    /// Runs on a square letterboxed picture of `size` x `size`.
    func run(_ square: CGImage, conf: Float, iou: Float = 0.6, maxDet: Int = 300) -> Output? {
        let handler = VNImageRequestHandler(cgImage: square, options: [:])
        guard (try? handler.perform([request])) != nil,
              let obs = request.results as? [VNCoreMLFeatureValueObservation] else { return nil }
        var detArr: MLMultiArray? = nil, protoArr: MLMultiArray? = nil
        for o in obs {
            guard let a = o.featureValue.multiArrayValue else { continue }
            if a.shape.count == 4 { protoArr = a } else if a.shape.count == 3 { detArr = a }
        }
        guard let da = detArr, let pa = protoArr else { return nil }
        let C = da.shape[1].intValue, N = da.shape[2].intValue
        let nc = C - 4 - 32
        guard nc >= 1 else { return nil }
        let d = MLShapedArray<Float>(converting: da).scalars
        let p = MLShapedArray<Float>(converting: pa).scalars
        var dets: [Det] = []
        for i in 0..<N {
            var best: Float = 0, bc = 0
            for c in 0..<nc {
                let s = d[(4 + c) * N + i]
                if s > best { best = s; bc = c }
            }
            guard best >= conf else { continue }
            let cx = d[i], cy = d[N + i], w = d[2 * N + i], h = d[3 * N + i]
            var co = [Float](repeating: 0, count: 32)
            for k in 0..<32 { co[k] = d[(4 + nc + k) * N + i] }
            dets.append(Det(box: CGRect(x: CGFloat(cx - w / 2), y: CGFloat(cy - h / 2), width: CGFloat(w), height: CGFloat(h)),
                            score: best, cls: bc, coeff: co))
        }
        dets.sort { $0.score > $1.score }
        var keep: [Det] = []
        for det in dets {
            if keep.count >= maxDet { break }
            if keep.contains(where: { $0.cls == det.cls && SegModel.iou($0.box, det.box) > iou }) { continue }
            keep.append(det)
        }
        return Output(dets: keep, protos: p, ph: pa.shape[2].intValue, pw: pa.shape[3].intValue)
    }

    static func iou(_ a: CGRect, _ b: CGRect) -> Float {
        let i = a.intersection(b)
        guard !i.isNull, i.width > 0, i.height > 0 else { return 0 }
        let ia = i.width * i.height
        return Float(ia / (a.width * a.height + b.width * b.height - ia))
    }

    /// The mask of one detection, worked out at model-input resolution inside its box:
    /// area, centre and ellipse (from the spread of the mask's pixels), all in input pixels.
    struct Shape { var area: Double; var cx: Double; var cy: Double; var a: Double; var b: Double; var angle: Double }

    static func shape(_ det: Det, _ out: Output, inputSize: Int) -> Shape? {
        let sx = Double(out.pw) / Double(inputSize), sy = Double(out.ph) / Double(inputSize)
        let x0 = max(0, Int(det.box.minX.rounded(.down))), y0 = max(0, Int(det.box.minY.rounded(.down)))
        let x1 = min(inputSize - 1, Int(det.box.maxX.rounded(.up))), y1 = min(inputSize - 1, Int(det.box.maxY.rounded(.up)))
        guard x1 > x0 + 2, y1 > y0 + 2 else { return nil }
        // logits on the proto grid covering the box (+1 cell margin), then sampled per input pixel
        let gx0 = max(0, Int(Double(x0) * sx) - 1), gy0 = max(0, Int(Double(y0) * sy) - 1)
        let gx1 = min(out.pw - 1, Int(Double(x1) * sx) + 1), gy1 = min(out.ph - 1, Int(Double(y1) * sy) + 1)
        let gw = gx1 - gx0 + 1, gh = gy1 - gy0 + 1
        var grid = [Float](repeating: 0, count: gw * gh)
        let plane = out.ph * out.pw
        for k in 0..<32 {
            let c = det.coeff[k]
            if c == 0 { continue }
            let base = k * plane
            for gy in 0..<gh {
                let row = base + (gy0 + gy) * out.pw + gx0
                let g = gy * gw
                for gx in 0..<gw { grid[g + gx] += c * out.protos[row + gx] }
            }
        }
        var n = 0.0, mx = 0.0, my = 0.0, mxx = 0.0, myy = 0.0, mxy = 0.0
        for y in y0...y1 {
            let fy = (Double(y) + 0.5) * sy - 0.5 - Double(gy0)
            let iy = min(gh - 2, max(0, Int(fy))); let ty = Float(min(1, max(0, fy - Double(iy))))
            for x in x0...x1 {
                let fx = (Double(x) + 0.5) * sx - 0.5 - Double(gx0)
                let ix = min(gw - 2, max(0, Int(fx))); let tx = Float(min(1, max(0, fx - Double(ix))))
                let v00 = grid[iy * gw + ix], v01 = grid[iy * gw + ix + 1]
                let v10 = grid[(iy + 1) * gw + ix], v11 = grid[(iy + 1) * gw + ix + 1]
                let v = (v00 * (1 - tx) + v01 * tx) * (1 - ty) + (v10 * (1 - tx) + v11 * tx) * ty
                if v > 0 {          // sigmoid(v) > 0.5
                    let X = Double(x), Y = Double(y)
                    n += 1; mx += X; my += Y; mxx += X * X; myy += Y * Y; mxy += X * Y
                }
            }
        }
        guard n > 12 else { return nil }
        let cx = mx / n, cy = my / n
        let vxx = mxx / n - cx * cx, vyy = myy / n - cy * cy, vxy = mxy / n - cx * cy
        let tr = vxx + vyy, det2 = vxx * vyy - vxy * vxy
        let disc = max(0, tr * tr / 4 - det2).squareRoot()
        let l1 = tr / 2 + disc, l2 = max(0, tr / 2 - disc)
        // a filled ellipse has variance (semi-axis / 2)^2 along each axis
        return Shape(area: n, cx: cx, cy: cy, a: 2 * l1.squareRoot(), b: 2 * l2.squareRoot(), angle: 0.5 * atan2(2 * vxy, vxx - vyy))
    }
}

/// Puts a picture into the top-left of a square of `size` (the rest black). Returns the square and the scale used.
func letterbox(_ img: CGImage, size: Int) -> (CGImage, Double)? {
    let w = Double(img.width), h = Double(img.height)
    let s = Double(size) / max(w, h)
    guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    ctx.setFillColor(CGColor(gray: 0, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
    ctx.interpolationQuality = .medium
    // CoreGraphics' origin is bottom-left: draw so the picture's top-left lands at the square's top-left
    ctx.draw(img, in: CGRect(x: 0, y: Double(size) - h * s, width: w * s, height: h * s))
    guard let out = ctx.makeImage() else { return nil }
    return (out, s)
}

// MARK: analyzer

final class DeviceAnalyzer {
    static let shared = DeviceAnalyzer()
    private let queue = DispatchQueue(label: "gsort.device-analysis", qos: .userInitiated)
    private lazy var fruitModel = SegModel("FruitSegmenter")
    private lazy var defectModel = SegModel("DefectSegmenter")
    private var qualityNames: [String] = []
    private lazy var qualityRequest: VNCoreMLRequest? = {
        guard let url = Bundle.main.url(forResource: "QualityModel", withExtension: "mlmodelc"),
              let ml = try? MLModel(contentsOf: url, configuration: MLModelConfiguration()),
              let vm = try? VNCoreMLModel(for: ml) else { return nil }
        let r = VNCoreMLRequest(model: vm)
        r.imageCropAndScaleOption = .centerCrop
        qualityNames = Classifier.names(ml)
        return r
    }()
    /// class number -> defect name, saved with the defect model
    private lazy var defectNames: [String] = {
        guard let u = Bundle.main.url(forResource: "DefectNames", withExtension: "json"),
              let d = try? Data(contentsOf: u),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [] }
        let keys = j["keys"] as? [String] ?? []
        let names = (j[AppPrefs.isArabic ? "ar" : "en"] as? [String: String]) ?? (j["ar"] as? [String: String]) ?? [:]
        return keys.map { names[$0] ?? $0 }
    }()

    static var available: Bool { Bundle.main.url(forResource: "FruitSegmenter", withExtension: "mlmodelc") != nil }

    /// Analyses in the background; `done` gets the result and a smaller copy of the photo, on the main thread.
    func analyze(_ p: CapturePacket, factor: Double, done: @escaping (DeviceResult?, Data?) -> Void) {
        queue.async { [weak self] in
            let r = self?.run(p, factor: factor)
            let small = r == nil ? nil : ImageStore.downsample(p.jpeg, maxPixel: 1600)?.jpegData(compressionQuality: 0.8)
            DispatchQueue.main.async { done(r, small) }
        }
    }

    private func run(_ p: CapturePacket, factor: Double) -> DeviceResult? {
        let t0 = CACurrentMediaTime()
        guard let fm = fruitModel,
              let src = CGImageSourceCreateWithData(p.jpeg as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let m = p.meta
        let W = Double(img.width), H = Double(img.height)                   // landscape, as the camera sees it
        let iw = (m["iw"] as? Double) ?? Double(m["iw"] as? Int ?? img.width)
        let k = W / max(1, iw)                                                // the picture may be smaller than the lens data
        let fx = ((m["fx"] as? Double) ?? 1500) * k, fy = ((m["fy"] as? Double) ?? 1500) * k
        let cx = ((m["cx"] as? Double) ?? W / 2) * k, cy = ((m["cy"] as? Double) ?? H / 2) * k
        let f = (fx + fy) / 2
        let crop = Crops.named((m["crop"] as? String) ?? "")
        let dw = (m["dw"] as? Int) ?? 0, dh = (m["dh"] as? Int) ?? 0
        let depth: [Float] = p.depth.map { d in d.withUnsafeBytes { Array($0.bindMemory(to: Float32.self)) } } ?? []

        guard let (sq, scale) = letterbox(img, size: fm.size), let out = fm.run(sq, conf: 0.35) else { return nil }
        // fruit-like shapes only (FastSAM outlines everything: also the bin, leaves, groups of fruit)
        struct Cand { var s: SegModel.Shape; var box: CGRect; var edge: Bool }
        var cands: [Cand] = []
        let content = CGRect(x: 0, y: 0, width: W * scale, height: H * scale)
        for det in out.dets {
            guard let s = SegModel.shape(det, out, inputSize: fm.size), s.b > 3 else { continue }
            let roundness = s.b / max(s.a, 1e-6)
            let fill = s.area / (Double.pi * s.a * s.b)
            guard roundness > 0.55, fill > 0.8, fill < 1.25 else { continue }
            let edge = det.box.minX < content.minX + 3 || det.box.minY < content.minY + 3 ||
                       det.box.maxX > content.maxX - 3 || det.box.maxY > content.maxY - 3
            cands.append(Cand(s: s, box: det.box, edge: edge))
        }
        // nested outlines: keep the bigger of two shapes whose centres sit inside each other
        cands.sort { $0.s.area > $1.s.area }
        var kept: [Cand] = []
        for c in cands where !kept.contains(where: { hypot($0.s.cx - c.s.cx, $0.s.cy - c.s.cy) < 0.6 * $0.s.b }) { kept.append(c) }

        var fruits: [DeviceFruit] = []
        var dists: [Double] = []
        for (i, c) in kept.enumerated() {
            // back to picture pixels
            let xl = c.s.cx / scale, yl = c.s.cy / scale
            let a = c.s.a / scale, b = c.s.b / scale
            // head-on view: a ball off the middle looks stretched outward by 1/cos(angle)
            let rx = (xl - cx) / fx, ry = (yl - cy) / fy
            let raylen = (1 + rx * rx + ry * ry).squareRoot()
            let cosT = 1 / raylen
            let rSize = crop.minorAxis ? b : max(b, a * cosT)
            let s = rSize * cosT / (f * f + rSize * rSize).squareRoot()
            var dmm = 0.0
            if !depth.isEmpty, dw > 0, dh > 0, let z = DeviceAnalyzer.topDepth(depth, dw, dh, u: xl / W, v: yl / H, r: 0.45 * b / W) {
                let rho = z * raylen
                dmm = 2 * rho * s / max(1 - s, 1e-6) * 1000 * factor
                dists.append(z)
            }
            let ok = dmm == 0 || (dmm > crop.dmin * 0.6 && dmm < crop.dmax * 1.4)
            guard ok else { continue }
            // landscape -> portrait (the phone is held upright): portrait x = 1 - y/H, portrait y = x/W
            fruits.append(DeviceFruit(id: i + 1, x: 1 - yl / H, y: xl / W, a: a / H, b: b / H, angle: c.s.angle + .pi / 2,
                                      full: !c.edge, dmm: c.edge ? 0 : dmm))
        }
        fruits = fruits.enumerated().map { j, fr in
            DeviceFruit(id: j + 1, x: fr.x, y: fr.y, a: fr.a, b: fr.b, angle: fr.angle, full: fr.full, dmm: fr.dmm)
        }

        // defects: each defect outline goes to the fruit it sits on
        var hasDefects = false
        if let dm = defectModel, let (dsq, ds) = letterbox(img, size: dm.size), let dout = dm.run(dsq, conf: 0.3) {
            hasDefects = true
            for det in dout.dets {
                let px = Double(det.box.midX) / ds, py = Double(det.box.midY) / ds
                let u = 1 - py / H, v = px / W
                if let j = fruits.firstIndex(where: { hypot(($0.x - u) * H, ($0.y - v) * W) < $0.a * H }) {
                    let name = det.cls < defectNames.count ? defectNames[det.cls] : "#\(det.cls)"
                    if !fruits[j].defects.contains(name) { fruits[j].defects.append(name) }
                }
            }
        }
        // quality: a square crop of every whole fruit
        let hasQuality = qualityRequest != nil
        if let qr = qualityRequest {
            for j in fruits.indices where fruits[j].full {
                let fr = fruits[j]
                let xl = fr.y * W, yl = (1 - fr.x) * H, r = fr.a * H * 1.1
                let rect = CGRect(x: xl - r, y: yl - r, width: 2 * r, height: 2 * r).integral
                    .intersection(CGRect(x: 0, y: 0, width: W, height: H))
                guard rect.width > 8, let cg = img.cropping(to: rect) else { continue }
                try? VNImageRequestHandler(cgImage: cg, orientation: .right, options: [:]).perform([qr])
                if let top = Classifier.top(qr, names: qualityNames), top.1 > 0.4 {
                    fruits[j].quality = top.0
                }
            }
        }
        let zs = dists.sorted()
        return DeviceResult(time: Date(), bin: (m["bin"] as? String) ?? "", lot: (m["lot"] as? String) ?? "",
                            crop: crop.name, fruits: fruits, distanceCM: zs.isEmpty ? 0 : zs[zs.count / 2] * 100,
                            ms: Int((CACurrentMediaTime() - t0) * 1000), hasDefectModel: hasDefects, hasQualityModel: hasQuality)
    }

    /// Depth to the top of the fruit: the nearer quarter of the LiDAR points in its middle (landscape-normalized u, v).
    static func topDepth(_ d: [Float], _ w: Int, _ h: Int, u: Double, v: Double, r: Double) -> Double? {
        let cx = u * Double(w), cy = v * Double(h), rr = max(1.0, r * Double(w))
        var vals: [Float] = []
        let x0 = max(0, Int(cx - rr)), x1 = min(w - 1, Int(cx + rr)), y0 = max(0, Int(cy - rr)), y1 = min(h - 1, Int(cy + rr))
        guard x0 <= x1, y0 <= y1 else { return nil }
        for y in y0...y1 {
            for x in x0...x1 {
                let z = d[y * w + x]
                if z > 0.1, z < 5, z.isFinite { vals.append(z) }
            }
        }
        guard !vals.isEmpty else { return nil }
        vals.sort()
        return Double(vals[vals.count / 4])
    }
}

// MARK: - Results kept on the phone

final class DeviceResults: ObservableObject {
    static let shared = DeviceResults()
    @Published private(set) var items: [DeviceResult] = []
    @Published var latest: DeviceResult? = nil
    private let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("device-results.json")

    init() {
        if let d = try? Data(contentsOf: url), let v = try? JSONDecoder().decode([DeviceResult].self, from: d) { items = v }
    }

    func add(_ r: DeviceResult, smallPhoto: Data?) {
        items.insert(r, at: 0)
        if items.count > 40 {
            for old in items.dropFirst(40) { try? FileManager.default.removeItem(at: photoURL(old.id)) }
            items = Array(items.prefix(40))
        }
        latest = r
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let jpg = smallPhoto { try? jpg.write(to: photoURL(r.id)) }      // a smaller copy for the result screen
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(items) { try? d.write(to: url, options: .atomic) }
    }

    func photoURL(_ id: UUID) -> URL {
        url.deletingLastPathComponent().appendingPathComponent("device-\(id.uuidString).jpg")
    }

    func photo(_ id: UUID) -> UIImage? {
        guard let d = try? Data(contentsOf: photoURL(id)) else { return nil }
        // stored landscape as the camera took it: show it upright
        guard let img = UIImage(data: d), let cg = img.cgImage else { return nil }
        return UIImage(cgImage: cg, scale: 1, orientation: .right)
    }
}

// MARK: - UI

/// Small card on the camera screen right after a photo is analysed on the phone.
struct DeviceResultCard: View {
    let r: DeviceResult
    var open: () -> Void
    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(DS.camGood)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("نتيجة الموبايل", "Phone result") + (r.bin.isEmpty ? "" : " · " + r.bin))
                        .font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                    Text(verbatim: "\(r.count) " + tr("حبة", "fruits") + " · " + String(format: "%.0f", r.mean) + " " + tr("مم", "mm") +
                         " · " + String(format: "%.0f%%", r.defectivePct) + " " + tr("عيوب", "defects"))
                        .font(.system(.subheadline, design: .rounded).weight(.semibold)).monospacedDigit().foregroundStyle(.white)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .glass(radius: 14)
        }
        .buttonStyle(PressableStyle())
        .accessibilityHint(tr("تفاصيل التحليل على الموبايل", "Details of the phone analysis"))
    }
}

/// The phone's analysis of one bin, and the earlier ones.
struct DeviceResultView: View {
    @ObservedObject var store = DeviceResults.shared
    @State var selected: DeviceResult
    @Environment(\.dismiss) private var dismiss
    @State private var hide = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: DS.gap) {
                    if let img = store.photo(selected.id) {
                        Image(uiImage: img).resizable().scaledToFit()
                            .overlay { if !hide { DeviceMarks(fruits: selected.fruits) } }
                            .clipShape(RoundedRectangle(cornerRadius: DS.radius, style: .continuous))
                            .onTapGesture { animate(DS.quick) { hide.toggle() } }
                    }
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            BigStat(value: "\(selected.count)", unit: tr("حبة", "fruits"), label: tr("العدد", "Count"))
                            Divider().frame(height: 44)
                            BigStat(value: String(format: "%.1f", selected.mean), unit: tr("مم", "mm"), label: tr("متوسط القطر", "Mean diameter"))
                        }
                        .padding(.vertical, 14)
                        Divider()
                        HStack(spacing: 0) {
                            SmallStat(label: tr("المدى", "Range"), value: String(format: "%.0f–%.0f", selected.minD, selected.maxD))
                            Divider().frame(height: 30)
                            SmallStat(label: tr("اتقاست", "Measured"), value: "\(selected.measured)")
                            Divider().frame(height: 30)
                            SmallStat(label: tr("بعيوب", "Defective"), value: String(format: "%.0f%%", selected.defectivePct),
                                      highlight: selected.defectivePct > 5)
                        }
                        .padding(.vertical, 12)
                    }
                    .cardStyle()
                    if !selected.sizeClasses.isEmpty {
                        Card(title: tr("توزيع المقاسات", "Size distribution"), trailing: tr("مم", "mm")) { SizeBars(items: selected.sizeClasses) }
                    }
                    if !selected.defectCounts.isEmpty {
                        Card(title: tr("العيوب", "Defects")) { DefectList(items: selected.defectCounts) }
                    }
                    Label(note, systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                    if store.items.count > 1 {
                        SectionTitle(title: tr("النتايج اللي قبلها", "Earlier results"))
                        ForEach(store.items.filter { $0.id != selected.id }.prefix(15)) { r in
                            Button { animate { selected = r } } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(r.bin.isEmpty ? tr("صندوق", "Bin") : r.bin).font(.subheadline.weight(.semibold))
                                        Text(r.time.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(verbatim: "\(r.count) · " + String(format: "%.0f", r.mean) + " " + tr("مم", "mm"))
                                        .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                                }
                                .padding(12).cardStyle()
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }
                }
                .padding(DS.pad)
            }
            .background(DS.canvas)
            .navigationTitle(selected.bin.isEmpty ? tr("نتيجة الموبايل", "Phone result") : selected.bin)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("تم", "Done")) { dismiss() } } }
        }
    }

    private var note: String {
        var s = tr("قراءة مبدئية من موديلات الموبايل في \(selected.ms) ms. الكمبيوتر بيحلّل نفس الصورة بالموديلات الكبيرة ونتيجته هي النهائية.",
                   "A first reading from the phone's models in \(selected.ms) ms. The PC analyses the same photo with its big models, and its result is the final one.")
        if !selected.hasDefectModel { s += " " + tr("(موديل العيوب لسه مش في التطبيق)", "(the defect model is not in the app yet)") }
        return s
    }
}

/// Ellipses with numbers over the phone's photo.
struct DeviceMarks: View {
    let fruits: [DeviceFruit]
    var body: some View {
        GeometryReader { g in
            ForEach(fruits) { f in
                let w = g.size.width, h = g.size.height
                let bad = !f.defects.isEmpty || (f.quality.map { $0 != "good" } ?? false)
                Ellipse()
                    .stroke(bad ? DS.danger : (f.full ? DS.camGood : Color.white.opacity(0.6)), lineWidth: 1.5)
                    .frame(width: 2 * f.a * w, height: 2 * f.b * w)
                    .rotationEffect(.radians(f.angle))
                    .position(x: f.x * w, y: f.y * h)
                if f.full, f.dmm > 0 {
                    Text(verbatim: String(format: "%.0f", f.dmm))
                        .font(.system(size: max(7, min(11, f.b * w * 0.45)), weight: .bold, design: .rounded))
                        .foregroundStyle(.white).shadow(color: .black.opacity(0.9), radius: 1.2)
                        .position(x: f.x * w, y: f.y * h)
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .allowsHitTesting(false)
    }
}
