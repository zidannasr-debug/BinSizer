import SwiftUI
import UIKit

struct ResultView: View {
    let result: AnalyzeResult
    let onClose: () -> Void

    private let sizePalette: [Color] = [
        Color(red: 0.31, green: 0.47, blue: 0.85), Color(red: 0.17, green: 0.70, blue: 0.64),
        Color(red: 0.49, green: 0.76, blue: 0.26), Color(red: 0.95, green: 0.71, blue: 0.15),
        Color(red: 1.0, green: 0.48, blue: 0.10), Color(red: 0.88, green: 0.27, blue: 0.24),
        Color(red: 0.66, green: 0.33, blue: 0.78), Color(red: 0.54, green: 0.43, blue: 0.31)
    ]
    private let colorPalette: [Color] = [
        Color(red: 0.25, green: 0.64, blue: 0.30), Color(red: 0.95, green: 0.78, blue: 0.12),
        Color(red: 1.0, green: 0.54, blue: 0.12), Color(red: 0.85, green: 0.20, blue: 0.17),
        Color(red: 0.79, green: 0.76, blue: 0.69), Color(red: 0.29, green: 0.23, blue: 0.19)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let img = decodedImage() {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        kpi("\(result.count ?? 0)", "عدد الحبات")
                        kpi(fmt(result.mean), "متوسط القطر (مم)")
                        kpi("\(fmt0(result.min)) – \(fmt0(result.max))", "أصغر – أكبر (مم)")
                        kpi(fmt(result.blemished_pct) + "%", "حبات فيها عيوب")
                    }

                    Text("اتقاس \(result.measured ?? 0) حباية كاملة. الحبات المقطوعة أو المستخبية متعلّم عليها بالرمادي ومش داخلة في المقاسات. المسافة: \(fmt0(result.distance_cm)) سم.")
                        .font(.footnote)
                        .foregroundColor(.secondary)

                    section("توزيع المقاسات (مم)", result.sizes ?? [], sizePalette)
                    section("توزيع الألوان", result.colors ?? [], colorPalette)
                    if let d = result.defects, !d.isEmpty {
                        section("العيوب (موديل الذكاء الاصطناعي)", d, [Color.red])
                    }

                    Text("✓ النتيجة والصورة اتحفظوا على الكمبيوتر.")
                        .font(.footnote)
                        .foregroundColor(brandGreen)

                    Button(action: onClose) {
                        Text("صوّر الصندوق اللي بعده")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(brandOrange, in: RoundedRectangle(cornerRadius: 14))
                            .foregroundColor(.black)
                    }
                }
                .padding()
            }
            .navigationTitle(result.bin ?? "النتيجة")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("رجوع", action: onClose)
                }
            }
        }
    }

    private func decodedImage() -> UIImage? {
        guard let s = result.image_b64, let d = Data(base64Encoded: s) else { return nil }
        return UIImage(data: d)
    }

    private func fmt(_ v: Double?) -> String { String(format: "%.1f", v ?? 0) }
    private func fmt0(_ v: Double?) -> String { String(format: "%.0f", v ?? 0) }

    private func kpi(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 26, weight: .bold)).monospacedDigit()
            Text(label).font(.caption).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private func section(_ title: String, _ items: [NamedCount], _ palette: [Color]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.title3.bold())
            BarsView(items: items, palette: palette)
        }
    }
}

struct BarsView: View {
    let items: [NamedCount]
    let palette: [Color]

    var body: some View {
        let total = Swift.max(1, items.reduce(0) { $0 + $1.n })
        let mx = Swift.max(1, items.map { $0.n }.max() ?? 1)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.offset) { pair in
                let i = pair.offset
                let it = pair.element
                HStack(spacing: 8) {
                    Text(it.name)
                        .font(.subheadline)
                        .frame(width: 96, alignment: .leading)
                    GeometryReader { g in
                        RoundedRectangle(cornerRadius: 5)
                            .fill(palette[i % palette.count])
                            .frame(width: Swift.max(it.n > 0 ? 4 : 0, g.size.width * CGFloat(it.n) / CGFloat(mx)), height: 20)
                    }
                    .frame(height: 20)
                    Text("\(it.n) · \(Int((Double(it.n) / Double(total) * 100).rounded()))%")
                        .font(.caption)
                        .monospacedDigit()
                        .frame(width: 70, alignment: .trailing)
                }
            }
        }
    }
}
