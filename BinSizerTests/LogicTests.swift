import XCTest
import SwiftUI
import UIKit
@testable import BinSizer

/// Pure logic of the app: no camera, no network.
final class LogicTests: XCTestCase {

    // MARK: next bin name

    func testNextNameCountsUp() {
        XCTAssertEqual(ContentView.nextName("صندوق 12"), "صندوق 13")
        XCTAssertEqual(ContentView.nextName("Bin 9"), "Bin 10")
        XCTAssertEqual(ContentView.nextName("A-099"), "A-100")
    }

    func testNextNameReadsArabicDigits() {
        XCTAssertEqual(ContentView.nextName("صندوق ١٢"), "صندوق 13")
    }

    func testNextNameWithoutNumberIsUnchanged() {
        XCTAssertEqual(ContentView.nextName(""), "")
        XCTAssertEqual(ContentView.nextName("صندوق"), "صندوق")
    }

    // MARK: PC address

    func testURLAddsPortAndScheme() {
        XCTAssertEqual(API.url("192.168.1.5", "/ping")?.absoluteString, "http://192.168.1.5:8000/ping")
        XCTAssertEqual(API.url(" http://pc.local:9000/ ", "/ping")?.absoluteString, "http://pc.local:9000/ping")
        XCTAssertEqual(API.url("https://10.0.0.2:8000//", "/api/queue")?.absoluteString, "http://10.0.0.2:8000/api/queue")
    }

    func testURLEmptyHostIsNil() {
        XCTAssertNil(API.url("", "/ping"))
        XCTAssertNil(API.url("   ", "/ping"))
    }

    // MARK: distance hint

    func testRangeState() {
        XCTAssertEqual(RangeState(cm: 0), .unknown)
        XCTAssertEqual(RangeState(cm: 45), .tooClose)
        XCTAssertEqual(RangeState(cm: 75), .good)
        XCTAssertEqual(RangeState(cm: 60), .good)
        XCTAssertEqual(RangeState(cm: 100), .good)
        XCTAssertEqual(RangeState(cm: 130), .tooFar)
    }

    // MARK: size classes and weight

    func testSizeClasses() {
        let b: [Double] = [55, 65, 75, 85]
        XCTAssertEqual(Crops.labels(b).count, 5)
        XCTAssertEqual(Crops.classIndex(50, b), 0)
        XCTAssertEqual(Crops.classIndex(55, b), 1)
        XCTAssertEqual(Crops.classIndex(70, b), 2)
        XCTAssertEqual(Crops.classIndex(90, b), 4)
        XCTAssertEqual(Crops.named("غير موجود").name, Crops.all[0].name)
    }

    func testWeightGrowsWithDiameter() {
        XCTAssertEqual(WeightModels.grams(0, crop: "برتقال"), 0)
        let g60 = WeightModels.grams(60, crop: "برتقال")
        let g80 = WeightModels.grams(80, crop: "برتقال")
        XCTAssertGreaterThan(g60, 50)
        XCTAssertGreaterThan(g80, g60)
        XCTAssertLessThan(g80, 600)
    }

    func testLemonUsesShortAxis() {
        guard WeightModels.saved.isEmpty else { return }     // built-in values only (fresh install)
        XCTAssertTrue(Crops.named("ليمون").minorAxis)
        XCTAssertFalse(Crops.named("برتقال").minorAxis)
    }

    func testWeightModelsAreSafeAcrossThreads() {
        // read on many threads while the main thread writes (the Live Check thread does this for real)
        let done = expectation(description: "readers")
        done.expectedFulfillmentCount = 4
        for _ in 0..<4 {
            DispatchQueue.global().async {
                for _ in 0..<2000 { _ = WeightModels.grams(70, crop: "يوسفي") }
                done.fulfill()
            }
        }
        let keep = WeightModels.saved
        for _ in 0..<200 { WeightModels.saved = keep }
        wait(for: [done], timeout: 10)
    }

    // MARK: colours

    func testHexColour() {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(Color(hex: "#ff8000")).getRed(&r, green: &g, blue: &b, alpha: &a)
        XCTAssertEqual(r, 1, accuracy: 0.01)
        XCTAssertEqual(g, 128.0 / 255, accuracy: 0.01)
        XCTAssertEqual(b, 0, accuracy: 0.01)
        UIColor(Color(hex: "not a colour")).getRed(&r, green: &g, blue: &b, alpha: &a)
        XCTAssertEqual(r, 0x88 / 255.0, accuracy: 0.01)      // falls back to grey
    }

