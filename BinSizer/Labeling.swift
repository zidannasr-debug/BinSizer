import SwiftUI
import UIKit

// MARK: - Mark a defect with your finger (trains the PC's models)
//
// Opens one fruit big, you draw around the defect, pick its type and save. The PC stores it exactly like an
// outline drawn on the dashboard's labelling page, so it goes into the next training of the defect model,
// the quality model and their phone copies.

struct PhoneLabels: Decodable {
    struct Box: Decodable { let k: String?; let poly: [[Double]]? ; let x: Double?; let y: Double?; let w: Double?; let h: Double? }
    struct Defect: Decodable, Identifiable, Hashable { let key: String; let name: String; let color: String; var id: String { key } }
    let ok: Bool
    let boxes: [Box]?
    let defects: [Defect]?
}

enum LabelAPI {
    static func load(_ cid: String) async -> PhoneLabels? {
        try? await StatsAPI.get(PhoneLabels.self, "/api/phone_label/" + cid)
    }

    /// nil when saved, otherwise the reason
    static func send(_ cid: String, _ body: [String: Any]) async -> String? {
        guard let u = StatsAPI.url("/api/phone_label/" + cid) else { return tr("مفيش عنوان للكمبيوتر", "No PC address") }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, resp) = try? await URLSession.shared.data(for: req) else {
            return tr("مقدرتش أوصل للكمبيوتر", "Couldn't reach the PC")
        }
        if (resp as? HTTPURLResponse)?.statusCode == 200 { return nil }
        let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (j?["message"] as? String) ?? tr("ما اتحفظش", "Not saved")
    }
}

