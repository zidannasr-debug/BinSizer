import SwiftUI
import UIKit

// MARK: - Data from the PC

struct NamedPct: Codable, Identifiable, Hashable {
    let name: String
    let n: Int
    let pct: Double
    var id: String { name }
}

struct PackSize: Codable, Hashable {
    let name: String
    let pct: Double
    let kg: Int
    let cartons: Int
}

struct Packout: Codable, Hashable {
    let fruit_g: Int
    let fruits_per_bin: Int
    let bin_kg: Double
    let carton_kg: Double
    let bins: Int
    let total_kg: Int
    let waste_pct: Double
    let good_kg: Int
    let cartons: Int
    let sizes: [PackSize]
}

struct QualityClass: Codable, Hashable, Identifiable {
    let key: String
    let name: String
    var id: String { key }
}

struct LotStats: Codable {
    let packout: Packout?
    let bins: Int
    let count: Int
    let measured: Int
    let mean: Double
    let std: Double
    let min: Double
    let max: Double
    let sizes: [NamedPct]
    let colors: [NamedPct]
    let defects: [NamedPct]
    let clean_pct: Double
    let grades: [NamedPct]?
    let crop: String
    let first: String
    let last: String
    let lot: String?
    let farm: String?
    let pending: Int?
}

struct BinRow: Codable, Identifiable, Hashable {
    let id: String
    let time: String
    let bin: String
    let crop: String
    let count: Int
    let measured: Int
    let mean: Double
    let defective: Int
}

struct LotBins: Codable {
    let bins: [BinRow]
    let pending: Int
}

struct FruitRow: Codable, Identifiable, Hashable {
    let n: Int
    let d: Double
    let color: String
    let blemish: Double
    let defects: [String]
    let checked: Bool?
    let cx: Double?
    let cy: Double?
    let r: Double?
    let g: Double?
    let poly: [[Double]]?
    let line: [Double]?
    let size_color: String?
    let shapes: [DefectShape]?
    var id: Int { n }
}

struct DefectShape: Codable, Hashable {
    let name: String
    let color: String
    let poly: [[Double]]
}

struct BinMeta: Codable {
    let id: String
    let time: String
    let bin: String
    let lot: String
    let farm: String
    let fruits: [FruitRow]
    let partial: Int
    let crop_key: String?
    let defect_colors: [String: String]?
}

enum StatsAPI {
    static var host: String { UserDefaults.standard.string(forKey: "host") ?? "" }

    static func url(_ path: String, _ query: [String: String] = [:]) -> URL? {
        guard let base = API.url(host, "/"), var c = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        c.path = path
        var q = query
        q["lang"] = AppPrefs.lang
        c.queryItems = q.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return c.url
    }

    static func get<T: Decodable>(_ type: T.Type, _ path: String, _ query: [String: String] = [:]) async throws -> T {
        guard let u = url(path, query) else { throw URLError(.badURL) }
        var req = URLRequest(url: u)
        req.timeoutInterval = 10
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, _) = try await URLSession.shared.data(for: req)
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// POST a JSON body; nil when it worked, otherwise a message to show.
    static func post(_ path: String, _ body: [String: Any], timeout: TimeInterval = 20) async -> String? {
        guard let u = url(path) else { return tr("مفيش عنوان للكمبيوتر", "No PC address") }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, resp) = try? await URLSession.shared.data(for: req) else {
            return tr("مقدرتش أوصل للكمبيوتر", "Couldn't reach the PC")
        }
        if (resp as? HTTPURLResponse)?.statusCode == 200 { return nil }
        let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (j?["message"] as? String) ?? tr("حصل خطأ", "Something went wrong")
    }

    /// the photo with nothing drawn on it (the app draws outlines and sizes itself)
    static func photo(_ id: String) -> URL? { url("/api/photo/" + id) }

    static func binImage(_ id: String, thumb: Bool) -> URL? {
        url("/api/bin_image/" + id, thumb ? ["thumb": "1"] : [:])
    }
}

let defectRed = DS.danger
let goodGreen = DS.success
let sizeTones: [Color] = [
    Color(red: 0.62, green: 0.75, blue: 0.55), Color(red: 0.36, green: 0.62, blue: 0.42),
    Color(red: 0.13, green: 0.46, blue: 0.33), Color(red: 0.93, green: 0.60, blue: 0.20),
    Color(red: 0.85, green: 0.42, blue: 0.15), Color(red: 0.60, green: 0.30, blue: 0.15)
]

// MARK: - Horizontal bar chart

struct HBarChart: View {
    let items: [NamedPct]
    var tones: [Color]? = nil
    var tint: Color = brandGreen
    var labelWidth: CGFloat = 92
    @State private var grown = false

