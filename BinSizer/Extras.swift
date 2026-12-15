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
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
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
            .environment(\.layoutDirection, AppPrefs.isArabic ? .rightToLeft : .leftToRight)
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
