import Foundation

struct NamedCount: Codable, Identifiable {
    let name: String
    let n: Int
    var id: String { name }
}

struct AnalyzeResult: Codable {
    let ok: Bool
    let message: String?
    let method: String?
    let count: Int?
    let measured: Int?
    let mean: Double?
    let std: Double?
    let min: Double?
    let max: Double?
    let distance_cm: Double?
    let sizes: [NamedCount]?
    let colors: [NamedCount]?
    let blemished: Int?
    let blemished_pct: Double?
    let defects: [NamedCount]?
    let image_b64: String?
    let bin: String?
    let lot: String?
    let farm: String?
}

struct PingResult: Codable {
    let ok: Bool
    let ai: Bool?
    let defect_model: Bool?
    let error: String?
}

enum API {
    static func url(_ host: String, _ path: String) -> URL? {
        var h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.hasPrefix("http://") { h = String(h.dropFirst(7)) }
        if h.hasPrefix("https://") { h = String(h.dropFirst(8)) }
        while h.hasSuffix("/") { h = String(h.dropLast()) }
        if h.isEmpty { return nil }
        if !h.contains(":") { h += ":8000" }
        return URL(string: "http://" + h + path)
    }

    static func ping(host: String) async throws -> PingResult {
        guard let u = url(host, "/ping") else { throw URLError(.badURL) }
        var req = URLRequest(url: u)
        req.timeoutInterval = 6
        let (data, _) = try await URLSession.shared.data(for: req)
        return try JSONDecoder().decode(PingResult.self, from: data)
    }

    static func lots(host: String) async -> [Lot]? {
        guard let u = url(host, "/api/lots") else { return nil }
        var req = URLRequest(url: u)
        req.timeoutInterval = 5
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        return try? JSONDecoder().decode([Lot].self, from: data)
    }

    static func addLot(host: String, lot: Lot) async {
        guard let u = url(host, "/api/lots") else { return }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.timeoutInterval = 5
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONEncoder().encode(lot)
        _ = try? await URLSession.shared.data(for: req)
    }

    static func analyze(host: String, packet: CapturePacket) async throws -> AnalyzeResult {
        guard let u = url(host, "/analyze") else { throw URLError(.badURL) }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.timeoutInterval = 180
        let boundary = "BinSizer-" + UUID().uuidString
        req.setValue("multipart/form-data; boundary=" + boundary, forHTTPHeaderField: "Content-Type")

        var body = Data()
        func text(_ s: String) { body.append(s.data(using: .utf8)!) }
        func addFile(_ name: String, _ filename: String, _ type: String, _ data: Data) {
            text("--\(boundary)\r\n")
            text("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n")
            text("Content-Type: \(type)\r\n\r\n")
            body.append(data)
            text("\r\n")
        }
        addFile("image", "photo.jpg", "image/jpeg", packet.jpeg)
        if let d = packet.depth { addFile("depth", "depth.bin", "application/octet-stream", d) }
        if let c = packet.confidence { addFile("confidence", "conf.bin", "application/octet-stream", c) }
        if let d = packet.depths { addFile("depths", "depths.bin", "application/octet-stream", d) }
        if let c = packet.confs { addFile("confs", "confs.bin", "application/octet-stream", c) }
        let metaData = try JSONSerialization.data(withJSONObject: packet.meta)
        text("--\(boundary)\r\n")
        text("Content-Disposition: form-data; name=\"meta\"\r\n\r\n")
        body.append(metaData)
        text("\r\n--\(boundary)--\r\n")

        let (data, _) = try await URLSession.shared.upload(for: req, from: body)
        return try JSONDecoder().decode(AnalyzeResult.self, from: data)
    }
}
