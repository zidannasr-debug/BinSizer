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

    /// Take a photo at the camera's highest resolution, with the LiDAR depth of the same moment.
    /// Falls back to the normal camera frame if the high-resolution still can't be taken.
    func captureHighRes(bin: String, crop: String, extra: [String: Any] = [:], done: @escaping (CapturePacket?) -> Void) {
        guard let live = session.currentFrame else { done(nil); return }
        let finish: (ARFrame?) -> Void = { [weak self] hi in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = self?.capture(bin: bin, crop: crop, extra: extra, frame: live, picture: hi)
                DispatchQueue.main.async { done(p) }
            }
        }
        if #available(iOS 16.0, *) {
            session.captureHighResolutionFrame { hi, _ in finish(hi) }
        } else {
            finish(nil)
        }
    }

    /// Build the packet: picture (from `picture` if given, else `frame`) + LiDAR depth + lens data.
    func capture(bin: String, crop: String, extra: [String: Any] = [:], frame given: ARFrame? = nil, picture: ARFrame? = nil) -> CapturePacket? {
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
        for (k, v) in extra { meta[k] = v }
        return CapturePacket(jpeg: jpeg, depth: depthData, confidence: confData, meta: meta)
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
