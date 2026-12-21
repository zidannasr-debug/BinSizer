import SwiftUI
import UIKit

// MARK: - Expected pack-out

struct PackoutCard: View {
    let p: Packout

    var body: some View {
        Card(title: tr("الإنتاج المتوقع", "Expected pack-out"),
             trailing: tr("\(p.bins) صندوق × \(Int(p.bin_kg)) كجم", "\(p.bins) bins × \(Int(p.bin_kg)) kg")) {
            HStack {
                BigStat(value: "\(p.cartons)", unit: "", label: tr("كرتونة سليمة", "sound cartons"))
                BigStat(value: String(format: "%.0f%%", p.waste_pct), unit: "", label: tr("هالك (عيوب)", "waste (defects)"))
            }
            Divider()
            HStack {
                SmallStat(label: tr("وزن الحباية", "Fruit weight"), value: tr("\(p.fruit_g) جم", "\(p.fruit_g) g"))
                SmallStat(label: tr("حبات في الصندوق", "Fruits per bin"), value: "\(p.fruits_per_bin)")
                SmallStat(label: tr("وزن سليم", "Sound weight"), value: tr("\(p.good_kg) كجم", "\(p.good_kg) kg"))
            }
            Divider()
            VStack(spacing: 8) {
                ForEach(Array(p.sizes.enumerated()), id: \.offset) { pair in
                    let s = pair.element
                    HStack {
                        Circle().fill(sizeTones[pair.offset % sizeTones.count]).frame(width: 8, height: 8)
                        Text(s.name).font(.footnote)
                        Spacer()
                        Text(tr("\(s.kg) كجم", "\(s.kg) kg")).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                        Text(tr("\(s.cartons) كرتونة", "\(s.cartons) ctn")).font(.footnote.weight(.semibold)).monospacedDigit()
                            .frame(minWidth: 74, alignment: .trailing)
                    }
                }
            }
            Text(tr("تقدير من أقطار الحبات المقاسة، ووزن الصندوق والكرتونة من إعدادات الكمبيوتر.",
                    "Estimated from the measured diameters; bin and carton weights come from the PC settings."))
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Lot field and chooser

struct LotField: View {
    let title: String
    let subtitle: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "leaf.fill").foregroundStyle(brandGreen)
                    .frame(width: 34, height: 34)
                    .background(brandGreen.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("اللوت", "Lot")).font(.caption).foregroundStyle(.secondary)
                    Text(title).font(.headline).lineLimit(1)
                    if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(12)
            .cardStyle()
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(tr("اللوت", "Lot") + ": " + title)
        .accessibilityHint(tr("دوس علشان تختار لوت تاني", "Tap to choose another lot"))
    }
}

struct LotChooser: View {
    let codes: [String]
    let reports: [LotStats]
    @ObservedObject var lots: LotStore
    @Binding var selected: String
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private func info(_ c: String) -> LotStats? { reports.first { $0.lot == c } }
    private func farm(_ c: String) -> String { info(c)?.farm ?? lots.lots.first { $0.code == c }?.farm ?? "" }

