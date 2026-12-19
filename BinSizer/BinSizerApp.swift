import SwiftUI
import UIKit

@main
struct BinSizerApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

let brandGreen = Color(red: 0.09, green: 0.30, blue: 0.20)
let brandOrange = Color(red: 0.93, green: 0.49, blue: 0.13)

struct ResultBox: Identifiable {
    let id = UUID()
    let result: AnalyzeResult
}

enum RangeState {
    case unknown, tooClose, tooFar, good

    init(cm: Double) {
        if cm <= 0 { self = .unknown }
        else if cm < 60 { self = .tooClose }
        else if cm > 100 { self = .tooFar }
        else { self = .good }
    }

    var color: Color {
        switch self {
        case .unknown: return Color.white.opacity(0.85)
        case .tooClose, .tooFar: return Color(red: 1.0, green: 0.78, blue: 0.25)
        case .good: return Color(red: 0.35, green: 0.85, blue: 0.50)
        }
    }

    var hint: String {
        switch self {
        case .unknown: return tr("وجّه الكاميرا على الصندوق", "Point the camera at the bin")
        case .tooClose: return tr("ارفع الموبايل لفوق شوية", "Move the phone a bit higher")
        case .tooFar: return tr("نزّل الموبايل لتحت شوية", "Move the phone a bit lower")
        case .good: return tr("المسافة مظبوطة", "Distance is good")
        }
    }
}

struct CornerBrackets: Shape {
    var length: CGFloat = 30
    func path(in r: CGRect) -> Path {
        var p = Path()
        let l = length
        p.move(to: CGPoint(x: r.minX, y: r.minY + l)); p.addLine(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.minX + l, y: r.minY))
        p.move(to: CGPoint(x: r.maxX - l, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY + l))
        p.move(to: CGPoint(x: r.maxX, y: r.maxY - l)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX - l, y: r.maxY))
        p.move(to: CGPoint(x: r.minX + l, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY - l))
        return p
    }
}

enum AppMode: String { case bin, live, calib }

struct ContentView: View {
    @StateObject private var ar = ARManager()
    @StateObject private var live = LiveDetector()
    @ObservedObject var lots: LotStore
    @ObservedObject private var queue = UploadQueue.shared
    @State private var sentFlash = false
    @State private var showLots = false
    @State private var mode: AppMode = .bin
    @AppStorage("host") private var host: String = ""
    @AppStorage("crop") private var crop: String = "برتقال"
    @State private var binName: String = ""
    @State private var busy = false
    @State private var visible = false
    @State private var resultBox: ResultBox? = nil
    @State private var errorText: String? = nil
    @State private var showSettings = false
    @FocusState private var binFocused: Bool

    private var range: RangeState { RangeState(cm: ar.distanceCM) }
    @AppStorage("autoShoot") private var autoShoot = false
    @AppStorage("liveSizeFactor") private var sizeFactor: Double = 1.0
    @StateObject private var quality = LiveQuality()
    @State private var calibrating = false
    // LiDAR calibration with the blue balls
    @StateObject private var balls = BallFinder()
    @AppStorage("ballMM") private var ballMM: Double = 75
    @AppStorage("calibRequest") private var calibRequest = false
    @State private var calibResult: CalibResult? = nil
    @State private var calibLiveRaw: Double? = nil
    @State private var calibBusy = false

    /// the Live Check reading of the fruit closest to the middle of the screen
    private var middleReading: Double {
        live.fruits.filter { $0.dmm > 0 }
            .min { hypot($0.rect.midX - 0.5, $0.rect.midY - 0.5) < hypot($1.rect.midX - 0.5, $1.rect.midY - 0.5) }?.dmm ?? 0
    }
    @State private var readySince: Date? = nil
    @State private var armed = true          // auto capture waits until the phone moves to the next bin