    // MARK: data from the PC

    func testLotStatsDecodes() throws {
        let json = """
        {"packout": null, "bins": 3, "count": 120, "measured": 100, "mean": 68.5, "std": 4.2, "min": 55, "max": 82,
         "sizes": [{"name": "60-65", "n": 40, "pct": 40}], "colors": [], "defects": [{"name": "Decay", "n": 2, "pct": 2}],
         "clean_pct": 98, "crop": "Orange", "first": "2026-12-01 10:00", "last": "2026-12-02 11:00", "lot": "L1", "farm": "F"}
        """
        let s = try JSONDecoder().decode(LotStats.self, from: Data(json.utf8))
        XCTAssertEqual(s.measured, 100)
        XCTAssertNil(s.grades)
        XCTAssertEqual(s.topDefect?.name, "Decay")
        XCTAssertEqual(s.reportKey, "lot:L1")
        XCTAssertTrue(s.shareText.contains("68.5"))
    }

    func testFruitRowWithoutOptionalFields() throws {
        let json = #"{"n": 3, "d": 71.2, "color": "Orange", "blemish": 0, "defects": []}"#
        let f = try JSONDecoder().decode(FruitRow.self, from: Data(json.utf8))
        XCTAssertEqual(f.id, 3)
        XCTAssertNil(f.poly)
        XCTAssertNil(f.shapes)
    }