    private var filtered: [String] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty { return codes }
        return codes.filter { $0.lowercased().contains(q) || farm($0).lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                if search.isEmpty {
                    row(code: "", title: tr("كل اللوتات", "All lots"), sub: "", detail: "")
                }
                ForEach(filtered, id: \.self) { c in
                    let i = info(c)
                    let detail = i.map { tr("\($0.bins) صندوق · \(String($0.last.prefix(10)))", "\($0.bins) bins · \(String($0.last.prefix(10)))") } ?? tr("لسه مفيش صور", "No photos yet")
                    row(code: c, title: c, sub: farm(c), detail: detail)
                }
            }
            .searchable(text: $search, prompt: tr("دوّر برقم اللوت أو المزرعة", "Search lot or farm"))
            .navigationTitle(tr("اختار اللوت", "Choose a lot"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("إغلاق", "Close")) { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(code: String, title: String, sub: String, detail: String) -> some View {
        Button {
            Haptics.select()
            selected = code
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold))
                    if !sub.isEmpty { Text(sub).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) }
                if selected == code { Image(systemName: "checkmark").foregroundStyle(brandGreen).fontWeight(.semibold) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - PDF report

struct PDFFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// A4 page drawn from the same figures as the app.
struct ReportPage: View {
    let s: LotStats
    let title: String
    let farm: String

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                Image("Logo").resizable().scaledToFit().frame(width: 54, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("G-sort · Gelila").font(.caption).foregroundColor(.gray)
                    Text(title).font(.title2.weight(.bold))
                    Text([farm, s.crop].filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline).foregroundColor(.gray)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(tr("تاريخ التقرير", "Report date")).font(.caption2).foregroundColor(.gray)
                    Text(Date().formatted(date: .abbreviated, time: .shortened)).font(.caption)
                }
            }
            Rectangle().fill(brandGreen).frame(height: 3)

            HStack(spacing: 0) {
                cell(tr("صناديق", "Bins"), "\(s.bins)")
                cell(tr("حبات اتقاست", "Measured"), "\(s.measured)")
                cell(tr("متوسط القطر", "Avg diameter"), String(format: "%.1f ± %.1f", s.mean, s.std))
                cell(tr("أصغر / أكبر", "Min / max"), String(format: "%.0f / %.0f", s.min, s.max))
                cell(tr("سليمة", "Clean"), String(format: "%.0f%%", s.clean_pct))
            }

            section(tr("نسب الأحجام (مم)", "Size distribution (mm)")) { HBarChart(items: s.sizes, tones: sizeTones, labelWidth: 110) }
            section(tr("نسب العيوب", "Defects")) { HBarChart(items: s.defects.filter { $0.n > 0 || s.defects.count <= 6 }, tint: defectRed, labelWidth: 110) }
            if let g = s.grades, s.measured > 0 {
                section(tr("درجات الجودة", "Quality grades")) { HBarChart(items: g, tones: gradeTones, labelWidth: 110) }
            }
            if let p = s.packout {
                section(tr("الإنتاج المتوقع", "Expected pack-out")) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(tr("\(p.cartons) كرتونة سليمة (\(Int(p.carton_kg)) كجم) · هالك \(String(format: "%.0f", p.waste_pct))% · وزن الحباية \(p.fruit_g) جم",
                                "\(p.cartons) sound cartons (\(Int(p.carton_kg)) kg) · waste \(String(format: "%.0f", p.waste_pct))% · fruit \(p.fruit_g) g"))
                            .font(.subheadline.weight(.semibold))
                        ForEach(Array(p.sizes.enumerated()), id: \.offset) { pair in
                            HStack {
                                Text(pair.element.name).font(.footnote)
                                Spacer()
                                Text(tr("\(pair.element.kg) كجم", "\(pair.element.kg) kg")).font(.footnote).foregroundColor(.gray)
                                Text(tr("\(pair.element.cartons) كرتونة", "\(pair.element.cartons) ctn")).font(.footnote.weight(.semibold)).frame(width: 90, alignment: .trailing)
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            Text(tr("القياس من صور الصناديق بالآيفون (LiDAR). الحبات اللي حدودها مش كاملة مش داخلة في الحسابات. الإنتاج المتوقع تقدير.",
                    "Measured from iPhone LiDAR photos of the bins. Fruits with an incomplete outline are left out. Pack-out is an estimate."))
                .font(.caption2).foregroundColor(.gray)
        }
        .padding(36)
        .frame(width: 595, height: 842, alignment: .top)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }

    private func cell(_ label: String, _ value: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.headline).monospacedDigit()
            Text(label).font(.caption2).foregroundColor(.gray)
        }
        .frame(maxWidth: .infinity)
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.96), in: RoundedRectangle(cornerRadius: 10))
    }
}

enum ReportPDF {
    @MainActor
    static func make(_ s: LotStats, title: String, farm: String) -> PDFFile? {
        let page = ReportPage(s: s, title: title, farm: farm)
            .appLanguage()
        let renderer = ImageRenderer(content: page)
        renderer.proposedSize = ProposedViewSize(width: 595, height: 842)
        let safeName = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("G-sort \(safeName).pdf")
        var ok = false
        renderer.render { size, draw in
            var box = CGRect(x: 0, y: 0, width: 595, height: 842)
            guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
            ctx.beginPDFPage(nil)
            draw(ctx)
            ctx.endPDFPage()
            ctx.closePDF()
            ok = true
        }
        return ok ? PDFFile(url: url) : nil
    }
}

// MARK: - Defect marks on a bin photo (each defect type in its own colour, can be hidden)