    var body: some View {
        let top = Swift.max(1.0, items.map { $0.pct }.max() ?? 1)
        VStack(spacing: 10) {
            ForEach(Array(items.enumerated()), id: \.offset) { pair in
                let it = pair.element
                let col = tones.map { $0[pair.offset % $0.count] } ?? tint
                HStack(spacing: 10) {
                    Text(it.name)
                        .font(.footnote)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .frame(width: labelWidth, alignment: .leading)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(DS.sunken)
                            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(col)
                                .frame(width: !grown || it.pct <= 0 ? 0 : Swift.max(4, g.size.width * it.pct / top))
                        }
                    }
                    .frame(height: 16)
                    .accessibilityHidden(true)
                    Text(String(format: "%.0f%%", it.pct))
                        .font(.system(.footnote, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .frame(width: 44, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .motion(.easeOut(duration: 0.45), value: items)
        .motion(.spring(response: 0.6, dampingFraction: 0.85), value: grown)
        .onAppear { grown = true }
    }
}

// MARK: - One lot's summary (used by Statistics and Reports)

struct LotSummaryContent: View {
    let s: LotStats

    var body: some View {
        VStack(spacing: 14) {
            Card(title: tr("ملخص", "Summary"), trailing: dateRange) {
                HStack {
                    BigStat(value: "\(s.measured)", unit: "", label: tr("حباية اتقاست", "fruits measured"))
                    BigStat(value: String(format: "%.1f", s.mean), unit: tr("مم", "mm"), label: tr("متوسط القطر", "average diameter"))
                }
                Divider()
                HStack {
                    SmallStat(label: tr("صناديق", "Bins"), value: "\(s.bins)")
                    SmallStat(label: tr("كل الحبات", "All fruits"), value: "\(s.count)")
                    SmallStat(label: tr("أصغر / أكبر", "Min / max"), value: String(format: "%.0f / %.0f", s.min, s.max))
                    SmallStat(label: tr("سليمة", "Clean"), value: String(format: "%.0f%%", s.clean_pct))
                }
            }
            Card(title: tr("نسب الأحجام", "Size distribution"), trailing: tr("مم", "mm")) {
                if s.measured == 0 { emptyLine } else { HBarChart(items: s.sizes, tones: sizeTones) }
            }
            Card(title: tr("نسب العيوب", "Defects"), trailing: tr("من الحبات المقاسة", "of measured fruits")) {
                if s.measured == 0 { emptyLine } else { HBarChart(items: s.defects, tint: defectRed) }
            }
            if let g = s.grades, s.measured > 0 {
                Card(title: tr("درجات الجودة", "Quality grades"), trailing: tr("حسب مقاس العيوب", "by defect size")) {
                    HBarChart(items: g, tones: gradeTones)
                }
            }
            if let p = s.packout { PackoutCard(p: p) }
            if !s.colors.isEmpty {
                Card(title: tr("الألوان", "Colour")) {
                    HBarChart(items: s.colors, tint: brandOrange)
                }
            }
        }
    }

    private var dateRange: String? {
        if s.first.isEmpty { return nil }
        let a = String(s.first.prefix(10)), b = String(s.last.prefix(10))
        return a == b ? a : a + " → " + b
    }

    private var emptyLine: some View {
        Text(tr("لسه مفيش حبات اتقاست في اللوت ده", "No fruits measured in this lot yet"))
            .font(.footnote).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Statistics (home tab)

struct StatsView: View {
    @ObservedObject var lots: LotStore
    @ObservedObject var queue = UploadQueue.shared
    var openSettings: () -> Void
    @AppStorage("host") private var host: String = ""
    @AppStorage("statsLot") private var selected: String = ""
    @State private var reports: [LotStats] = []
    @State private var stats: LotStats? = nil
    @State private var loading = false
    @State private var failed = false
    @State private var choosing = false
    @State private var pdf: PDFFile? = nil

    private var selectedTitle: String { selected.isEmpty ? tr("كل اللوتات", "All lots") : tr("لوت", "Lot") + " " + selected }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if host.isEmpty {
                        connectCard
                    } else {
                        LotField(title: selectedTitle, subtitle: farmOf(selected)) { choosing = true }
                        if queue.pending > 0 || (stats?.pending ?? 0) > 0 {
                            pendingLine.transition(.move(edge: .top).combined(with: .opacity))
                        }
                        if let s = stats {
                            LotSummaryContent(s: s)
                                .transition(.opacity)
                            if !selected.isEmpty {
                                NavigationLink(value: selected) {
                                    LinkRow(icon: "photo.on.rectangle.angled", title: tr("صور اللوت وتحليل كل صورة", "Lot photos and per-photo analysis"))
                                }
                                .buttonStyle(PressableStyle())
                            }
                        } else if failed {
                            offlineCard
                        } else {
                            VStack(spacing: DS.gap) { SkeletonCard(rows: 1); SkeletonCard(rows: 4); SkeletonCard(rows: 3) }
                                .transition(.opacity)
                        }
                    }
                }
                .padding(DS.pad)
                .motion(value: stats == nil)
                .motion(value: queue.pending > 0 || (stats?.pending ?? 0) > 0)
            }
            .background(DS.canvas)
            .navigationTitle(tr("الإحصائيات", "Statistics"))
            .navigationDestination(for: String.self) { lot in LotBinsView(lot: lot) }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if let s = stats, s.bins > 0 {
                        Button { pdf = ReportPDF.make(s, title: selectedTitle, farm: farmOf(selected)) } label: {
                            Image(systemName: "doc.richtext")
                        }
                        .accessibilityLabel(tr("تقرير PDF", "PDF report"))
                    }
                }
            }
            .sheet(isPresented: $choosing) {
                LotChooser(codes: lotCodes, reports: reports, lots: lots, selected: $selected)
                    .appLanguage()
            }
            .sheet(item: $pdf) { f in ActivityView(items: [f.url]) }
            .refreshable { await load() }
            .task(id: selected + host) { await load() }
            .onChange(of: queue.pending) { _, _ in Task { await load() } }
        }
    }

