import SwiftUI
import CoreML
import Vision
import CoreImage
import UIKit

/// Verdict for one fruit in Live Check: sound, or which defect.
struct QualityVerdict {
    let center: CGPoint      // portrait-normalized
    let key: String          // good, creasing, cuts, decay, removed_stem, holes
    let name: String
    let conf: Double
    var isGood: Bool { key == "good" }
}

/// Judges the fruits in Live Check about once a second.
/// With the PC reachable it asks the PC, which always has the newest trained model;
/// without it, it uses the model built into the app.
final class LiveQuality: ObservableObject {
    @Published private(set) var verdicts: [QualityVerdict] = []
    @Published private(set) var source: String = ""     // "pc" or "phone"
    @Published private(set) var available = false

    private let queue = DispatchQueue(label: "gsort.quality", qos: .utility)
    private var busy = false
    private var lastRun = 0.0
    private var pcFailedAt = 0.0
    private let ctx = CIContext(options: [.useSoftwareRenderer: false])
    private var request: VNCoreMLRequest?

    init() {
        // The model built into the app was trained on sizer pictures only and misjudges iPhone pictures,
        // so for now Live Check asks the PC (newest model, trained on iPhone reviews) and nothing else.
        if UserDefaults.standard.bool(forKey: "useBuiltInQualityModel"),
           let url = Bundle.main.url(forResource: "QualityModel", withExtension: "mlmodelc"),
           let ml = try? MLModel(contentsOf: url, configuration: MLModelConfiguration()),
           let vm = try? VNCoreMLModel(for: ml) {
            let r = VNCoreMLRequest(model: vm)
            r.imageCropAndScaleOption = .scaleFill
            request = r
        }
        available = request != nil || !(UserDefaults.standard.string(forKey: "host") ?? "").isEmpty
    }

    static func displayName(_ key: String) -> String {
        switch key {
        case "good": return tr("سليمة", "Sound")
        case "creasing": return tr("تشقق", "Creasing")
        case "cuts": return tr("جروح", "Cuts")
        case "decay": return tr("عفن", "Decay")
        case "removed_stem": return tr("عنق مشيل", "Removed stem")
        case "holes": return tr("خروم", "Holes")
        default: return key
        }
    }

    func verdict(near p: CGPoint) -> QualityVerdict? {
        var best: QualityVerdict? = nil
        var bd = 0.06
        for v in verdicts {
            let d = hypot(v.center.x - p.x, v.center.y - p.y)
            if d < bd { bd = d; best = v }
        }
        return best
    }

    func clear() { verdicts = [] }

    /// Called with every analysed camera frame; runs at most about once a second.
    func tick(pixel: CVPixelBuffer, fruits: [LiveFruit]) {
        let now = CACurrentMediaTime()
        guard !busy, now - lastRun > 1.0, !fruits.isEmpty else { return }
        busy = true
        lastRun = now
        let chosen = Array(fruits.sorted { $0.rect.width * $0.rect.height > $1.rect.width * $1.rect.height }.prefix(24))
        let host = UserDefaults.standard.string(forKey: "host") ?? ""
        let tryPC = !host.isEmpty && now - pcFailedAt > 30
        queue.async { [weak self] in
            guard let self else { return }
            let crops = self.crops(pixel: pixel, fruits: chosen)
            guard !crops.isEmpty else { self.finish([], nil); return }
            if tryPC, let res = self.askPC(host: host, images: crops.map { $0.1 }) {
                let v = zip(crops, res).map { QualityVerdict(center: $0.0.0, key: $0.1.0, name: LiveQuality.displayName($0.1.0), conf: $0.1.1) }
                self.finish(v, "pc")
                return
            }
            if tryPC {
                let t = CACurrentMediaTime()
                DispatchQueue.main.async { self.pcFailedAt = t }   // only the main thread touches the timing state
            }
            self.finish(self.askPhone(crops), self.request == nil ? nil : "phone")
        }
    }

    private func finish(_ v: [QualityVerdict], _ src: String?) {
        DispatchQueue.main.async {
            if !v.isEmpty { self.verdicts = v }
            if let src { self.source = src }
            self.busy = false
        }
    }