extension Color {
    init(hex: String) {
        var h = hex.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        let v = UInt64(h, radix: 16) ?? 0x888888
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

private func defectColor(_ name: String, _ colors: [String: String]) -> Color {
    if let c = colors[name] { return Color(hex: c) }
    return defectRed
}

struct DefectMarks: View {
    let fruits: [FruitRow]
    let colors: [String: String]
    let hidden: Set<String>
    let hideAll: Bool

    var body: some View {
        GeometryReader { g in
            if !hideAll {
                ForEach(fruits) { f in
                    DefectMark(f: f, colors: colors, hidden: hidden, size: g.size)
                }
            }
        }
        .allowsHitTesting(false)
        .environment(\.layoutDirection, .leftToRight)   // marks sit on the photo: never mirrored in Arabic
    }
}

/// Only the defective part: its own outline when known; otherwise a small tag on the fruit.
private struct DefectMark: View {
    let f: FruitRow
    let colors: [String: String]
    let hidden: Set<String>
    let size: CGSize

    private func path(_ pl: [[Double]]) -> Path {
        Path { p in
            guard pl.count >= 3, pl[0].count >= 2 else { return }
            p.move(to: CGPoint(x: CGFloat(pl[0][0]) * size.width, y: CGFloat(pl[0][1]) * size.height))
            for q in pl.dropFirst() where q.count >= 2 {
                p.addLine(to: CGPoint(x: CGFloat(q[0]) * size.width, y: CGFloat(q[1]) * size.height))
            }
            p.closeSubpath()
        }
    }

    var body: some View {
        let shapes = (f.shapes ?? []).filter { !hidden.contains($0.name) }
        let untold = (f.shapes ?? []).isEmpty ? f.defects.filter { !hidden.contains($0) } : []
        ZStack(alignment: .topLeading) {
            ForEach(Array(shapes.enumerated()), id: \.offset) { pair in
                let c = Color(hex: pair.element.color)
                path(pair.element.poly).fill(c.opacity(0.3))
                path(pair.element.poly).stroke(c, lineWidth: 1.6)
            }
            if let first = untold.first, let cx = f.cx, let cy = f.cy, let r = f.r {
                // the defect is known but not where it is: a small tag instead of a ring round the whole fruit
                Text(verbatim: untold.count > 1 ? first + " +" + String(untold.count - 1) : first)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 3).padding(.vertical, 1)
                    .background(defectColor(first, colors).opacity(0.9), in: Capsule())
                    .fixedSize()
                    .position(x: CGFloat(cx) * size.width, y: CGFloat(cy) * size.height + CGFloat(r) * size.width * 0.72)
            }
        }
    }
}

struct DefectLegend: View {
    let fruits: [FruitRow]
    let colors: [String: String]
    @Binding var hidden: Set<String>
    @Binding var hideAll: Bool

    private var counts: [(String, Int)] {
        var c: [String: Int] = [:]
        for f in fruits { for d in f.defects { c[d, default: 0] += 1 } }
        return c.sorted { $0.value > $1.value }
    }

    var body: some View {
        let items = counts
        if !items.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                        Haptics.select()
                        animate(DS.quick) { hideAll.toggle() }
                    } label: {
                        Pill(title: hideAll ? tr("أظهر الكل", "Show all") : tr("إخفاء الكل", "Hide all"),
                             systemImage: hideAll ? "eye" : "eye.slash", on: hideAll)
                    }
                    .buttonStyle(PressableStyle(scale: 0.94))
                    ForEach(items, id: \.0) { pair in
                        let off = hidden.contains(pair.0) || hideAll
                        Button {
                            Haptics.select()
                            animate(DS.quick) {
                                if hidden.contains(pair.0) { hidden.remove(pair.0) } else { hidden.insert(pair.0) }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Circle().fill(defectColor(pair.0, colors)).frame(width: 10, height: 10)
                                Text(pair.0).font(.caption.weight(.medium)).strikethrough(off)
                                Text("\(pair.1)").font(.caption2).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 11).padding(.vertical, 7)
                            .background(DS.surface, in: Capsule())
                            .overlay(Capsule().strokeBorder(DS.hairline, lineWidth: 0.5))
                            .opacity(off ? 0.45 : 1)
                        }
                        .buttonStyle(PressableStyle(scale: 0.94))
                        .accessibilityLabel(pair.0 + ", \(pair.1)")
                        .accessibilityValue(off ? tr("مخفي", "hidden") : tr("ظاهر", "shown"))
                    }
                }
            }
        }
    }
}