    private var lotCodes: [String] {
        var out: [String] = []
        for r in reports { if let l = r.lot, !l.isEmpty, !out.contains(l) { out.append(l) } }
        for l in lots.lots where !out.contains(l.code) { out.append(l.code) }
        return out
    }

    private func farmOf(_ code: String) -> String {
        reports.first { $0.lot == code }?.farm ?? lots.lots.first { $0.code == code }?.farm ?? ""
    }

    private var pendingLine: some View {
        let n = Swift.max(queue.pending, 0) + (stats?.pending ?? 0)
        return HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(tr("\(n) صورة لسه بتترفع أو بتتحلل", "\(n) photos still uploading or being analyzed"))
                .font(.footnote)
            Spacer()
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
    }

    private var connectCard: some View {
        StateView(icon: "desktopcomputer", title: tr("اكتب عنوان الكمبيوتر الأول", "Enter the PC address first"),
                  message: tr("الإحصائيات بتيجي من برنامج G-sort على الكمبيوتر.", "Statistics come from G-sort on the PC."),
                  tint: DS.green, actionTitle: tr("فتح الإعدادات", "Open Settings"), action: openSettings)
            .padding(.top, 40)
    }

    private var offlineCard: some View {
        StateView(icon: "wifi.exclamationmark", title: tr("مش قادر يوصل للكمبيوتر", "Can't reach the PC"),
                  message: tr("اتأكد إن G-sort شغال على الكمبيوتر وإن الموبايل على نفس الشبكة.", "Make sure G-sort is running on the PC and the phone is on the same network."),
                  tint: DS.warning, actionTitle: tr("حاول تاني", "Try again"), action: { Task { await load() } })
            .padding(.top, 30)
    }

    private func load() async {
        guard !host.isEmpty else { return }
        loading = true
        async let r = try? StatsAPI.get([LotStats].self, "/api/reports")
        async let s = try? StatsAPI.get(LotStats.self, "/api/stats", ["lot": selected])
        let (rr, ss) = await (r, s)
        await MainActor.run {
            if let rr { reports = rr }
            animate {
                if let ss { stats = ss; failed = false } else if stats == nil { failed = true }
            }
            loading = false
        }
    }
}

// MARK: - Reports tab

struct ReportsView: View {
    @AppStorage("host") private var host: String = ""
    @State private var reports: [LotStats] = []
    @State private var failed = false
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    if host.isEmpty {
                        StateView(icon: "desktopcomputer", title: tr("اكتب عنوان الكمبيوتر الأول", "Enter the PC address first"),
                                  message: tr("من تبويب الإعدادات.", "In the Settings tab."), tint: DS.green)
                            .padding(.top, 40)
                    } else if !loaded && !failed {
                        ForEach(0..<3, id: \.self) { _ in SkeletonCard(rows: 2) }
                    } else if failed && reports.isEmpty {
                        StateView(icon: "wifi.exclamationmark", title: tr("مش قادر يوصل للكمبيوتر", "Can't reach the PC"),
                                  message: tr("اتأكد إن G-sort شغال على الكمبيوتر.", "Make sure G-sort is running on the PC."),
                                  tint: DS.warning, actionTitle: tr("حاول تاني", "Try again"), action: { Task { await load() } })
                            .padding(.top, 30)
                    } else if reports.isEmpty {
                        StateView(icon: "doc.text.magnifyingglass", title: tr("لسه مفيش تقارير", "No reports yet"),
                                  message: tr("صوّر أول صندوق وهيظهر تقرير اللوت هنا.", "Scan the first bin and the lot report shows up here."),
                                  tint: DS.green)
                            .padding(.top, 30)
                    }
                    ForEach(reports, id: \.reportKey) { r in
                        NavigationLink(value: r.reportKey) { ReportCard(r: r) }
                            .buttonStyle(PressableStyle())
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                .padding(DS.pad)
                .motion(value: reports.map(\.reportKey))
            }
            .background(DS.canvas)
            .navigationTitle(tr("التقارير", "Reports"))
            .navigationDestination(for: String.self) { key in
                if let r = reports.first(where: { $0.reportKey == key }) { ReportDetailView(r: r) }
            }
            .refreshable { await load() }
            .task(id: host) { await load() }
        }
    }

    private func load() async {
        guard !host.isEmpty else { loaded = true; return }
        let r = try? await StatsAPI.get([LotStats].self, "/api/reports")
        await MainActor.run {
            if let r { reports = r.filter { $0.bins > 0 || !($0.lot ?? "").isEmpty }; failed = false } else { failed = true }
            loaded = true
        }
    }
}

