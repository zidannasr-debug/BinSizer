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
}