// MARK: - Size table per crop: diameter range -> weight and count per carton (kept on the PC)

struct SizeRow: Codable, Identifiable, Hashable {
    var id = UUID()
    var from: Double
    var to: Double
    var g: Double
    var count: Int
    enum CodingKeys: String, CodingKey { case from, to, g, count }
}

struct SizeTableView: View {
    @AppStorage("crop") private var defaultCrop: String = "برتقال"
    @State private var crop: String = ""
    @State private var tables: [String: [SizeRow]] = [:]
    @State private var loading = true
    @State private var status = ""

    private var rows: Binding<[SizeRow]> {
        Binding(get: { tables[crop] ?? [] }, set: { tables[crop] = $0 })
    }

    var body: some View {
        Form {
            Section {
                Picker(tr("الصنف", "Crop"), selection: $crop) {
                    ForEach(Crops.all, id: \.name) { c in Text(c.display).tag(c.name) }
                }
            } footer: {
                Text(tr("لكل مدى قطر: وزن الحباية بالجرام، وعدد الحبات في الكرتونة (Count). الإنتاج المتوقع في التقارير بيتحسب منهم.",
                        "For each diameter range: fruit weight in grams and fruits per carton (count). The expected pack-out in reports uses them."))
            }
            Section {
                HStack {
                    Text(tr("من", "From")).frame(maxWidth: .infinity)
                    Text(tr("لحد", "To")).frame(maxWidth: .infinity)
                    Text(tr("وزن جم", "Weight g")).frame(maxWidth: .infinity)
                    Text("Count").frame(maxWidth: .infinity)
                }
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(rows) { $r in
                    HStack {
                        numField($r.from)
                        numField($r.to)
                        numField($r.g)
                        TextField("0", value: $r.count, format: .number)
                            .keyboardType(.numberPad).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    }
                    .monospacedDigit()
                }
                .onDelete { idx in rows.wrappedValue.remove(atOffsets: idx) }
                Button {
                    let last = rows.wrappedValue.last
                    let a = last?.to ?? 60
                    rows.wrappedValue.append(SizeRow(from: a, to: a + 5, g: 0, count: 0))
                } label: {
                    Label(tr("مدى جديد", "New range"), systemImage: "plus")
                }
            } header: {
                Text(tr("القطر بالمم", "Diameter in mm"))
            } footer: {
                Text(tr("اسحب السطر لليسار علشان تمسحه.", "Swipe a row to delete it."))
            }
            if !status.isEmpty {
                Section { Text(status).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(tr("جدول المقاسات", "Size table"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(tr("حفظ", "Save")) { Task { await save() } }.disabled(loading)
            }
        }
        .overlay { if loading { ProgressView() } }
        .task {
            if crop.isEmpty { crop = defaultCrop }
            await load()
        }
    }

    private func numField(_ v: Binding<Double>) -> some View {
        TextField("0", value: v, format: .number)
            .keyboardType(.decimalPad).multilineTextAlignment(.center).frame(maxWidth: .infinity)
    }

    private func load() async {
        if let t = try? await StatsAPI.get([String: [SizeRow]].self, "/api/size_table") {
            await MainActor.run { tables = t; loading = false }
        } else {
            await MainActor.run { loading = false; status = tr("مش قادر يوصل للكمبيوتر", "Can't reach the PC") }
        }
    }

    private func save() async {
        guard let u = StatsAPI.url("/api/size_table") else { return }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONEncoder().encode(tables)
        let ok = ((try? await URLSession.shared.data(for: req))?.1 as? HTTPURLResponse)?.statusCode == 200
        await MainActor.run { status = ok ? tr("✓ اتحفظ على الكمبيوتر", "✓ Saved on the PC") : tr("مقدرتش أحفظ", "Couldn't save") }
        if ok { await load() }
    }
}

// MARK: - Fruit outlines and the measured diameter on a bin photo (tap a fruit to hide / show its marks)

struct FruitMarks: View {
    let fruits: [FruitRow]
    @Binding var hidden: Set<Int>
    var sizesOff: Bool = false
    var interactive: Bool = true
    /// when set, tapping a fruit picks it (for marking a defect) instead of hiding it
    var onPick: ((FruitRow) -> Void)? = nil
    let onTapEmpty: () -> Void

    var body: some View {
        GeometryReader { g in
            let size = g.size
            ZStack(alignment: .topLeading) {
                ForEach(fruits) { f in
                    FruitMark(f: f, off: hidden.contains(f.n), sizesOff: sizesOff, size: size)
                }
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { v in tapped(v.location, size) })
            .allowsHitTesting(interactive)
        }
        .environment(\.layoutDirection, .leftToRight)   // the photo is never mirrored, so its marks must not be either
    }

    private func tapped(_ p: CGPoint, _ size: CGSize) {
        var best: Int? = nil
        var bestD = CGFloat.greatestFiniteMagnitude
        for f in fruits {
            guard let cx = f.cx, let cy = f.cy, let r = f.r else { continue }
            let dx = p.x - CGFloat(cx) * size.width
            let dy = p.y - CGFloat(cy) * size.height
            let dd = (dx * dx + dy * dy).squareRoot()
            if dd <= CGFloat(r) * size.width && dd < bestD {
                best = f.n
                bestD = dd
            }
        }
        if let n = best, let onPick, let f = fruits.first(where: { $0.n == n }) {
            Haptics.tap()
            onPick(f)
        } else if let n = best {
            animate(DS.quick) {
                if hidden.contains(n) { hidden.remove(n) } else { hidden.insert(n) }
            }
            Haptics.tap()
        } else {
            onTapEmpty()
        }
    }
}

private struct FruitMark: View {
    let f: FruitRow
    let off: Bool
    var sizesOff: Bool = false
    let size: CGSize

    private func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: CGFloat(x) * size.width, y: CGFloat(y) * size.height) }
    private var rpx: CGFloat { CGFloat(f.r ?? 0) * size.width }
    /// text size follows the fruit size, so small fruit get small labels
    private var fs: CGFloat { max(7, min(11, rpx * 0.34)) }

    private var outline: Path {
        Path { p in
            guard let pl = f.poly, pl.count >= 3, pl[0].count >= 2 else { return }
            p.move(to: pt(pl[0][0], pl[0][1]))
            for q in pl.dropFirst() where q.count >= 2 { p.addLine(to: pt(q[0], q[1])) }
            p.closeSubpath()
        }
    }

    private var ruler: Path {
        Path { p in
            guard let l = f.line, l.count == 4 else { return }
            let a = pt(l[0], l[1])
            let b = pt(l[2], l[3])
            let ang = atan2(b.y - a.y, b.x - a.x)
            let tx = -sin(ang) * 3
            let ty = cos(ang) * 3
            p.move(to: a); p.addLine(to: b)
            p.move(to: CGPoint(x: a.x - tx, y: a.y - ty)); p.addLine(to: CGPoint(x: a.x + tx, y: a.y + ty))
            p.move(to: CGPoint(x: b.x - tx, y: b.y - ty)); p.addLine(to: CGPoint(x: b.x + tx, y: b.y + ty))
        }
    }

    var body: some View {
        let c = pt(f.cx ?? 0, f.cy ?? 0)
        ZStack(alignment: .topLeading) {
            outline.stroke(Color(hex: f.size_color ?? "#1f8a4c"), lineWidth: 1.5)
                .opacity(off ? 0 : 1)
            if !off && !sizesOff {
                ruler.stroke(Color.black.opacity(0.7), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                ruler.stroke(Color.white, style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
                if f.cx != nil {
                    Text(verbatim: String(format: "%.0f", f.d))
                        .font(.system(size: fs, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.9), radius: 1.2)
                        .fixedSize()
                        .position(x: c.x, y: c.y + rpx * 0.32)
                }
            }
            if f.cx != nil {
                Text(verbatim: String(f.n))
                    .font(.system(size: fs * 0.85, weight: .semibold, design: .rounded))
                    .foregroundStyle(.black)
                    .frame(width: fs * 1.6, height: fs * 1.6)
                    .background(Circle().fill(Color.white.opacity(off ? 0.5 : 0.9)))
                    .position(x: c.x, y: c.y - rpx * 0.45)
            }
        }
        .allowsHitTesting(false)
    }
}


/// Extra, Class I, Class II, rejected
let gradeTones: [Color] = [Color(red: 0.12, green: 0.54, blue: 0.30), Color(red: 0.35, green: 0.64, blue: 0.41),
                           Color(red: 0.88, green: 0.65, blue: 0.15), Color(red: 0.75, green: 0.22, blue: 0.17)]