extension LotStats {
    var reportKey: String { "lot:" + (lot ?? "") }
    var title: String {
        let l = lot ?? ""
        return l.isEmpty ? tr("بدون لوت", "No lot") : tr("لوت", "Lot") + " " + l
    }
    var topDefect: NamedPct? { defects.filter { $0.n > 0 }.max { $0.pct < $1.pct } }

    /// Plain-text report for sharing (WhatsApp, mail...).
    var shareText: String {
        var t = "G-sort — " + title
        if let f = farm, !f.isEmpty { t += " — " + f }
        t += "\n"
        if !first.isEmpty { t += tr("التاريخ: ", "Date: ") + String(first.prefix(10)) + (first.prefix(10) == last.prefix(10) ? "" : " → " + String(last.prefix(10))) + "\n" }
        if !crop.isEmpty { t += tr("الصنف: ", "Crop: ") + crop + "\n" }
        t += tr("الصناديق: ", "Bins: ") + "\(bins)" + "\n"
        t += tr("الحبات المقاسة: ", "Fruits measured: ") + "\(measured)" + tr(" من ", " of ") + "\(count)" + "\n"
        t += tr("متوسط القطر: ", "Average diameter: ") + String(format: "%.1f ± %.1f", mean, std) + tr(" مم", " mm")
        t += " (" + String(format: "%.0f–%.0f", min, max) + ")\n"
        t += tr("سليمة: ", "Clean: ") + String(format: "%.0f%%", clean_pct) + "\n\n"
        t += tr("الأحجام:", "Sizes:") + "\n"
        for s in sizes { t += "  " + s.name + ": " + String(format: "%.0f%%", s.pct) + " (\(s.n))\n" }
        t += "\n" + tr("العيوب:", "Defects:") + "\n"
        for d in defects where d.n > 0 { t += "  " + d.name + ": " + String(format: "%.1f%%", d.pct) + " (\(d.n))\n" }
        if defects.allSatisfy({ $0.n == 0 }) { t += "  " + tr("مفيش", "None") + "\n" }
        return t
    }
}

struct ReportCard: View {
    let r: LotStats

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.title).font(.headline)
                    Text([r.farm ?? "", r.crop].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(String(r.last.prefix(10))).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            HStack {
                SmallStat(label: tr("صناديق", "Bins"), value: "\(r.bins)")
                SmallStat(label: tr("اتقاست", "Measured"), value: "\(r.measured)")
                SmallStat(label: tr("متوسط", "Average"), value: String(format: "%.1f", r.mean))
                SmallStat(label: tr("سليمة", "Clean"), value: String(format: "%.0f%%", r.clean_pct), highlight: r.measured > 0 && r.clean_pct < 80)
            }
            if r.measured > 0 {
                SizeStrip(items: r.sizes)
                if let d = r.topDefect {
                    Text(tr("أكتر عيب: ", "Top defect: ") + d.name + String(format: " %.1f%%", d.pct))
                        .font(.caption).foregroundStyle(defectRed)
                }
            }
        }
        .padding(DS.pad)
        .cardStyle()
        .accessibilityElement(children: .combine)
    }
}

/// One thin bar split by size class.
struct SizeStrip: View {
    let items: [NamedPct]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            GeometryReader { g in
                HStack(spacing: 1.5) {
                    ForEach(Array(items.enumerated()), id: \.offset) { p in
                        if p.element.pct > 0 {
                            Rectangle().fill(sizeTones[p.offset % sizeTones.count])
                                .frame(width: Swift.max(2, (g.size.width - 12) * p.element.pct / 100))
                        }
                    }
                }
            }
            .frame(height: 10)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            HStack(spacing: 10) {
                ForEach(Array(items.enumerated()), id: \.offset) { p in
                    if p.element.pct > 0 {
                        HStack(spacing: 3) {
                            Circle().fill(sizeTones[p.offset % sizeTones.count]).frame(width: 6, height: 6)
                            Text(p.element.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
        }
    }
}

struct ReportDetailView: View {
    let r: LotStats
    @State private var pdf: PDFFile? = nil

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let f = r.farm, !f.isEmpty {
                    HStack {
                        Label(f, systemImage: "leaf").font(.subheadline)
                        Spacer()
                        if !r.crop.isEmpty { Text(r.crop).font(.subheadline).foregroundStyle(.secondary) }
                    }
                    .padding(.horizontal, 4)
                }
                LotSummaryContent(s: r)
                if let lot = r.lot {
                    NavigationLink {
                        LotBinsView(lot: lot)
                    } label: {
                        LinkRow(icon: "photo.on.rectangle.angled", title: tr("صور اللوت", "Lot photos"), detail: "\(r.bins)")
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            .padding(DS.pad)
        }
        .background(DS.canvas)
        .navigationTitle(r.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { pdf = ReportPDF.make(r, title: r.title, farm: r.farm ?? "") } label: {
                        Label(tr("تقرير PDF", "PDF report"), systemImage: "doc.richtext")
                    }
                    ShareLink(item: r.shareText) { Label(tr("نص التقرير", "Report as text"), systemImage: "text.alignleft") }
                } label: { Image(systemName: "square.and.arrow.up") }
            }
        }
        .sheet(item: $pdf) { f in ActivityView(items: [f.url]) }
    }
}

// MARK: - Photos of a lot

struct LotBinsView: View {
    let lot: String
    @State private var data: LotBins? = nil
    @State private var failed = false

