import SwiftUI

/// One fruit on its own: a square cut of the bin photo around it, its outline and the line its size was measured on,
/// and its figures. From here it can be corrected or a defect drawn on it.
struct FruitCloseUp: View {
    let cid: String
    let fruit: FruitRow
    var correct: () -> Void
    var mark: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var crop: UIImage? = nil
    @State private var rect: CGRect = .zero          // the cut, in photo pixels
    @State private var photo: CGSize = .zero
    @State private var failed = false
    @State private var showMarks = true

    /// The square cut around a fruit (photo pixels). cx, cy are 0..1 of the photo, r is 0..1 of its width.
    static func cutRect(cx: Double, cy: Double, r: Double, width W: CGFloat, height H: CGFloat, margin: CGFloat = 2.5) -> CGRect {
        let side = max(40, CGFloat(r) * W * margin)
        return CGRect(x: CGFloat(cx) * W - side / 2, y: CGFloat(cy) * H - side / 2, width: side, height: side).integral
    }

    /// A point given as 0..1 of the photo -> its place in a view of `side` points showing `cut`.
    static func toView(_ p: [Double], cut: CGRect, photo: CGSize, side: CGFloat) -> CGPoint {
        guard p.count >= 2, cut.width > 0, cut.height > 0 else { return .zero }
        return CGPoint(x: (CGFloat(p[0]) * photo.width - cut.minX) / cut.width * side,
                       y: (CGFloat(p[1]) * photo.height - cut.minY) / cut.height * side)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: DS.gap) {
                    picture
                    figures
                    HStack(spacing: 10) {
                        Button {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { correct() }
                        } label: {
                            Label(tr("صحّح التقييم", "Fix the result"), systemImage: "checkmark.seal")
                                .frame(maxWidth: .infinity).padding(.vertical, 12)
                                .background(DS.green, in: RoundedRectangle(cornerRadius: DS.radius, style: .continuous))
                                .foregroundStyle(.white).font(.subheadline.weight(.semibold))
                        }
                        Button {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { mark() }
                        } label: {
                            Label(tr("علّم عيب", "Mark defect"), systemImage: "pencil.tip.crop.circle")
                                .frame(maxWidth: .infinity).padding(.vertical, 12)
                                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: DS.radius, style: .continuous))
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    .buttonStyle(PressableStyle(scale: 0.97))
                    .accessibilityIdentifier("closeup.actions")
                }
                .padding(DS.pad)
            }
            .background(DS.canvas)
            .navigationTitle(tr("الحباية رقم \(fruit.n)", "Fruit #\(fruit.n)"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("قفل", "Close")) { dismiss() }
                }
                if let crop {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: Image(uiImage: crop), preview: SharePreview(tr("الحباية \(fruit.n)", "Fruit \(fruit.n)"), image: Image(uiImage: crop)))
                    }
                }
            }
            .task { await load() }
        }
    }

    private var picture: some View {
        GeometryReader { g in
            let side = g.size.width
            ZStack {
                if let crop {
                    Image(uiImage: crop).resizable().scaledToFit()
                    if showMarks {
                        if let pl = fruit.poly, pl.count >= 3 {
                            Path { p in
                                let pts = pl.map { Self.toView($0, cut: rect, photo: photo, side: side) }
                                p.move(to: pts[0]); pts.dropFirst().forEach { p.addLine(to: $0) }; p.closeSubpath()
                            }
                            .stroke(Color(hex: fruit.size_color ?? "#1f8a4c"), lineWidth: 2.5)
                        }
                        if let ln = fruit.line, ln.count == 4 {
                            Path { p in
                                p.move(to: Self.toView([ln[0], ln[1]], cut: rect, photo: photo, side: side))
                                p.addLine(to: Self.toView([ln[2], ln[3]], cut: rect, photo: photo, side: side))
                            }
                            .stroke(.white, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        }
                        ForEach(fruit.shapes ?? [], id: \.self) { s in
                            Path { p in
                                let pts = s.poly.map { Self.toView($0, cut: rect, photo: photo, side: side) }
                                guard let f = pts.first else { return }
                                p.move(to: f); pts.dropFirst().forEach { p.addLine(to: $0) }; p.closeSubpath()
                            }
                            .fill(Color(hex: s.color).opacity(0.3))
                            .overlay(Path { p in
                                let pts = s.poly.map { Self.toView($0, cut: rect, photo: photo, side: side) }
                                guard let f = pts.first else { return }
                                p.move(to: f); pts.dropFirst().forEach { p.addLine(to: $0) }; p.closeSubpath()
                            }.stroke(Color(hex: s.color), lineWidth: 1.8))
                        }
                    }
                } else if failed {
                    StateView(icon: "photo", title: tr("مش قادر يجيب صورة الحباية", "Couldn't load the fruit photo"), tint: DS.warning)
                } else {
                    DS.sunken.modifier(Shimmer())
                }
            }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: DS.radius, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture { animate(DS.quick) { showMarks.toggle() } }
        }
        .aspectRatio(1, contentMode: .fit)
        .overlay(alignment: .bottomTrailing) {
            if crop != nil {
                Text(showMarks ? tr("دوس تخفي الحدود", "Tap to hide marks") : tr("دوس تظهر الحدود", "Tap to show marks"))
                    .font(.caption2).foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.black.opacity(0.45), in: Capsule()).padding(8).allowsHitTesting(false)
            }
        }
        .accessibilityLabel(tr("صورة الحباية", "Fruit photo"))
    }

    private var figures: some View {
        Card(title: tr("الحباية", "Fruit"), trailing: "#\(fruit.n)") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SmallStat(label: tr("القطر", "Diameter"), value: String(format: "%.1f", fruit.d) + " " + tr("مم", "mm"))
                    if let g = fruit.g, g > 0 {
                        SmallStat(label: tr("الوزن", "Weight"), value: "≈ \(Int(g)) " + tr("جم", "g"))
                    }
                    SmallStat(label: tr("اللون", "Colour"), value: fruit.color)
                }
                if fruit.defects.isEmpty {
                    Label(tr("سليمة", "Clean"), systemImage: "checkmark.circle.fill").font(.subheadline).foregroundStyle(goodGreen)
                } else {
                    Label(fruit.defects.joined(separator: " · "), systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.medium)).foregroundStyle(defectRed)
                }
                if fruit.checked == true {
                    Label(tr("متصحّحة", "Corrected"), systemImage: "checkmark.seal.fill").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func load() async {
        guard let url = StatsAPI.photo(cid), let img = await ImageStore.shared.image(url, maxPixel: 4096), let cg = img.cgImage,
              let cx = fruit.cx, let cy = fruit.cy, let r = fruit.r else {
            await MainActor.run { failed = true }
            return
        }
        let W = CGFloat(cg.width), H = CGFloat(cg.height)
        let cut = Self.cutRect(cx: cx, cy: cy, r: r, width: W, height: H)
        let inter = cut.intersection(CGRect(x: 0, y: 0, width: W, height: H))
        guard !inter.isNull, let part = cg.cropping(to: inter) else {
            await MainActor.run { failed = true }
            return
        }
        // pad back to the full square, so the marks line up even at the photo edge
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        let out = UIGraphicsImageRenderer(size: cut.size, format: fmt).image { ctx in
            UIColor.black.setFill(); ctx.fill(CGRect(origin: .zero, size: cut.size))
            UIImage(cgImage: part).draw(in: CGRect(x: inter.minX - cut.minX, y: inter.minY - cut.minY, width: inter.width, height: inter.height))
        }
        await MainActor.run { animate { rect = cut; photo = CGSize(width: W, height: H); crop = out } }
    }
}
