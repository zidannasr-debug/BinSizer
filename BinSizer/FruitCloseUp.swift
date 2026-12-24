import SwiftUI

/// The fruits of a bin one by one: a square cut of the bin photo around each, its outline and the line its size was
/// measured on, and its figures. Swipe left / right to go to the next fruit. From here a fruit can be corrected or a
/// defect drawn on it.
struct FruitCloseUp: View {
    let cid: String
    let fruits: [FruitRow]
    var start: Int = 0
    var correct: (FruitRow) -> Void
    var mark: (FruitRow) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var sel = 0
    @State private var photo: CGImage? = nil
    @State private var failed = false
    @State private var showMarks = true

    init(cid: String, fruits: [FruitRow], start: Int = 0, correct: @escaping (FruitRow) -> Void, mark: @escaping (FruitRow) -> Void) {
        self.cid = cid
        self.fruits = fruits
        self.start = start
        self.correct = correct
        self.mark = mark
        _sel = State(initialValue: Self.clamp(start, count: fruits.count))
    }

    /// Keeps a page number inside the list.
    static func clamp(_ i: Int, count: Int) -> Int { count <= 0 ? 0 : min(max(i, 0), count - 1) }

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

    /// The fruit's square cut, padded with black where it runs off the photo (so the marks still line up).
    static func cutImage(_ cg: CGImage, fruit: FruitRow) -> (UIImage, CGRect)? {
        guard let cx = fruit.cx, let cy = fruit.cy, let r = fruit.r else { return nil }
        let W = CGFloat(cg.width), H = CGFloat(cg.height)
        let cut = cutRect(cx: cx, cy: cy, r: r, width: W, height: H)
        let inter = cut.intersection(CGRect(x: 0, y: 0, width: W, height: H))
        guard !inter.isNull, let part = cg.cropping(to: inter) else { return nil }
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        let out = UIGraphicsImageRenderer(size: cut.size, format: fmt).image { ctx in
            UIColor.black.setFill(); ctx.fill(CGRect(origin: .zero, size: cut.size))
            UIImage(cgImage: part).draw(in: CGRect(x: inter.minX - cut.minX, y: inter.minY - cut.minY, width: inter.width, height: inter.height))
        }
        return (out, cut)
    }

    var body: some View {
        NavigationStack {
            Group {
                if fruits.isEmpty {
                    StateView(icon: "circle.dashed", title: tr("مفيش حبات", "No fruits"))
                } else {
                    TabView(selection: $sel) {
                        ForEach(Array(fruits.enumerated()), id: \.offset) { i, f in
                            FruitPage(fruit: f, photo: photo, failed: failed, showMarks: $showMarks,
                                      correct: { leave { correct(f) } }, mark: { leave { mark(f) } })
                                .tag(i)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .accessibilityIdentifier("closeup.pager")
                }
            }
            .background(DS.canvas)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("قفل", "Close")) { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { step(-1) } label: { Image(systemName: "chevron.backward") }
                        .disabled(sel <= 0)
                        .accessibilityLabel(tr("الحباية اللي قبلها", "Previous fruit"))
                    Button { step(1) } label: { Image(systemName: "chevron.forward") }
                        .disabled(sel >= fruits.count - 1)
                        .accessibilityLabel(tr("الحباية اللي بعدها", "Next fruit"))
                }
            }
            .onChange(of: sel) { _, _ in Haptics.select() }
            .task { await load() }
        }
    }

    private var title: String {
        guard !fruits.isEmpty else { return "" }
        let n = fruits[Self.clamp(sel, count: fruits.count)].n
        let all = fruits.count
        return tr("الحباية \(n) من \(all)", "Fruit \(n) of \(all)")
    }

    private func step(_ k: Int) {
        animate(DS.quick) { sel = Self.clamp(sel + k, count: fruits.count) }
    }

    private func leave(_ then: @escaping () -> Void) {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { then() }
    }

    private func load() async {
        guard let url = StatsAPI.photo(cid), let img = await ImageStore.shared.image(url, maxPixel: 4096), let cg = img.cgImage else {
            await MainActor.run { failed = true }
            return
        }
        await MainActor.run { photo = cg }
    }
}

/// One fruit: its picture with the marks, its figures and the two actions.
private struct FruitPage: View {
    let fruit: FruitRow
    let photo: CGImage?
    let failed: Bool
    @Binding var showMarks: Bool
    var correct: () -> Void
    var mark: () -> Void
    @State private var crop: UIImage? = nil
    @State private var rect: CGRect = .zero
    @State private var size: CGSize = .zero

    var body: some View {
        ScrollView {
            VStack(spacing: DS.gap) {
                picture
                figures
                HStack(spacing: 10) {
                    Button(action: correct) {
                        Label(tr("صحّح التقييم", "Fix the result"), systemImage: "checkmark.seal")
                            .frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(DS.green, in: RoundedRectangle(cornerRadius: DS.radius, style: .continuous))
                            .foregroundStyle(.white).font(.subheadline.weight(.semibold))
                    }
                    Button(action: mark) {
                        Label(tr("علّم عيب", "Mark defect"), systemImage: "pencil.tip.crop.circle")
                            .frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: DS.radius, style: .continuous))
                            .font(.subheadline.weight(.semibold))
                    }
                }
                .buttonStyle(PressableStyle(scale: 0.97))
                .accessibilityIdentifier("closeup.actions")
                if let crop {
                    ShareLink(item: Image(uiImage: crop),
                              preview: SharePreview(tr("الحباية \(fruit.n)", "Fruit \(fruit.n)"), image: Image(uiImage: crop))) {
                        Label(tr("شارك صورة الحباية", "Share this fruit"), systemImage: "square.and.arrow.up").font(.subheadline)
                    }
                }
                Text(tr("اسحب يمين وشمال تتنقل بين الحبات", "Swipe left or right to move between fruits"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .padding(DS.pad)
        }
        .onAppear(perform: cut)
        .onChange(of: photo == nil) { _, _ in cut() }
    }

    private func cut() {
        guard crop == nil, let photo, let made = FruitCloseUp.cutImage(photo, fruit: fruit) else { return }
        rect = made.1
        size = CGSize(width: photo.width, height: photo.height)
        crop = made.0
    }

    private func path(_ pts: [[Double]], side: CGFloat) -> Path {
        Path { p in
            let v = pts.map { FruitCloseUp.toView($0, cut: rect, photo: size, side: side) }
            guard let f = v.first else { return }
            p.move(to: f); v.dropFirst().forEach { p.addLine(to: $0) }; p.closeSubpath()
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
                            path(pl, side: side).stroke(Color(hex: fruit.size_color ?? "#1f8a4c"), lineWidth: 2.5)
                        }
                        if let ln = fruit.line, ln.count == 4 {
                            Path { p in
                                p.move(to: FruitCloseUp.toView([ln[0], ln[1]], cut: rect, photo: size, side: side))
                                p.addLine(to: FruitCloseUp.toView([ln[2], ln[3]], cut: rect, photo: size, side: side))
                            }
                            .stroke(.white, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        }
                        ForEach(fruit.shapes ?? [], id: \.self) { s in
                            path(s.poly, side: side).fill(Color(hex: s.color).opacity(0.3))
                            path(s.poly, side: side).stroke(Color(hex: s.color), lineWidth: 1.8)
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
}