    var body: some View {
        List {
            if let p = data?.pending, p > 0 {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(tr("\(p) صورة بتتحلل دلوقتي", "\(p) photos being analyzed")).font(.footnote).foregroundStyle(.secondary)
                }
            }
            if let bins = data?.bins {
                if bins.isEmpty {
                    StateView(icon: "photo.on.rectangle", title: tr("لسه مفيش صور في اللوت ده", "No photos in this lot yet"), tint: DS.green)
                        .listRowBackground(Color.clear)
                }
                ForEach(bins) { b in
                    NavigationLink {
                        BinDetailView(id: b.id, title: b.bin)
                    } label: {
                        BinRowView(b: b)
                    }
                }
            } else if failed {
                StateView(icon: "wifi.exclamationmark", title: tr("مش قادر يوصل للكمبيوتر", "Can't reach the PC"), tint: DS.warning,
                          actionTitle: tr("حاول تاني", "Try again"), action: { Task { await load() } })
                    .listRowBackground(Color.clear)
            } else {
                ForEach(0..<6, id: \.self) { _ in
                    HStack(spacing: 12) {
                        SkeletonBlock(height: 76, width: 58)
                        VStack(alignment: .leading, spacing: 8) { SkeletonBlock(height: 14, width: 120); SkeletonBlock(height: 10, width: 160) }
                    }
                    .modifier(Shimmer())
                }
            }
        }
        .listStyle(.insetGrouped)
        .motion(value: data?.bins.map(\.id) ?? [])
        .navigationTitle(tr("صور لوت", "Lot") + " " + lot)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        let r = try? await StatsAPI.get(LotBins.self, "/api/lot_bins", ["lot": lot])
        await MainActor.run {
            if let r { data = r; failed = false } else if data == nil { failed = true }
        }
    }
}

struct BinRowView: View {
    let b: BinRow