    /// The first thing that is not right yet, or nil when the photo will be good.
    private var problem: String? {
        if range != .good { return range.hint }
        if ar.tilted { return tr("خلّي الموبايل موازي للصندوق (بصّ لتحت عليه)", "Hold the phone flat above the bin") }
        if ar.dark { return tr("النور ضعيف، قرّب من مكان منوّر", "Too dark, move to better light") }
        if ar.moving { return tr("ثبّت الموبايل", "Hold the phone still") }
        return nil
    }
    private var guideColor: Color {
        if range == .unknown { return range.color }
        return problem == nil ? Color(red: 0.35, green: 0.85, blue: 0.50) : Color(red: 1.0, green: 0.78, blue: 0.25)
    }

    var body: some View {
        ZStack {
            if ar.supported {
                ARViewContainer(session: ar.session).ignoresSafeArea()
            } else {
                Color.black.ignoresSafeArea()
                VStack(spacing: 10) {
                    Image(systemName: "sensor.fill").font(.system(size: 34)).foregroundStyle(.white.opacity(0.6))
                    Text(tr("الجهاز ده مفيهوش حساس LiDAR", "This phone has no LiDAR sensor"))
                        .font(.headline).foregroundStyle(.white)
                    Text(tr("التطبيق محتاج iPhone Pro", "G-sort needs an iPhone Pro"))
                        .font(.subheadline).foregroundStyle(.white.opacity(0.6))
                }
            }

            if mode == .bin {
                CornerBrackets(length: 34)
                    .stroke(guideColor, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    .padding(.horizontal, 28)
                    .padding(.top, 130)
                    .padding(.bottom, 230)
                    .animation(.easeInOut(duration: 0.25), value: guideColor)
                    .allowsHitTesting(false)
            } else if mode == .live {
                LiveOverlay(fruits: live.fruits, crop: Crops.named(crop), quality: quality)
                    .ignoresSafeArea()
            } else {
                CalibOverlay(balls: balls.balls, factor: sizeFactor)
                    .ignoresSafeArea()
            }

            VStack(spacing: 0) {
                topBar
                Spacer()
                if mode == .bin { bottomBar } else if mode == .live { liveBar } else { calibBar }
            }

            if busy { busyOverlay }
            if sentFlash {
                Color.white.opacity(0.35).ignoresSafeArea().allowsHitTesting(false).transition(.opacity)
            }
        }
        .onAppear {
            visible = true
            ar.start()
            live.crop = Crops.named(crop)
            live.sizeFactor = sizeFactor
            let q = quality
            live.onResult = { pixel, fruits in q.tick(pixel: pixel, fruits: fruits) }
            if host.isEmpty { showSettings = true }
        }
        .onChange(of: mode) { _, m in
            if m == .live {
                let det = live
                ar.onFrame = { frame in det.process(frame) }
            } else if m == .calib {
                balls.reset()
                let bf = balls
                ar.onFrame = { frame in bf.process(frame) }
            } else {
                ar.onFrame = nil
                live.frozen = false
            }
        }
        .onChange(of: calibRequest) { _, v in if v { calibRequest = false; mode = .calib } }
        .onAppear { if calibRequest { calibRequest = false; mode = .calib } }
        .sheet(isPresented: Binding(get: { calibResult != nil }, set: { if !$0 { calibResult = nil } })) {
            if let r = calibResult {
                CalibResultView(result: r, liveRaw: calibLiveRaw, ballMM: ballMM, host: host, liveFactor: $sizeFactor) { calibResult = nil }
                    .appLanguage()
            }
        }
        .onChange(of: crop) { _, c in live.crop = Crops.named(c) }
        .onChange(of: sizeFactor) { _, f in live.sizeFactor = f }
        .sheet(isPresented: $calibrating) { SizeCalibrationView(reading: middleReading, factor: $sizeFactor) }
        .onReceive(Timer.publish(every: 0.3, on: .main, in: .common).autoconnect()) { _ in autoTick() }
        .onDisappear { visible = false; ar.pause() }
        .sheet(isPresented: $showSettings) {
            SettingsView(host: $host, crop: $crop, onCalibrate: { showSettings = false; mode = .calib })
                .appLanguage()
        }
        .fullScreenCover(item: $resultBox) { box in
            ResultView(result: box.result) { resultBox = nil }
                .appLanguage()
        }
        .sheet(isPresented: $showLots) {
            LotPickerView(store: lots, host: host)
                .appLanguage()
        }
        .alert(tr("تعذّر التحليل", "Analysis failed"), isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button(tr("حسناً", "OK"), role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private var topBar: some View {
        VStack(spacing: 10) {
            if mode == .calib {
                HStack {
                    Label(tr("معايرة الـ LiDAR", "LiDAR calibration"), systemImage: "scope")
                        .font(.headline).foregroundStyle(.white)
                    Spacer()
                    Button { mode = .bin } label: {
                        Text(tr("خروج", "Exit")).font(.subheadline.weight(.semibold)).foregroundStyle(.black)
                            .padding(.horizontal, 14).padding(.vertical, 7).background(Color.white, in: Capsule())
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
            Picker("", selection: $mode) {
                Text(tr("فحص صندوق", "Bin scan")).tag(AppMode.bin)
                Text("Live Check").tag(AppMode.live)
            }
            .pickerStyle(.segmented)
            .padding(3)
            .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .colorScheme(.dark)
            }

            HStack {
                HStack(spacing: 8) {
                    Circle().fill(range.color).frame(width: 8, height: 8)
                    Text(ar.distanceText)
                        .font(.system(.subheadline, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Color.black.opacity(0.45), in: Capsule())

                uploadPill

                Spacer()

                Button { autoShoot.toggle(); armed = true; readySince = nil } label: {
                    Text("AUTO")
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .foregroundStyle(autoShoot ? .black : .white)
                        .frame(width: 46, height: 30)
                        .background(autoShoot ? Color(red: 0.35, green: 0.85, blue: 0.50) : Color.black.opacity(0.45), in: Capsule())
                }
                .accessibilityLabel(tr("تصوير تلقائي", "Auto capture"))

                Button { showSettings = true } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(Color.black.opacity(0.45), in: Circle())
                }
                .accessibilityLabel(tr("الإعدادات", "Settings"))
            }
            Text(problem ?? (autoShoot ? tr("ثابت… هيصوّر لوحده", "Steady… capturing automatically") : tr("جاهز، صوّر", "Ready, take the photo")))
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white.opacity(0.9))
                .shadow(color: .black.opacity(0.5), radius: 3)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var lotButton: some View {
        Button { showLots = true } label: {
            HStack(spacing: 8) {
                Image(systemName: lots.current == nil ? "exclamationmark.circle.fill" : "leaf.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(lots.current == nil ? Color(red: 1.0, green: 0.78, blue: 0.25) : Color(red: 0.45, green: 0.85, blue: 0.55))
                if let l = lots.current {
                    Text(tr("لوت", "Lot") + " " + l.code)
                        .font(.subheadline.weight(.semibold))
                    if !l.farm.isEmpty {
                        Text("· " + l.farm)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                } else {
                    Text(tr("اختار اللوت قبل التصوير", "Choose a lot before scanning"))
                        .font(.subheadline.weight(.semibold))
                }
                Spacer()
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.6))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(Color.white.opacity(lots.current == nil ? 0.18 : 0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 18) {
            lotButton
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "shippingbox")
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.6))
                    TextField("", text: $binName, prompt: Text(tr("رقم الصندوق", "Bin number")).foregroundStyle(.white.opacity(0.45)))
                        .focused($binFocused)
                        .submitLabel(.done)
                        .foregroundStyle(.white)
                        .font(.body.weight(.medium))
                }
                .padding(.horizontal, 12)
                .frame(height: 42)
                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                cropMenu
            }

            Button(action: shoot) {
                ZStack {
                    Circle().stroke(Color.white, lineWidth: 4).frame(width: 78, height: 78)
                    Circle().fill(Color.white).frame(width: 64, height: 64)
                }
            }
            .buttonStyle(ShutterStyle())
            .disabled(!ar.supported)
            .opacity(ar.supported ? 1 : 0.4)
            .accessibilityLabel(tr("تصوير", "Capture"))
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background(Color.black.opacity(0.55).ignoresSafeArea(edges: .bottom))
    }

    private var cropMenu: some View {
        Menu {
            ForEach(Crops.all, id: \.name) { c in
                Button { crop = c.name } label: {
                    if c.name == crop { Label(c.display, systemImage: "checkmark") } else { Text(c.display) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(Crops.named(crop).display)
                    .font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 42)
            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private var liveBar: some View {
        VStack(spacing: 14) {
            HStack {
                Text("Live Check")
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
                cropMenu
            }
            if let err = live.modelError {
                Text(err)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                LiveStatsPanel(fruits: live.fruits, crop: Crops.named(crop), frozen: live.frozen, fps: live.fps,
                               quality: quality, sizeFactor: sizeFactor, onCalibrate: { calibrating = true }) {
                    live.frozen.toggle()
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background(Color.black.opacity(0.6).ignoresSafeArea(edges: .bottom))
    }

    private var calibBar: some View {
        VStack(spacing: 12) {
            Text(tr("حط الكورتين الزرقا فوق الحبات في الصندوق، وصوّر من نفس الارتفاع اللي بتصوّر منه عادي. لما يظهر حواليهم دواير صفرا، استنى ثانيتين وصوّر.",
                    "Put the two blue balls on top of the fruit in a bin and hold the phone as for a normal scan. When yellow circles show round them, wait two seconds and take the photo."))
                .font(.footnote).foregroundStyle(.white.opacity(0.85))
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                Text(tr("قطر الكورة", "Ball diameter")).foregroundStyle(.white)
                Spacer()
                Stepper(value: $ballMM, in: 20...150, step: 0.5) {
                    Text(verbatim: String(format: "%.1f", ballMM) + " " + tr("مم", "mm")).monospacedDigit().foregroundStyle(.white)
                }
                .fixedSize()
            }
            HStack {
                Text(tr("Live Check شايف:", "Live Check sees:")).foregroundStyle(.white.opacity(0.7))
                if let a = balls.average {
                    Text(verbatim: String(format: "%.1f", a * sizeFactor) + " " + tr("مم", "mm")).monospacedDigit().foregroundStyle(.yellow).bold()
                } else {
                    Text(tr("بيدوّر على الكور...", "looking for the balls…")).foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
            }
            .font(.subheadline)
            Button(action: calibShoot) {
                ZStack {
                    Circle().stroke(Color.yellow, lineWidth: 4).frame(width: 74, height: 74)
                    if calibBusy { ProgressView().tint(.white) } else { Circle().fill(Color.yellow).frame(width: 60, height: 60) }
                }
            }
            .buttonStyle(ShutterStyle())
            .disabled(calibBusy || !ar.supported)
            .accessibilityLabel(tr("صوّر للمعايرة", "Take the calibration photo"))
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background(Color.black.opacity(0.6).ignoresSafeArea(edges: .bottom))
    }

    private func calibShoot() {
        if host.isEmpty { showSettings = true; return }
        calibBusy = true
        calibLiveRaw = balls.average
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        ar.captureHighRes(bin: "calibration", crop: crop, extra: ["ball_mm": ballMM, "lang": AppPrefs.lang]) { packet in
            guard let packet else {
                calibBusy = false
                errorText = tr("الكاميرا لسه بتجهز. استنى ثانية وجرّب تاني.", "The camera is still starting. Wait a second and try again.")
                return
            }
            let h = host
            Task {
                let r = await CalibAPI.measure(packet, host: h)
                await MainActor.run {
                    calibBusy = false
                    calibResult = r ?? CalibResult(ok: false, message: tr("مقدرتش أوصل للكمبيوتر. اتأكد إن G-sort شغال على الكمبيوتر.", "Couldn't reach the PC. Make sure G-sort is running on it."),
                                                   balls: nil, ball_mm: nil, current: nil, factor: nil, now_mm: nil, after_mm: nil, warning: nil)
                }
            }
        }
    }

    private var busyOverlay: some View {
        ZStack {
            Color.black.opacity(0.4).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView().controlSize(.large).tint(.white)
                Text(tr("جاري التحليل", "Analyzing"))
                    .font(.headline).foregroundStyle(.white)
                Text(tr("الصورة بتتحلّل على الكمبيوتر", "The photo is being analyzed on the PC"))
                    .font(.footnote).foregroundStyle(.white.opacity(0.65))
            }
            .padding(.horizontal, 32).padding(.vertical, 26)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .transition(.opacity)
    }

    @ViewBuilder private var uploadPill: some View {
        if queue.pending > 0 || queue.lastError != nil {
            HStack(spacing: 6) {
                Image(systemName: queue.lastError != nil && !queue.sending ? "icloud.slash" : "arrow.up.circle")
                    .font(.system(size: 13, weight: .semibold))
                Text(queue.pending > 0 ? tr("\(queue.pending) بيترفعوا", "\(queue.pending) uploading") : tr("مستني الكمبيوتر", "Waiting for PC"))
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .monospacedDigit()
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Color.black.opacity(0.45), in: Capsule())
            .onTapGesture { queue.kick() }
        }
    }

    /// Auto capture: everything right for a second -> take the photo once, then wait for the next bin.
    private func autoTick() {
        guard autoShoot, mode == .bin, visible, lots.current != nil, !host.isEmpty else { readySince = nil; return }
        if problem != nil {
            readySince = nil
            if ar.moving || range != .good { armed = true }
            return
        }
        guard armed else { return }
        if readySince == nil { readySince = Date(); return }
        if Date().timeIntervalSince(readySince!) >= 1.0 {
            readySince = nil
            armed = false
            shoot()
        }
    }

    private func shoot() {
        if host.isEmpty { showSettings = true; return }
        guard let lot = lots.current else { showLots = true; return }
        binFocused = false
        let name = binName
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation(.easeOut(duration: 0.08)) { sentFlash = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            withAnimation(.easeIn(duration: 0.2)) { sentFlash = false }
        }
        ar.captureHighRes(bin: name, crop: crop,
                          extra: ["lot": lot.code, "farm": lot.farm, "lang": AppPrefs.lang]) { packet in
            guard let packet else {
                errorText = tr("الكاميرا لسه بتجهز. استنى ثانية وجرّب تاني.", "The camera is still starting. Wait a second and try again.")
                return
            }
            queue.add(packet)   // saved on the phone and sent in the background; scanning goes on
        }
        binName = ContentView.nextName(binName)
    }

    /// "صندوق 12" -> "صندوق 13"
    static func nextName(_ raw: String) -> String {
        // "صندوق ١٢" works too: Arabic digits are read as normal ones
        let map: [Character: Character] = ["٠": "0", "١": "1", "٢": "2", "٣": "3", "٤": "4", "٥": "5", "٦": "6", "٧": "7", "٨": "8", "٩": "9"]
        let s = String(raw.map { map[$0] ?? $0 })
        let digits = s.reversed().prefix { $0.isASCII && $0.isNumber }
        if digits.isEmpty { return raw }
        let numStr = String(digits.reversed())
        guard let n = Int(numStr) else { return s }
        return String(s.dropLast(numStr.count)) + String(n + 1)
    }
}

struct ShutterStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
