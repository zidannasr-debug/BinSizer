import ARKit
import CoreImage
import ImageIO
import UIKit
import SwiftUI

struct CapturePacket {
    let jpeg: Data
    let depth: Data?
    let confidence: Data?
    let meta: [String: Any]
    /// extra LiDAR frames taken around the photo (one after the other), for a steadier size
    var depths: Data? = nil
    var confs: Data? = nil
}

/// One LiDAR frame copied out of ARKit right away (so the camera never runs out of buffers).
struct DepthShot {
    let depth: Data
    let conf: Data?
    let meta: [String: Any]
}

/// Runs the camera + LiDAR session and grabs a frame when you press the button.
final class ARManager: NSObject, ObservableObject {
    let session = ARSession()
    @Published var distanceText: String = "—"
    @Published var distanceCM: Double = 0
    @Published var dark = false
    @Published var moving = false
    @Published var tilted = false
    private var lastPos: simd_float3? = nil
    private var lastFwd: simd_float3? = nil
    @Published var supported: Bool = ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)

    private let ciContext = CIContext()
    private var timer: Timer?
    /// called for every camera frame (used by Live Check)
    var onFrame: ((ARFrame) -> Void)?

    func start() {
        guard supported else { return }
        session.delegate = self
        let config = ARWorldTrackingConfiguration()
        config.frameSemantics = [.sceneDepth]
        // the camera mode that can also take a full-resolution still while measuring
        if #available(iOS 16.0, *), let hi = ARWorldTrackingConfiguration.recommendedVideoFormatForHighResolutionFrameCapturing {
            config.videoFormat = hi
        }
        session.run(config)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            self?.updateDistance()
        }
    }

    func pause() {
        timer?.invalidate()
        timer = nil
        session.pause()
    }

    private func updateDistance() {
        guard let frame = session.currentFrame else { return }
        // light, steadiness and angle, for the capture hints
        if let li = frame.lightEstimate { dark = li.ambientIntensity < 300 }
        let t = frame.camera.transform
        let pos = simd_float3(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        let fwd = -simd_float3(t.columns.2.x, t.columns.2.y, t.columns.2.z)
        if let lp = lastPos, let lf = lastFwd {
            let move = simd_length(pos - lp)
            let turn = acos(max(-1, min(1, simd_dot(simd_normalize(fwd), simd_normalize(lf)))))
            var tracking = false
            if case .normal = frame.camera.trackingState { tracking = true }
            moving = move > 0.012 || turn > 0.03 || !tracking
        }
        lastPos = pos
        lastFwd = fwd
        // looking straight down at the bin: forward points along -y (gravity)
        let down = acos(max(-1, min(1, -simd_normalize(fwd).y)))
        tilted = down > 0.40   // about 23 degrees
        guard let depthMap = frame.sceneDepth?.depthMap else { return }
        let z = ARManager.centerDepth(depthMap)
        distanceCM = z > 0 ? Double(z) * 100.0 : 0
        distanceText = z > 0 ? String(format: tr("%.0f سم", "%.0f cm"), distanceCM) : "—"
    }

    static func centerDepth(_ buf: CVPixelBuffer) -> Float {
        CVPixelBufferLockBaseAddress(buf, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buf, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buf) else { return 0 }
        let w = CVPixelBufferGetWidth(buf)
        let h = CVPixelBufferGetHeight(buf)
        let bpr = CVPixelBufferGetBytesPerRow(buf)
        var sum: Float = 0
        var n: Float = 0
        for y in (h / 2 - 3)...(h / 2 + 3) {
            let row = base.advanced(by: y * bpr).assumingMemoryBound(to: Float32.self)
            for x in (w / 2 - 3)...(w / 2 + 3) {
                let v = row[x]
                if v.isFinite && v > 0.05 {
                    sum += v
                    n += 1
                }
            }
        }
        return n > 0 ? sum / n : 0
    }

    static func copyBuffer(_ buf: CVPixelBuffer, bytesPerPixel: Int) -> (Data, Int, Int) {
        CVPixelBufferLockBaseAddress(buf, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buf, .readOnly) }
        let w = CVPixelBufferGetWidth(buf)
        let h = CVPixelBufferGetHeight(buf)
        let bpr = CVPixelBufferGetBytesPerRow(buf)
        var data = Data(capacity: w * h * bytesPerPixel)
        if let base = CVPixelBufferGetBaseAddress(buf) {
            for y in 0..<h {
                let row = base.advanced(by: y * bpr).assumingMemoryBound(to: UInt8.self)
                data.append(row, count: w * bytesPerPixel)
            }
        }
        return (data, w, h)
    }

    /// Camera pose + lens data of a frame, sent with every picture and LiDAR frame.
    static func camMeta(_ cam: ARCamera) -> [String: Any] {
        let k = cam.intrinsics
        let r = cam.imageResolution
        let t = cam.transform
        let cols = [t.columns.0, t.columns.1, t.columns.2, t.columns.3]
        let T: [Double] = cols.flatMap { [Double($0.x), Double($0.y), Double($0.z), Double($0.w)] }
        return ["fx": Double(k.columns.0.x), "fy": Double(k.columns.1.y), "cx": Double(k.columns.2.x), "cy": Double(k.columns.2.y),
                "iw": Int(r.width), "ih": Int(r.height), "T": T]
    }

    static func depthShot(_ f: ARFrame) -> DepthShot? {
        guard let sd = f.sceneDepth else { return nil }
        let d = copyBuffer(sd.depthMap, bytesPerPixel: 4)
        let c = sd.confidenceMap.map { copyBuffer($0, bytesPerPixel: 1).0 }
        var m = camMeta(f.camera)
        m["dw"] = d.1
        m["dh"] = d.2
        return DepthShot(depth: d.0, conf: c, meta: m)
    }

    /// How sharp a picture is (bigger = sharper): edge strength in the middle of the picture.
    func sharpness(_ f: ARFrame) -> Double {
        let ci = CIImage(cvPixelBuffer: f.capturedImage)
        let e = ci.extent
        let side = min(e.width, e.height) * 0.6
        let n = 400
        let k = CGFloat(n) / side
        let small = ci.cropped(to: CGRect(x: e.midX - side / 2, y: e.midY - side / 2, width: side, height: side))
            .transformed(by: CGAffineTransform(scaleX: k, y: k))
        var px = [UInt8](repeating: 0, count: n * n)
        ciContext.render(small, toBitmap: &px, rowBytes: n,
                         bounds: CGRect(x: small.extent.minX, y: small.extent.minY, width: CGFloat(n), height: CGFloat(n)),
                         format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
        var sum = 0.0, sq = 0.0
        for y in 1..<(n - 1) {
            for x in 1..<(n - 1) {
                let i = y * n + x
                let l = 4.0 * Double(px[i]) - Double(px[i - 1]) - Double(px[i + 1]) - Double(px[i - n]) - Double(px[i + n])
                sum += l
                sq += l * l
            }
        }
        let c = Double((n - 2) * (n - 2))
        return sq / c - (sum / c) * (sum / c)
    }

    /// Take the photo: two full-resolution stills (the sharper one is kept, for quality and defects)
    /// and up to 8 LiDAR frames during the same second (all used for the size).
    func captureHighRes(bin: String, crop: String, extra: [String: Any] = [:], done: @escaping (CapturePacket?) -> Void) {
        guard let live = session.currentFrame else { done(nil); return }
        var shots: [DepthShot] = []
        var seen = Set<TimeInterval>()
        let start = Date()
        let grab: () -> Void = { [weak self] in
            guard let self = self, shots.count < 8, let f = self.session.currentFrame, !seen.contains(f.timestamp),
                  let s = ARManager.depthShot(f) else { return }
            seen.insert(f.timestamp)
            shots.append(s)
        }
        grab()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.07, repeats: true) { _ in grab() }
        var finished = false
        let finish: ([ARFrame]) -> Void = { [weak self] his in
            guard !finished else { return }
            finished = true
            // at least ~0.6 s of LiDAR frames
            let wait = max(0, 0.6 - Date().timeIntervalSince(start))
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                timer.invalidate()
                grab()
                let all = shots
                DispatchQueue.global(qos: .userInitiated).async {
                    var best: ARFrame? = his.first
                    if his.count > 1, let me = self {
                        let scores = his.map { me.sharpness($0) }
                        if let i = scores.indices.max(by: { scores[$0] < scores[$1] }) { best = his[i] }
                    }
                    let p = self?.capture(bin: bin, crop: crop, extra: extra, frame: live, picture: best, shots: all)
                    DispatchQueue.main.async { done(p) }
                }
            }
        }
        if #available(iOS 16.0, *) {
            session.captureHighResolutionFrame { [weak self] hi1, _ in
                DispatchQueue.main.async {
                    guard let self = self else { finish([hi1].compactMap { $0 }); return }
                    self.session.captureHighResolutionFrame { hi2, _ in
                        DispatchQueue.main.async { finish([hi1, hi2].compactMap { $0 }) }
                    }
                }
            }
            // never wait forever for the camera
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { finish([]) }
        } else {
            finish([])
        }
    }

    /// Build the packet: picture (from `picture` if given, else `frame`) + LiDAR depth + lens data.
    func capture(bin: String, crop: String, extra: [String: Any] = [:], frame given: ARFrame? = nil, picture: ARFrame? = nil,
                 shots: [DepthShot] = []) -> CapturePacket? {
        guard let frame = given ?? session.currentFrame else { return nil }
        let pic = picture ?? frame
        let ci = CIImage(cvPixelBuffer: pic.capturedImage)
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let jpeg = ciContext.jpegRepresentation(of: ci, colorSpace: cs, options: [quality: 0.92]) else {
            return nil
        }
        var depthData: Data? = nil
        var confData: Data? = nil
        var dw = 0
        var dh = 0
        let depthFrom = pic.sceneDepth != nil ? pic : frame
        if let sd = pic.sceneDepth ?? frame.sceneDepth {
            let d = ARManager.copyBuffer(sd.depthMap, bytesPerPixel: 4)
            depthData = d.0
            dw = d.1
            dh = d.2
            if let cm = sd.confidenceMap {
                confData = ARManager.copyBuffer(cm, bytesPerPixel: 1).0
            }
        }
        let k = pic.camera.intrinsics          // lens data that matches the picture's size
        let res = pic.camera.imageResolution
        var meta: [String: Any] = [
            "fx": Double(k.columns.0.x),
            "fy": Double(k.columns.1.y),
            "cx": Double(k.columns.2.x),
            "cy": Double(k.columns.2.y),
            "iw": Int(res.width),
            "ih": Int(res.height),
            "dw": dw,
            "dh": dh,
            "landscape": true,
            "bin": bin,
            "crop": crop,
            "hires": picture != nil
        ]
        meta["T"] = ARManager.camMeta(pic.camera)["T"]                 // where the phone was for the picture
        meta["depth_T"] = ARManager.camMeta(depthFrom.camera)["T"]     // ... and for its LiDAR frame
        for (k, v) in extra { meta[k] = v }
        var packet = CapturePacket(jpeg: jpeg, depth: depthData, confidence: confData, meta: meta)
        if !shots.isEmpty {
            packet.depths = shots.reduce(into: Data()) { $0.append($1.depth) }
            if shots.allSatisfy({ $0.conf != nil }) {
                packet.confs = shots.reduce(into: Data()) { $0.append($1.conf!) }
            }
            var m = packet.meta
            m["frames"] = shots.map { $0.meta }
            packet = CapturePacket(jpeg: jpeg, depth: depthData, confidence: confData, meta: m, depths: packet.depths, confs: packet.confs)
        }
        return packet
    }
}

struct ARViewContainer: UIViewRepresentable {
    let session: ARSession

    func makeUIView(context: Context) -> ARSCNView {
        let v = ARSCNView(frame: .zero)
        v.session = session
        v.automaticallyUpdatesLighting = false
        return v
    }

    func updateUIView(_ uiView: ARSCNView, context: Context) {}
}

extension ARManager: ARSessionDelegate {
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        onFrame?(frame)
    }
}