    var body: some View {
        HStack(spacing: 12) {
            RemoteImage(url: StatsAPI.binImage(b.id, thumb: true), maxPixel: 240) { img in
                img.resizable().scaledToFill()
            } placeholder: {
                DS.sunken
            }
            .frame(width: 58, height: 76)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(b.bin).font(.subheadline.weight(.semibold))
                Text(b.time).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                HStack(spacing: 10) {
                    Text(tr("\(b.measured) اتقاست", "\(b.measured) measured")).font(.caption)
                    Text(String(format: tr("متوسط %.1f مم", "avg %.1f mm"), b.mean)).font(.caption)
                }
                .foregroundStyle(.secondary)
            }
            Spacer()
            if b.defective > 0 {
                Text(tr("\(b.defective) معيوبة", "\(b.defective) defective"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(defectRed)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(defectRed.opacity(0.12), in: Capsule())
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - One photo

struct BinDetailView: View {
    let id: String
    let title: String
    @State private var meta: BinMeta? = nil
    @State private var stats: LotStats? = nil
    @State private var failed = false
    @State private var zoom = false
    @State private var fixing: FruitRow? = nil
    @State private var hiddenDefects: Set<String> = []
    @State private var hiddenFruits: Set<Int> = []
    @State private var hideSizes = false
    @State private var corrError: String? = nil
    @State private var hideAllMarks = false
    @State private var classes: [QualityClass] = []
    @State private var saving = false
    @State private var markMode = false
    @State private var marking: FruitRow? = nil
    @State private var closeUp: FruitRow? = nil
    @State private var newCrop: String? = nil
    @State private var cropError: String? = nil

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                RemoteImage(url: StatsAPI.photo(id), maxPixel: 2400) { img in
                    img.resizable().scaledToFit()
                        .overlay { if let m = meta { DefectMarks(fruits: m.fruits, colors: m.defect_colors ?? [:], hidden: hiddenDefects, hideAll: hideAllMarks) } }
                        .overlay {
                            if let m = meta {
                                FruitMarks(fruits: m.fruits, hidden: $hiddenFruits, sizesOff: hideSizes,
                                           onPick: markMode ? { marking = $0 } : nil) { zoom = true }
                            }
                        }
                } placeholder: {
                    DS.sunken.aspectRatio(0.75, contentMode: .fit).modifier(Shimmer())
                }
                .clipShape(RoundedRectangle(cornerRadius: DS.radius, style: .continuous))
                .accessibilityLabel(tr("صورة الصندوق", "Bin photo"))
                .accessibilityHint(tr("دوس على الحباية تخفيها، أو برة الحبات تكبّر الصورة", "Tap a fruit to hide it, or elsewhere to enlarge"))
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.footnote.weight(.semibold)).foregroundStyle(.white)
                        .padding(8).background(.black.opacity(0.45), in: Circle()).padding(10)
                        .allowsHitTesting(false)
                }
                if meta != nil {
                    HStack {
                        Button {
                            Haptics.select()
                            animate(DS.quick) { hideSizes.toggle() }
                        } label: {
                            Pill(title: hideSizes ? tr("أظهر المقاسات", "Show sizes") : tr("إخفاء المقاسات", "Hide sizes"),
                                 systemImage: hideSizes ? "ruler" : "eye.slash", on: hideSizes)
                        }
                        .buttonStyle(PressableStyle(scale: 0.94))
                        Button {
                            Haptics.select()
                            animate(DS.quick) { markMode.toggle() }
                        } label: {
                            Pill(title: tr("علّم عيب", "Mark defect"), systemImage: "pencil.tip.crop.circle", on: markMode)
                        }
                        .buttonStyle(PressableStyle(scale: 0.94))
                        .accessibilityHint(tr("بعدها دوس على الحباية وارسم العيب بصباعك", "Then tap a fruit and draw the defect with your finger"))
                        Spacer()
                        Text(markMode ? tr("دوس على الحباية اللي فيها العيب", "Tap the fruit with the defect")
                                      : tr("دوس على الحباية تخفيها", "Tap a fruit to hide it"))
                            .font(.caption2).foregroundStyle(markMode ? DS.green : .secondary)
                    }
                }
                if let m = meta {
                    DefectLegend(fruits: m.fruits, colors: m.defect_colors ?? [:], hidden: $hiddenDefects, hideAll: $hideAllMarks)
                }

                if let s = stats, let m = meta {
                    Card(title: tr("الصورة دي", "This photo"), trailing: m.time) {
                        HStack {
                            SmallStat(label: tr("اتقاست", "Measured"), value: "\(s.measured)")
                            SmallStat(label: tr("مش كاملة", "Partial"), value: "\(m.partial)")
                            SmallStat(label: tr("متوسط", "Average"), value: String(format: "%.1f", s.mean))
                            SmallStat(label: tr("أصغر / أكبر", "Min / max"), value: String(format: "%.0f / %.0f", s.min, s.max))
                        }
                        Text(tr("الحبات اللي حدودها مش كاملة بتتعد بس مش بتدخل في الحسابات.", "Fruits with an incomplete outline are counted but left out of the figures."))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    if s.measured > 0 {
                        Card(title: tr("نسب الأحجام", "Size distribution"), trailing: tr("مم", "mm")) {
                            HBarChart(items: s.sizes, tones: sizeTones)
                        }
                    }
                    Card(title: tr("الحبات", "Fruits"), trailing: tr("الرقم زي اللي على الصورة", "Numbers match the photo")) {
                        VStack(spacing: 0) {
                            ForEach(m.fruits) { f in
                                Button { Haptics.tap(); closeUp = f } label: { FruitLine(f: f) }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("fruit.row.\(f.n)")
                                    .accessibilityHint(tr("يفتح صورة الحباية لوحدها", "Opens a photo of this fruit alone"))
                                if f.n != m.fruits.last?.n { Divider() }
                            }
                            Text(tr("دوس على أي حباية تشوف صورتها لوحدها. ولو متقيّمة غلط صحّحها من هناك، والتصحيح بيتحفظ ويدخل في تدريب الموديل.", "Tap a fruit to see it on its own. If it is judged wrong, fix it there; fixes are saved and used to train the model."))
                                .font(.caption2).foregroundStyle(.secondary).padding(.top, 6)
                        }
                    }
                } else if failed {
                    StateView(icon: "wifi.exclamationmark", title: tr("مش قادر يوصل للكمبيوتر", "Can't reach the PC"), tint: DS.warning,
                              actionTitle: tr("حاول تاني", "Try again"), action: { Task { await load() } })
                } else {
                    SkeletonCard(rows: 1)
                    SkeletonCard(rows: 5)
                }
            }
            .padding(DS.pad)
        }
        .background(DS.canvas)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        // `presenting:` hands the chosen fruit to the buttons, so the correction is sent even though the dialog
        // clears `fixing` as it closes (reading `fixing` inside the button could find it already nil).
        .confirmationDialog(fixing.map { tr("الحباية رقم \($0.n) هي:", "Fruit #\($0.n) is:") } ?? "",
                            isPresented: Binding(get: { fixing != nil }, set: { if !$0 { fixing = nil } }),
                            titleVisibility: .visible, presenting: fixing) { f in
            if classes.isEmpty {
                Button(tr("بيحمّل الأنواع... جرّب تاني", "Loading classes… try again")) {}
            }
            ForEach(classes) { c in
                Button(c.name, role: c.key == "not_fruit" ? .destructive : nil) {
                    Task { await correct(f.n, c.key) }
                }
            }
            Button(tr("إلغاء", "Cancel"), role: .cancel) {}
        }
        .overlay {
            if saving {
                ProgressView().controlSize(.large).padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DS.radius, style: .continuous))
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
        .motion(DS.quick, value: saving)
        .modifier(cropControls)
        .sheet(item: $closeUp) { f in
            let list = meta?.fruits ?? [f]
            FruitCloseUp(cid: id, fruits: list, start: list.firstIndex { $0.n == f.n } ?? 0,
                         correct: { fixing = $0 }, mark: { marking = $0 })
                .presentationDetents([.large]).appLanguage()
        }
        .fullScreenCover(item: $marking) { f in
            DefectDrawView(cid: id, fruit: f) { Task { await load() } }.appLanguage()
        }
        .alert(tr("مقدرتش أحفظ", "Not saved"), isPresented: Binding(get: { corrError != nil }, set: { if !$0 { corrError = nil } })) {
            Button(tr("حسناً", "OK"), role: .cancel) {}
        } message: { Text(corrError ?? "") }
        .fullScreenCover(isPresented: $zoom) {
            ZoomImageView(url: StatsAPI.photo(id), fruits: meta?.fruits, hidden: $hiddenFruits, sizesOff: hideSizes) { zoom = false }
        }
    }

    private func correct(_ n: Int, _ label: String) async {
        guard let u = StatsAPI.url("/api/correct/" + id) else { return }
        await MainActor.run { saving = true }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["n": n, "label": label])
        req.timeoutInterval = 15
        let code = ((try? await URLSession.shared.data(for: req))?.1 as? HTTPURLResponse)?.statusCode ?? 0
        await load()
        await MainActor.run {
            saving = false
            fixing = nil
            if label == "not_fruit" { hiddenFruits.removeAll() }   // the numbers after it moved up by one
            if code != 200 {
                Haptics.error()
                corrError = tr("التصحيح ما اتحفظش. اتأكد إن الموبايل متوصل بالكمبيوتر وجرّب تاني.",
                               "The correction was not saved. Check the phone is connected to the PC and try again.")
            } else {
                Haptics.success()
            }
        }
    }