    /// Square pictures of each fruit, the way the model was trained.
    private func crops(pixel: CVPixelBuffer, fruits: [LiveFruit]) -> [(CGPoint, CGImage)] {
        let img = CIImage(cvPixelBuffer: pixel).oriented(.right)   // portrait
        let W = img.extent.width, H = img.extent.height
        var out: [(CGPoint, CGImage)] = []
        for f in fruits {
            let cx = f.rect.midX * W
            let cy = (1 - f.rect.midY) * H                            // CoreImage counts from the bottom
            let side = max(f.rect.width * W, f.rect.height * H) * 1.08
            guard side > 20 else { continue }
            let r = CGRect(x: cx - side / 2, y: cy - side / 2, width: side, height: side)
            let k = 224.0 / side
            let piece = img.cropped(to: r)
                .transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY))
                .transformed(by: CGAffineTransform(scaleX: k, y: k))
            if let cg = ctx.createCGImage(piece, from: CGRect(x: 0, y: 0, width: 224, height: 224)) {
                out.append((CGPoint(x: f.rect.midX, y: f.rect.midY), cg))
            }
        }
        return out
    }

    private func askPC(host: String, images: [CGImage]) -> [(String, Double)]? {
        let crop = (UserDefaults.standard.string(forKey: "crop") ?? "برتقال")
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        guard let u = API.url(host, "/api/classify?crop=" + crop + "&lang=" + AppPrefs.lang) else { return nil }   // each crop has its own model
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.timeoutInterval = 3
        let boundary = "GSortQ-" + UUID().uuidString
        req.setValue("multipart/form-data; boundary=" + boundary, forHTTPHeaderField: "Content-Type")
        var body = Data()
        for (i, cg) in images.enumerated() {
            guard let jpg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.85) else { continue }
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"f\(i)\"; filename=\"f\(i).jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
            body.append(jpg)
            body.append("\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        req.httpBody = body
        let sem = DispatchSemaphore(value: 0)
        var result: [(String, Double)]? = nil
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            defer { sem.signal() }
            guard (resp as? HTTPURLResponse)?.statusCode == 200, let data,
                  let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (j["ok"] as? Bool) == true,
                  let arr = j["results"] as? [[String: Any]], arr.count == images.count else { return }
            result = arr.map { (($0["key"] as? String) ?? "good", ($0["conf"] as? Double) ?? 0) }
        }.resume()
        _ = sem.wait(timeout: .now() + 3.5)
        return result
    }

    private func askPhone(_ crops: [(CGPoint, CGImage)]) -> [QualityVerdict] {
        guard let req = request else { return [] }
        var out: [QualityVerdict] = []
        for (c, cg) in crops {
            let h = VNImageRequestHandler(cgImage: cg, options: [:])
            try? h.perform([req])
            if let top = (req.results as? [VNClassificationObservation])?.first {
                out.append(QualityVerdict(center: c, key: top.identifier, name: LiveQuality.displayName(top.identifier), conf: Double(top.confidence)))
            }
        }
        return out
    }
}

// MARK: - Size correction for Live Check

struct SizeCalibrationView: View {
    let reading: Double          // what Live Check shows now for the fruit in the middle (mm)
    @Binding var factor: Double
    @Environment(\.dismiss) private var dismiss
    @State private var real = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text(tr("Live Check بيقول", "Live Check shows"))
                        Spacer()
                        Text(reading > 0 ? String(format: "%.1f %@", reading, tr("مم", "mm")) : tr("مفيش حباية في النص", "No fruit in the middle"))
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    TextField(tr("القطر الحقيقي بالقدمة (مم)", "Real diameter with a caliper (mm)"), text: $real)
                        .keyboardType(.decimalPad)
                } footer: {
                    Text(tr("ثبّت الصورة على حباية في نص الشاشة، قيس نفس الحباية بالقدمة، واكتب الرقم. التصحيح بيتطبّق على Live Check بس.",
                            "Freeze on a fruit in the middle of the screen, measure the same fruit with a caliper and type it. The correction applies to Live Check only."))
                }
                Section {
                    HStack {
                        Text(tr("معامل التصحيح الحالي", "Current correction factor"))
                        Spacer()
                        Text(String(format: "× %.3f", factor)).monospacedDigit()
                    }
                    Button(tr("رجّعه 1.000", "Reset to 1.000"), role: .destructive) { factor = 1.0; dismiss() }
                }
            }
            .navigationTitle(tr("معايرة الحجم", "Size calibration"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("إلغاء", "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("حفظ", "Save")) {
                        var t = real.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "٫", with: ".")
                        for (i, ch) in "٠١٢٣٤٥٦٧٨٩".enumerated() { t = t.replacingOccurrences(of: String(ch), with: String(i)) }
                        let r = Double(t) ?? 0
                        if r > 10, reading > 0 {
                            let raw = reading / max(factor, 0.01)
                            factor = min(1.5, max(0.6, r / raw))
                        }
                        dismiss()
                    }
                    .disabled(reading <= 0)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