    func testSizeRowIsSentWithoutLocalID() throws {
        let row = SizeRow(from: 60, to: 65, g: 120, count: 88)
        let obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(row)) as? [String: Any]
        XCTAssertEqual(Set(obj?.keys.map { $0 } ?? []), ["from", "to", "g", "count"])
    }

    // MARK: images

    func testDownsampleKeepsPhotoSmall() {
        let big = UIGraphicsImageRenderer(size: CGSize(width: 3000, height: 2000), format: {
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f
        }()).jpegData(withCompressionQuality: 0.8) { ctx in
            UIColor.orange.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 3000, height: 2000))
        }
        let small = ImageStore.downsample(big, maxPixel: 500)
        XCTAssertNotNil(small)
        XCTAssertLessThanOrEqual(max(small!.size.width, small!.size.height), 500)
        XCTAssertNil(ImageStore.downsample(Data("no picture".utf8), maxPixel: 500))
    }

    // MARK: bin frame guidance

    private func cluster(cx: Double, cy: Double, spread: Double, n: Int = 12) -> [LiveFruit] {
        (0..<n).map { i in
            let a = Double(i) / Double(n) * 2 * .pi
            let x = cx + cos(a) * spread, y = cy + sin(a) * spread
            return LiveFruit(rect: CGRect(x: x - 0.02, y: y - 0.02, width: 0.04, height: 0.04), dmm: 70)
        }
    }

    func testFrameHint() {
        XCTAssertEqual(FrameHint.from(cluster(cx: 0.5, cy: 0.5, spread: 0.35)), .ok)
        XCTAssertEqual(FrameHint.from(cluster(cx: 0.25, cy: 0.5, spread: 0.2)), .left)
        XCTAssertEqual(FrameHint.from(cluster(cx: 0.75, cy: 0.5, spread: 0.2)), .right)
        XCTAssertEqual(FrameHint.from(cluster(cx: 0.5, cy: 0.25, spread: 0.2)), .up)
        XCTAssertEqual(FrameHint.from(cluster(cx: 0.5, cy: 0.75, spread: 0.2)), .down)
        XCTAssertEqual(FrameHint.from(cluster(cx: 0.5, cy: 0.5, spread: 0.1)), .closer)
        XCTAssertEqual(FrameHint.from(cluster(cx: 0.1, cy: 0.1, spread: 0.05, n: 3)), .ok)   // too few to judge
    }

    func testLevelWithoutSensorDoesNotBlock() {
        XCTAssertTrue(LevelMeter().level)
    }

    // MARK: phone analysis maths

    func testLetterbox() throws {
        let img = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 300), format: {
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f
        }()).image { ctx in UIColor.white.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 300)) }
        let (sq, scale) = try XCTUnwrap(letterbox(try XCTUnwrap(img.cgImage), size: 128))
        XCTAssertEqual(sq.width, 128)
        XCTAssertEqual(sq.height, 128)
        XCTAssertEqual(scale, 0.32, accuracy: 1e-9)
    }

    func testIoU() {
        XCTAssertEqual(SegModel.iou(CGRect(x: 0, y: 0, width: 10, height: 10), CGRect(x: 0, y: 0, width: 10, height: 10)), 1, accuracy: 1e-6)
        XCTAssertEqual(SegModel.iou(CGRect(x: 0, y: 0, width: 10, height: 10), CGRect(x: 20, y: 20, width: 5, height: 5)), 0)
        XCTAssertEqual(SegModel.iou(CGRect(x: 0, y: 0, width: 10, height: 10), CGRect(x: 5, y: 0, width: 10, height: 10)), 50.0 / 150.0, accuracy: 1e-6)
    }

    /// A round mask made from the prototype maps gives back its size and a round ellipse.
    func testMaskShapeOfACircle() throws {
        let ph = 32, pw = 32, input = 128           // protos at 1/4 of the input, like YOLO
        var protos = [Float](repeating: 0, count: 32 * ph * pw)
        let c = 16.0, r = 6.0                       // proto pixels -> radius 24 input pixels
        for y in 0..<ph {
            for x in 0..<pw {
                protos[y * pw + x] = Float(r - hypot(Double(x) + 0.5 - c, Double(y) + 0.5 - c))   // > 0 inside
            }
        }
        var coeff = [Float](repeating: 0, count: 32); coeff[0] = 1
        let det = SegModel.Det(box: CGRect(x: 30, y: 30, width: 68, height: 68), score: 0.9, cls: 0, coeff: coeff)
        let out = SegModel.Output(dets: [det], protos: protos, ph: ph, pw: pw)
        let s = try XCTUnwrap(SegModel.shape(det, out, inputSize: input))
        XCTAssertEqual(s.cx, 64, accuracy: 1.5)
        XCTAssertEqual(s.cy, 64, accuracy: 1.5)
        XCTAssertEqual(s.a, 24, accuracy: 2.0)
        XCTAssertEqual(s.b, 24, accuracy: 2.0)
        XCTAssertEqual(s.area, .pi * 24 * 24, accuracy: .pi * 24 * 24 * 0.1)
    }

    func testTopDepthIsTheNearQuarter() {
        let w = 20, h = 10
        var d = [Float](repeating: 0.8, count: w * h)
        d[5 * w + 10] = 0.6                         // the top of the fruit, nearer
        d[5 * w + 11] = 0.6
        let z = DeviceAnalyzer.topDepth(d, w, h, u: 0.5, v: 0.5, r: 0.05)
        XCTAssertNotNil(z)
        XCTAssertLessThanOrEqual(z!, 0.8001)          // Float 0.8 reads back as 0.80000001
        XCTAssertNil(DeviceAnalyzer.topDepth([Float](repeating: 0, count: w * h), w, h, u: 0.5, v: 0.5, r: 0.05))
    }

    func testDeviceResultFigures() {
        let fr = [
            DeviceFruit(id: 1, x: 0.5, y: 0.5, a: 0.05, b: 0.05, angle: 0, full: true, dmm: 60),
            DeviceFruit(id: 2, x: 0.3, y: 0.5, a: 0.05, b: 0.05, angle: 0, full: true, dmm: 70, defects: ["Decay"]),
            DeviceFruit(id: 3, x: 0.7, y: 0.5, a: 0.05, b: 0.05, angle: 0, full: false, dmm: 0),
        ]
        let r = DeviceResult(time: Date(), bin: "B1", lot: "L", crop: "برتقال", fruits: fr, distanceCM: 70, ms: 400,
                             hasDefectModel: true, hasQualityModel: false)
        XCTAssertEqual(r.count, 3)
        XCTAssertEqual(r.measured, 2)
        XCTAssertEqual(r.mean, 65, accuracy: 1e-9)
        XCTAssertEqual(r.std, 5, accuracy: 1e-9)
        XCTAssertEqual(r.defectivePct, 50, accuracy: 1e-9)
        XCTAssertEqual(r.sizeClasses.reduce(0) { $0 + $1.n }, 2)
        XCTAssertEqual(r.defectCounts.first?.name, "Decay")
        // saved and read back
        let back = try? JSONDecoder().decode(DeviceResult.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(back?.fruits.count, 3)
    }

    func testPhoneLabelsDecode() throws {
        let json = ##"{"ok": true, "boxes": [{"k": "rot", "x": 0.1, "y": 0.1, "w": 0.1, "h": 0.1, "poly": [[0.1,0.1],[0.2,0.1],[0.2,0.2]]}], "defects": [{"key": "rot", "name": "عفن", "color": "#c33"}]}"##
        let l = try JSONDecoder().decode(PhoneLabels.self, from: Data(json.utf8))
        XCTAssertEqual(l.boxes?.count, 1)
        XCTAssertEqual(l.defects?.first?.name, "عفن")
    }

    func testClassifierReadsScores() {
        let names = ["creasing", "cuts", "decay", "good", "removed_stem"]
        let p = Classifier.best([0.05, 0.05, 0.1, 0.7, 0.1], names: names)
        XCTAssertEqual(p?.0, "good")
        XCTAssertEqual(Double(p?.1 ?? 0), 0.7, accuracy: 1e-5)
        let l = Classifier.best([1, 5, 2, 0, 0], names: names)       // raw scores -> softmax
        XCTAssertEqual(l?.0, "cuts")
        XCTAssertGreaterThan(l?.1 ?? 0, 0.9)
        XCTAssertNil(Classifier.best([], names: names))
        XCTAssertEqual(Classifier.best([0.2, 0.8], names: [])?.0, "1")
    }

    func testFruitCloseUpCut() {
        // a fruit in the middle of a 3000x4000 photo, radius 5% of the width
        let cut = FruitCloseUp.cutRect(cx: 0.5, cy: 0.5, r: 0.05, width: 3000, height: 4000)
        XCTAssertEqual(cut.width, cut.height)
        XCTAssertEqual(cut.midX, 1500, accuracy: 1)
        XCTAssertEqual(cut.midY, 2000, accuracy: 1)
        XCTAssertEqual(cut.width, 375, accuracy: 1)          // 2.5 x radius x width
        // the fruit centre lands in the middle of the view, and the cut corner on 0,0
        let c = FruitCloseUp.toView([0.5, 0.5], cut: cut, photo: CGSize(width: 3000, height: 4000), side: 300)
        XCTAssertEqual(c.x, 150, accuracy: 1)
        XCTAssertEqual(c.y, 150, accuracy: 1)
        let o = FruitCloseUp.toView([Double(cut.minX) / 3000, Double(cut.minY) / 4000], cut: cut, photo: CGSize(width: 3000, height: 4000), side: 300)
        XCTAssertEqual(o.x, 0, accuracy: 0.5)
        XCTAssertEqual(o.y, 0, accuracy: 0.5)
        // a fruit at the edge still gets a full square (padded), never an empty one
        let e = FruitCloseUp.cutRect(cx: 0.01, cy: 0.99, r: 0.05, width: 3000, height: 4000)
        XCTAssertGreaterThan(e.width, 0)
        XCTAssertFalse(e.intersection(CGRect(x: 0, y: 0, width: 3000, height: 4000)).isNull)
        XCTAssertEqual(FruitCloseUp.toView([0.5], cut: cut, photo: CGSize(width: 3000, height: 4000), side: 300), .zero)
    }

    func testFruitPagerClampAndEdgeCut() {
        XCTAssertEqual(FruitCloseUp.clamp(-3, count: 10), 0)
        XCTAssertEqual(FruitCloseUp.clamp(4, count: 10), 4)
        XCTAssertEqual(FruitCloseUp.clamp(99, count: 10), 9)
        XCTAssertEqual(FruitCloseUp.clamp(2, count: 0), 0)
        // a 300x400 grey photo; a fruit at its very corner is still cut as a full square, padded with black
        let ctx = CGContext(data: nil, width: 300, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(gray: 0.5, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
        let cg = ctx.makeImage()!
        let json = #"{"n":1,"d":60,"color":"x","blemish":0,"defects":[],"cx":0.0,"cy":0.0,"r":0.1}"#
        let f = try! JSONDecoder().decode(FruitRow.self, from: Data(json.utf8))
        let made = FruitCloseUp.cutImage(cg, fruit: f)
        XCTAssertNotNil(made)
        XCTAssertEqual(made!.0.size.width, made!.0.size.height)
        XCTAssertEqual(made!.0.size.width, 75, accuracy: 1)       // 2.5 x 0.1 x 300
        // a fruit with no position gives no picture instead of a crash
        let none = try! JSONDecoder().decode(FruitRow.self, from: Data(#"{"n":2,"d":60,"color":"x","blemish":0,"defects":[]}"#.utf8))
        XCTAssertNil(FruitCloseUp.cutImage(cg, fruit: none))
    }
}