    private func load() async {
        guard let u = StatsAPI.url("/api/bin/" + id) else { return }
        do {
            var req = URLRequest(url: u)
            req.timeoutInterval = 10
            let (data, _) = try await URLSession.shared.data(for: req)
            let m = try JSONDecoder().decode(BinMeta.self, from: data)
            let s = try JSONDecoder().decode(LotStats.self, from: data)
            await MainActor.run { animate { meta = m; stats = s; failed = false } }
            if classes.isEmpty, let c = try? await StatsAPI.get([QualityClass].self, "/api/quality_classes", ["crop": m.crop_key ?? ""]) {
                await MainActor.run { classes = c }   // the defect list of this bin's crop
            }
        } catch {
            await MainActor.run { if meta == nil { failed = true } }
        }
    }
}

/// The crop menu of a bin, its confirmation and its error (kept apart so the bin screen stays simple to compile).
private struct BinCropControls: ViewModifier {
    let meta: BinMeta?
    @Binding var newCrop: String?
    @Binding var cropError: String?
    let change: (String) -> Void

    func body(content: Content) -> some View {
        content
            .toolbar {
                if let m = meta {
                    ToolbarItem(placement: .primaryAction) { menu(m) }
                }
            }
            .confirmationDialog(title, isPresented: asking, titleVisibility: .visible, presenting: newCrop) { c in
                Button(tr("أيوه، حلّله تاني", "Yes, analyse again")) { change(c) }
                Button(tr("إلغاء", "Cancel"), role: .cancel) {}
            } message: { _ in
                Text(tr("الصورة هتتحلل تاني بموديلات المحصول ده. التصحيحات اللي على حباتها هتتشال لأن ترقيمها بيتغيّر، والنتيجة القديمة بتتحفظ على الكمبيوتر.",
                        "The photo is analysed again with this crop's models. Fixes on its fruits are dropped (they get renumbered); the old result is kept on the PC."))
            }
            .alert(tr("ماتغيّرش", "Not changed"), isPresented: failed) {
                Button(tr("تمام", "OK"), role: .cancel) {}
            } message: {
                Text(cropError ?? "")
            }
    }

