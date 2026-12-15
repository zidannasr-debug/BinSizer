import SwiftUI
import UIKit

struct ResultView: View {
    let result: AnalyzeResult
    let onClose: () -> Void

    // Natural fruit tones for the colour breakdown, in the order the PC sends them.
    private let fruitTones: [Color] = [
        Color(red: 0.36, green: 0.55, blue: 0.27), Color(red: 0.80, green: 0.74, blue: 0.24),
        Color(red: 0.93, green: 0.62, blue: 0.16), Color(red: 0.84, green: 0.38, blue: 0.16),
        Color(red: 0.72, green: 0.68, blue: 0.60), Color(red: 0.40, green: 0.31, blue: 0.24)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let img = decodedImage() {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    summaryCard

                    let sizes = result.sizes ?? []
                    if !sizes.isEmpty {
                        Card(title: "توزيع المقاسات", trailing: "مم") {
                            SizeBars(items: sizes)
                        }
                    }

                    let colors = result.colors ?? []
                    if !colors.isEmpty {
                        Card(title: "اللون") {
                            ColorBreakdown(items: colors, tones: fruitTones)
                        }
                    }

                    if let d = result.defects, !d.isEmpty {
                        Card(title: "العيوب") {
                            DefectList(items: d)
                        }
                    }

                    Label("النتيجة اتحفظت على الكمبيوتر", systemImage: "checkmark.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .safeAreaInset(edge: .bottom) {
                Button(action: onClose) {
                    Text("الصندوق اللي بعده")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(.white)
                        .background(brandGreen, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 4)
                .background(.bar)
            }
            .navigationTitle(result.bin?.isEmpty == false ? result.bin! : "النتيجة")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إغلاق", action: onClose)
                }
            }
        }
    }

    private var summaryCard: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                BigStat(value: "\(result.count ?? 0)", unit: "حبة", label: "العدد")
                Divider().frame(height: 44)
                BigStat(value: fmt1(result.mean), unit: "مم", label: "متوسط القطر")
            }
            .padding(.vertical, 14)

            Divider()

            HStack(spacing: 0) {
                SmallStat(label: "المدى", value: "\(fmt0(result.min))–\(fmt0(result.max)) مم")
                Divider().frame(height: 30)
                SmallStat(label: "الانحراف", value: "± \(fmt1(result.std)) مم")
                Divider().frame(height: 30)
                SmallStat(label: "بعيوب", value: "\(fmt1(result.blemished_pct))٪",
                          highlight: (result.blemished_pct ?? 0) > 5)
            }
            .padding(.vertical, 12)

            Divider()

            Text("اتقاس \(result.measured ?? 0) حبة كاملة · المسافة \(fmt0(result.distance_cm)) سم")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
        }
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func decodedImage() -> UIImage? {
        guard let s = result.image_b64, let d = Data(base64Encoded: s) else { return nil }
        return UIImage(data: d)
    }

    private func fmt1(_ v: Double?) -> String { String(format: "%.1f", v ?? 0) }
    private func fmt0(_ v: Double?) -> String { String(format: "%.0f", v ?? 0) }
}

// MARK: - Building blocks

struct Card<Content: View>: View {
    let title: String
    var trailing: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                if let t = trailing {
                    Text(t).font(.caption).foregroundStyle(.secondary)
                }
            }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct BigStat: View {
    let value: String
    let unit: String
    let label: String

    var body: some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(unit).font(.subheadline).foregroundStyle(.secondary)
            }
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

struct SmallStat: View {
    let label: String
    let value: String
    var highlight: Bool = false

    var body: some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(highlight ? Color(red: 0.80, green: 0.30, blue: 0.20) : .primary)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

struct SizeBars: View {
    let items: [NamedCount]

    var body: some View {
        let total = Swift.max(1, items.reduce(0) { $0 + $1.n })
        let mx = Swift.max(1, items.map { $0.n }.max() ?? 1)
        VStack(spacing: 9) {
            ForEach(Array(items.enumerated()), id: \.offset) { pair in
                let it = pair.element
                HStack(spacing: 10) {
                    Text(it.name)
                        .font(.footnote)
                        .monospacedDigit()
                        .frame(width: 74, alignment: .leading)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 3).fill(Color(.tertiarySystemFill))
                            RoundedRectangle(cornerRadius: 3)
                                .fill(it.n == mx ? brandGreen : brandGreen.opacity(0.55))
                                .frame(width: g.size.width * CGFloat(it.n) / CGFloat(mx))
                        }
                    }
                    .frame(height: 10)
                    Text("\(it.n)")
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                        .frame(width: 28, alignment: .trailing)
                    Text("\(Int((Double(it.n) / Double(total) * 100).rounded()))٪")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
            }
        }
    }
}

struct ColorBreakdown: View {
    let items: [NamedCount]
    let tones: [Color]

    var body: some View {
        let total = Swift.max(1, items.reduce(0) { $0 + $1.n })
        VStack(alignment: .leading, spacing: 12) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(Array(items.enumerated()), id: \.offset) { pair in
                let i = pair.offset; let it = pair.element
                        if it.n > 0 {
                            Rectangle()
                                .fill(tones[i % tones.count])
                                .frame(width: Swift.max(3, g.size.width * CGFloat(it.n) / CGFloat(total) - 2))
                        }
                    }
                }
            }
            .frame(height: 14)
            .clipShape(RoundedRectangle(cornerRadius: 4))

            VStack(spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { pair in
                let i = pair.offset; let it = pair.element
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(tones[i % tones.count])
                            .frame(width: 10, height: 10)
                        Text(it.name).font(.footnote)
                        Spacer()
                        Text("\(it.n)")
                            .font(.footnote.weight(.semibold))
                            .monospacedDigit()
                        Text("\(Int((Double(it.n) / Double(total) * 100).rounded()))٪")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing)
                    }
                }
            }
        }
    }
}

struct DefectList: View {
    let items: [NamedCount]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { pair in
                let i = pair.offset; let it = pair.element
                HStack {
                    Text(it.name).font(.subheadline)
                    Spacer()
                    Text("\(it.n)")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(it.n > 0 ? Color(red: 0.80, green: 0.30, blue: 0.20) : .secondary)
                }
                .padding(.vertical, 9)
                if i < items.count - 1 { Divider() }
            }
        }
    }
}
