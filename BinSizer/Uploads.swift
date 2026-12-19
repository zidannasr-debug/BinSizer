import Foundation
import UIKit
import UserNotifications

/// Photos are saved on the phone first, then sent to the PC in the background.
/// The PC analyzes them in its own time, so scanning never waits.
@MainActor
final class UploadQueue: ObservableObject {
    static let shared = UploadQueue()

    @Published private(set) var pending: Int = 0
    @Published private(set) var sending = false
    @Published private(set) var lastError: String? = nil

    private let root: URL
    private var running = false
    private var timer: Timer?
    private var bgTask: UIBackgroundTaskIdentifier = .invalid

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        root = docs.appendingPathComponent("upload-queue", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        pending = items().count
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { _ in
            Task { @MainActor in UploadQueue.shared.kick() }
        }
    }

    private func items() -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return all.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("meta.json").path) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Save the photo on the phone and start sending.
    func add(_ packet: CapturePacket) {
        var meta = packet.meta
        let now = Date()
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        meta["taken"] = f.string(from: now)
        let stamp = String(format: "%.0f", now.timeIntervalSince1970 * 1000)
        let qid = stamp + "-" + UUID().uuidString.prefix(8).lowercased()
        meta["qid"] = qid
        let dir = root.appendingPathComponent(qid, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try packet.jpeg.write(to: dir.appendingPathComponent("image.jpg"))
            if let d = packet.depth { try d.write(to: dir.appendingPathComponent("depth.bin")) }
            if let c = packet.confidence { try c.write(to: dir.appendingPathComponent("conf.bin")) }
            if let d = packet.depths { try d.write(to: dir.appendingPathComponent("depths.bin")) }
            if let c = packet.confs { try c.write(to: dir.appendingPathComponent("confs.bin")) }
            let m = try JSONSerialization.data(withJSONObject: meta)
            try m.write(to: dir.appendingPathComponent("meta.json"))   // last: marks the item complete
        } catch {
            lastError = tr("مقدرتش أحفظ الصورة على الموبايل", "Couldn't save the photo on the phone")
        }
        pending = items().count
        kick()
    }

    /// Send whatever is waiting. Safe to call any time.
    func kick() {
        if running { return }
        let host = UserDefaults.standard.string(forKey: "host") ?? ""
        if host.isEmpty || items().isEmpty { pending = items().count; return }
        running = true
        sending = true
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "uploads") {
            Task { @MainActor in UploadQueue.shared.endBackground() }
        }
        Task {
            var failures = 0
            while let item = self.items().first {
                let res = await UploadQueue.send(item, host: host)
                if res != 0 {
                    // 1 = sent; -1 = the PC answered but refused this photo (damaged): drop it so it can't block the rest
                    try? FileManager.default.removeItem(at: item)
                    failures = 0
                    self.lastError = res < 0 ? tr("صورة اترفضت من الكمبيوتر واتشالت", "The PC refused one photo; it was removed") : nil
                } else {
                    failures += 1
                    self.lastError = tr("مش قادر يوصل للكمبيوتر، هيحاول تاني لوحده", "Can't reach the PC, will retry automatically")
                    if failures >= 3 { break }
                    try? await Task.sleep(nanoseconds: UInt64(failures) * 3_000_000_000)
                }
                self.pending = self.items().count
            }
            self.pending = self.items().count
            let sentAll = self.pending == 0 && failures == 0
            self.running = false
            self.sending = false
            if sentAll { self.watchAnalysis(host: host) } else { self.endBackground() }
        }
    }

    private var watching = false

    /// After the last photo is sent, wait for the PC to finish and tell the user.
    private func watchAnalysis(host: String) {
        if watching { endBackground(); return }
        watching = true
        Task {
            var rounds = 0
            while rounds < 120 {
                rounds += 1
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if !self.items().isEmpty { break }   // new photos came in: the next round will watch
                guard let u = API.url(host, "/api/queue") else { break }
                guard let res = try? await URLSession.shared.data(from: u),
                      let j = try? JSONSerialization.jsonObject(with: res.0) as? [String: Any] else { continue }
                let left = (j["pending"] as? Int) ?? 0
                let busy = ((j["busy"] as? String) ?? "").isEmpty == false
                if left == 0 && !busy {
                    UploadQueue.notify(tr("التحليل خلص", "Analysis finished"),
                                       tr("كل الصور اتحللت. افتح الإحصائيات علشان تشوف النتايج.", "All photos are analyzed. Open Statistics to see the results."))
                    break
                }
            }
            self.watching = false
            self.endBackground()
        }
    }

    static func askPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    nonisolated static func notify(_ title: String, _ body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    func endBackground() {
        if bgTask != .invalid {
            UIApplication.shared.endBackgroundTask(bgTask)
            bgTask = .invalid
        }
    }

    /// 1 sent, 0 could not reach the PC (try again later), -1 the PC refused it or the files are damaged
    nonisolated private static func send(_ dir: URL, host: String) async -> Int {
        guard let u = API.url(host, "/upload") else { return 0 }
        guard let img = try? Data(contentsOf: dir.appendingPathComponent("image.jpg")),
              let meta = try? Data(contentsOf: dir.appendingPathComponent("meta.json")) else { return -1 }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.timeoutInterval = 3600  // full-resolution photos are several MB: give slow Wi-Fi up to an hour
        let boundary = "GSort-" + UUID().uuidString
        req.setValue("multipart/form-data; boundary=" + boundary, forHTTPHeaderField: "Content-Type")
        var body = Data()
        func text(_ s: String) { body.append(s.data(using: .utf8)!) }
        func file(_ name: String, _ filename: String, _ data: Data) {
            text("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n")
            text("Content-Type: application/octet-stream\r\n\r\n")
            body.append(data)
            text("\r\n")
        }
        file("image", "photo.jpg", img)
        if let d = try? Data(contentsOf: dir.appendingPathComponent("depth.bin")) { file("depth", "depth.bin", d) }
        if let c = try? Data(contentsOf: dir.appendingPathComponent("conf.bin")) { file("confidence", "conf.bin", c) }
        if let d = try? Data(contentsOf: dir.appendingPathComponent("depths.bin")) { file("depths", "depths.bin", d) }
        if let c = try? Data(contentsOf: dir.appendingPathComponent("confs.bin")) { file("confs", "confs.bin", c) }
        text("--\(boundary)\r\nContent-Disposition: form-data; name=\"meta\"\r\n\r\n")
        body.append(meta)
        text("\r\n--\(boundary)--\r\n")
        do {
            let (data, resp) = try await URLSession.shared.upload(for: req, from: body)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code >= 500 || code == 0 { return 0 }          // PC busy or broken: keep it and retry
            guard code == 200, let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return -1 }
            return (j["ok"] as? Bool) == true ? 1 : -1
        } catch {
            return 0
        }
    }
}