struct DefectDrawView: View {
    let cid: String
    let fruit: FruitRow
    var onDone: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var crop: UIImage? = nil
    @State private var cropRect: CGRect = .zero          // in photo pixels
    @State private var photoSize: CGSize = .zero
    @State private var labels: PhoneLabels? = nil
    @State private var points: [CGPoint] = []           // in crop-view points
    @State private var kind: PhoneLabels.Defect? = nil
    @State private var busy = false
    @State private var message: String? = nil
    @State private var saved = 0
    @State private var failed = false
    @State private var dragging = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                GeometryReader { g in
                    let side = min(g.size.width, g.size.height)
                    ZStack {
                        if let crop {
                            Image(uiImage: crop).resizable().scaledToFit()
                                .frame(width: side, height: side)
                            Canvas { ctx, size in
                                // outlines already saved on this photo
                                for b in labels?.boxes ?? [] {
                                    guard let poly = b.poly, poly.count >= 3 else { continue }
                                    let col = Color(hex: labels?.defects?.first { $0.key == b.k }?.color ?? "#ff4d4d")
                                    var p = Path()
                                    p.addLines(poly.map { toView($0, size) })
                                    p.closeSubpath()
                                    ctx.fill(p, with: .color(col.opacity(0.25)))
                                    ctx.stroke(p, with: .color(col), lineWidth: 2)
                                }
                                // what is being drawn now
                                if points.count > 1 {
                                    var p = Path()
                                    p.addLines(points)
                                    if points.count > 2 { p.closeSubpath() }
                                    let col = kind.map { Color(hex: $0.color) } ?? .yellow
                                    ctx.fill(p, with: .color(col.opacity(0.2)))
                                    ctx.stroke(p, with: .color(col), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                                }
                            }
                            .frame(width: side, height: side)
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { v in
                                        if !dragging { dragging = true; points = [] }      // each touch draws a new outline
                                        let p = CGPoint(x: min(side, max(0, v.location.x)), y: min(side, max(0, v.location.y)))
                                        if let last = points.last, hypot(p.x - last.x, p.y - last.y) < 3 { return }
                                        points.append(p)
                                    }
                                    .onEnded { _ in dragging = false }
                            )
                            .onAppear { currentSide = side }
                            .onChange(of: side) { _, v in currentSide = v }
                        } else if failed {
                            StateView(icon: "wifi.exclamationmark", title: tr("مقدرتش أجيب الصورة", "Couldn't load the photo"), tint: DS.warning)
                        } else {
                            ProgressView().controlSize(.large)
                        }
                    }
                    .frame(width: g.size.width, height: g.size.height)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: DS.radius, style: .continuous))
                    .environment(\.layoutDirection, .leftToRight)
                }
                .aspectRatio(1, contentMode: .fit)

                Text(points.count < 3 ? tr("ارسم بصباعك حوالين العيب", "Draw around the defect with your finger")
                                      : (kind == nil ? tr("اختار نوع العيب", "Choose the defect type") : tr("دوس حفظ", "Tap Save")))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(labels?.defects ?? []) { d in
                            Button {
                                Haptics.select()
                                animate(DS.quick) { kind = d }
                            } label: {
                                HStack(spacing: 6) {
                                    Circle().fill(Color(hex: d.color)).frame(width: 10, height: 10)
                                    Text(d.name)
                                }
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .foregroundStyle(kind == d ? Color.white : Color.primary)
                                .background(kind == d ? AnyShapeStyle(DS.greenSolid) : AnyShapeStyle(DS.surface), in: Capsule())
                                .overlay(Capsule().strokeBorder(DS.hairline, lineWidth: 0.5))
                            }
                            .buttonStyle(PressableStyle(scale: 0.94))
                        }
                    }
                    .padding(.horizontal, 2)
                }

                HStack(spacing: 10) {
                    Button {
                        Haptics.tap()
                        points = []
                    } label: { Label(tr("امسح", "Clear"), systemImage: "eraser") }
                        .buttonStyle(.bordered).disabled(points.isEmpty || busy)
                    Button {
                        Task { await undo() }
                    } label: { Label(tr("شيل آخر علامة", "Remove last"), systemImage: "arrow.uturn.backward") }
                        .buttonStyle(.bordered).disabled(busy || (labels?.boxes ?? []).isEmpty)
                    Spacer()
                    Button {
                        Task { await save() }
                    } label: {
                        if busy { ProgressView().tint(.white) } else { Text(tr("حفظ", "Save")).bold() }
                    }
                    .buttonStyle(.borderedProminent).tint(DS.greenSolid)
                    .disabled(busy || points.count < 3 || kind == nil)
                }
                .controlSize(.large)

                if let message {
                    Label(message, systemImage: saved > 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(saved > 0 ? DS.success : DS.warning)
                        .transition(.opacity)
                }
                Spacer(minLength: 0)
            }
            .padding(DS.pad)
            .background(DS.canvas)
            .navigationTitle(tr("علّم عيب · الحباية \(fruit.n)", "Mark a defect · fruit \(fruit.n)"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("تم", "Done")) { if saved > 0 { onDone() }; dismiss() }.fontWeight(.semibold)
                }
            }
            .task { await loadAll() }
        }
    }

    /// photo-normalized point -> point in the crop view
    private func toView(_ q: [Double], _ size: CGSize) -> CGPoint {
        guard q.count >= 2, cropRect.width > 0 else { return .zero }
        let x = (q[0] * photoSize.width - cropRect.minX) / cropRect.width * size.width
        let y = (q[1] * photoSize.height - cropRect.minY) / cropRect.height * size.height
        return CGPoint(x: x, y: y)
    }

    private func loadAll() async {
        async let l = LabelAPI.load(cid)
        guard let url = StatsAPI.photo(cid), let img = await ImageStore.shared.image(url, maxPixel: 4096), let cg = img.cgImage,
              let cx = fruit.cx, let cy = fruit.cy, let r = fruit.r else {
            failed = true
            labels = await l
            return
        }
        let W = CGFloat(cg.width), H = CGFloat(cg.height)
        let side = max(40, CGFloat(r) * W * 2.8)
        let rect = CGRect(x: CGFloat(cx) * W - side / 2, y: CGFloat(cy) * H - side / 2, width: side, height: side).integral
        let lbl = await l
        await MainActor.run {
            photoSize = CGSize(width: W, height: H)
            cropRect = rect
            labels = lbl
            if let part = cg.cropping(to: rect.intersection(CGRect(x: 0, y: 0, width: W, height: H))) {
                // pad back to the full square so view points map 1:1 to the crop rectangle
                let r2 = UIGraphicsImageRenderer(size: rect.size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
                crop = r2.image { ctx in
                    UIColor.black.setFill(); ctx.fill(CGRect(origin: .zero, size: rect.size))
                    let inter = rect.intersection(CGRect(x: 0, y: 0, width: W, height: H))
                    UIImage(cgImage: part).draw(in: CGRect(x: inter.minX - rect.minX, y: inter.minY - rect.minY,
                                                           width: inter.width, height: inter.height))
                }
            } else {
                failed = true
            }
        }
    }

    private func save() async {
        guard let kind, points.count >= 3, cropRect.width > 0, photoSize.width > 0 else { return }
        busy = true
        // the view is a square of the crop: view point -> photo pixel -> 0..1 of the photo
        let viewSide = max(1, currentSide)
        let poly = points.map { p -> [Double] in
            let x = (cropRect.minX + p.x / viewSide * cropRect.width) / photoSize.width
            let y = (cropRect.minY + p.y / viewSide * cropRect.height) / photoSize.height
            return [Double(x), Double(y)]
        }
        let err = await LabelAPI.send(cid, ["n": fruit.n, "k": kind.key, "poly": poly])
        let l = err == nil ? await LabelAPI.load(cid) : nil
        busy = false
        if err == nil {
            Haptics.success()
            saved += 1
            animate {
                points = []
                if let l { labels = l }
                message = tr("اتحفظ. ارسم عيب تاني أو دوس تم.", "Saved. Draw another defect or tap Done.")
            }
        } else {
            Haptics.error()
            animate { message = err }
        }
    }

    private func undo() async {
        busy = true
        let err = await LabelAPI.send(cid, ["n": fruit.n, "undo": true])
        let l = await LabelAPI.load(cid)
        busy = false
        if err == nil { Haptics.tap(); saved += 1 } else { Haptics.error() }
        animate {
            if let l { labels = l }
            message = err ?? tr("اتشالت آخر علامة في الحباية دي.", "The last mark on this fruit was removed.")
        }
    }

    /// side of the square drawing area, measured when the view lays out
    @State private var currentSide: CGFloat = 1
}