    private var title: String {
        guard let c = newCrop else { return "" }
        let name = Crops.named(c).display
        return tr("يتحلل تاني كـ \(name)؟", "Analyse again as \(name)?")
    }

    private var asking: Binding<Bool> {
        Binding(get: { newCrop != nil }, set: { if !$0 { newCrop = nil } })
    }

    private var failed: Binding<Bool> {
        Binding(get: { cropError != nil }, set: { if !$0 { cropError = nil } })
    }

    private func menu(_ m: BinMeta) -> some View {
        let current = m.crop_key ?? ""
        return Menu {
            Section(tr("الصندوق ده متسجّل كـ", "This bin is saved as")) {
                ForEach(Crops.all, id: \.name) { c in
                    Button {
                        if c.name != current { newCrop = c.name }
                    } label: {
                        if c.name == current { Label(c.display, systemImage: "checkmark") } else { Text(c.display) }
                    }
                }
            }
        } label: {
            Label(Crops.named(current).display, systemImage: "leaf")
        }
        .accessibilityIdentifier("bin.crop")
        .accessibilityLabel(tr("غيّر المحصول", "Change the crop"))
    }
}

extension BinDetailView {
    /// The bin was saved with the wrong crop: the PC analyses it again as `crop`.
    var cropControls: some ViewModifier {
        BinCropControls(meta: meta, newCrop: $newCrop, cropError: $cropError) { c in Task { await changeCrop(c) } }
    }

    func changeCrop(_ crop: String) async {
        await MainActor.run { animate(DS.quick) { saving = true } }
        let err = await StatsAPI.post("/api/capture/" + id + "/crop", ["crop": crop], timeout: 90)
        await MainActor.run {
            animate(DS.quick) { saving = false }
            if let err { cropError = err; Haptics.error() } else { Haptics.success(); hiddenFruits = [] }
        }
        if err == nil { await load() }
    }
}

struct FruitLine: View {
    let f: FruitRow

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(f.n)")
                .font(.caption.weight(.bold))
                .monospacedDigit()
                .frame(width: 26, height: 26)
                .background(Color(.tertiarySystemFill), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(String(format: "%.1f", f.d)).font(.subheadline.weight(.semibold)).monospacedDigit()
                    + Text(" " + tr("مم", "mm")).font(.caption).foregroundColor(.secondary)
                    if let g = f.g, g > 0 {
                        Text("≈ \(Int(g)) " + tr("جم", "g")).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Text(f.color).font(.caption).foregroundStyle(.secondary)
                }
                if f.checked == true {
                    Label(tr("متصحّحة", "Corrected"), systemImage: "checkmark.seal.fill")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if f.defects.isEmpty {
                    Text(tr("سليمة", "Clean")).font(.caption).foregroundStyle(goodGreen)
                } else {
                    Text(f.defects.joined(separator: " · ")).font(.caption.weight(.medium)).foregroundStyle(defectRed)
                }
            }
            Spacer()
            Image(systemName: "photo").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

/// Full-screen photo with pinch to zoom.
struct ZoomImageView: View {
    let url: URL?
    var fruits: [FruitRow]? = nil
    var hidden: Binding<Set<Int>>? = nil
    var sizesOff = false
    var close: () -> Void
    @State private var scale: CGFloat = 1
    @State private var last: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            RemoteImage(url: url, maxPixel: 4096) { img in
                img.resizable().scaledToFit()
                    .overlay {
                        if let fruits, let hidden {
                            FruitMarks(fruits: fruits, hidden: hidden, sizesOff: sizesOff, interactive: false) {}
                        }
                    }
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(
                        MagnifyGesture()
                            .onChanged { v in scale = Swift.min(6, Swift.max(1, last * v.magnification)) }
                            .onEnded { _ in last = scale; if scale <= 1 { offset = .zero; lastOffset = .zero } }
                            .simultaneously(with: DragGesture()
                                .onChanged { v in
                                    if scale > 1 { offset = CGSize(width: lastOffset.width + v.translation.width, height: lastOffset.height + v.translation.height) }
                                }
                                .onEnded { _ in lastOffset = offset })
                    )
                    .onTapGesture(count: 2) {
                        animate(DS.spring) {
                            if scale > 1 { scale = 1; last = 1; offset = .zero; lastOffset = .zero } else { scale = 2.5; last = 2.5 }
                        }
                    }
            } placeholder: {
                ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 40, height: 40).glassCapsule()
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .accessibilityLabel(tr("إغلاق", "Close"))
            .padding(16)
        }
    }
}

/// A tappable row that opens another screen.
struct LinkRow: View {
    let icon: String
    let title: String
    var detail: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(DS.green)
                .frame(width: 34, height: 34)
                .background(DS.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
            Spacer()
            if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(12)
        .cardStyle()
        .contentShape(Rectangle())
    }
}
