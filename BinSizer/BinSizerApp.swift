import SwiftUI
import UIKit

@main
struct BinSizerApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(\.layoutDirection, .rightToLeft)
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
        case .unknown: return "وجّه الكاميرا على الصندوق"
        case .tooClose: return "ارفع الموبايل لفوق شوية"
        case .tooFar: return "نزّل الموبايل لتحت شوية"
        case .good: return "المسافة مظبوطة"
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

enum AppMode: String { case bin, live }

struct ContentView: View {
    @StateObject private var ar = ARManager()
    @StateObject private var live = LiveDetector()
    @State private var mode: AppMode = .bin
    @AppStorage("host") private var host: String = ""
    @AppStorage("crop") private var crop: String = "برتقال"
    @State private var binName: String = ""
    @State private var busy = false
    @State private var resultBox: ResultBox? = nil
    @State private var errorText: String? = nil
    @State private var showSettings = false
    @FocusState private var binFocused: Bool

    private var range: RangeState { RangeState(cm: ar.distanceCM) }

    var body: some View {
        ZStack {
            if ar.supported {
                ARViewContainer(session: ar.session).ignoresSafeArea()
            } else {
                Color.black.ignoresSafeArea()
                VStack(spacing: 10) {
                    Image(systemName: "sensor.fill").font(.system(size: 34)).foregroundStyle(.white.opacity(0.6))
                    Text("الجهاز ده مفيهوش حساس LiDAR")
                        .font(.headline).foregroundStyle(.white)
                    Text("التطبيق محتاج iPhone Pro")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.6))
                }
            }

            if mode == .bin {
                CornerBrackets(length: 34)
                    .stroke(range.color, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    .padding(.horizontal, 28)
                    .padding(.top, 130)
                    .padding(.bottom, 230)
                    .animation(.easeInOut(duration: 0.25), value: range.color)
                    .allowsHitTesting(false)
            } else {
                LiveOverlay(fruits: live.fruits, crop: Crops.named(crop))
                    .ignoresSafeArea()
            }

            VStack(spacing: 0) {
                topBar
                Spacer()
                if mode == .bin { bottomBar } else { liveBar }
            }

            if busy { busyOverlay }
        }
        .onAppear {
            ar.start()
            live.crop = Crops.named(crop)
            if host.isEmpty { showSettings = true }
        }
        .onChange(of: mode) { _, m in
            if m == .live {
                let det = live
                ar.onFrame = { frame in det.process(frame) }
            } else {
                ar.onFrame = nil
                live.frozen = false
            }
        }
        .onChange(of: crop) { _, c in live.crop = Crops.named(c) }
        .onDisappear { ar.pause() }
        .sheet(isPresented: $showSettings) {
            SettingsView(host: $host, crop: $crop)
                .environment(\.layoutDirection, .rightToLeft)
        }
        .fullScreenCover(item: $resultBox) { box in
            ResultView(result: box.result) { resultBox = nil }
                .environment(\.layoutDirection, .rightToLeft)
        }
        .alert("تعذّر التحليل", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("حسناً", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private var topBar: some View {
        VStack(spacing: 10) {
            Picker("", selection: $mode) {
                Text("فحص صندوق").tag(AppMode.bin)
                Text("Live Check").tag(AppMode.live)
            }
            .pickerStyle(.segmented)
            .padding(3)
            .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .colorScheme(.dark)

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

                Spacer()

                Button { showSettings = true } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(Color.black.opacity(0.45), in: Circle())
                }
                .accessibilityLabel("الإعدادات")
            }
            Text(range.hint)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white.opacity(0.9))
                .shadow(color: .black.opacity(0.5), radius: 3)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var bottomBar: some View {
        VStack(spacing: 18) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "shippingbox")
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.6))
                    TextField("", text: $binName, prompt: Text("رقم الصندوق").foregroundStyle(.white.opacity(0.45)))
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
            .disabled(busy || !ar.supported)
            .opacity(ar.supported ? 1 : 0.4)
            .accessibilityLabel("تصوير")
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
                    if c.name == crop { Label(c.name, systemImage: "checkmark") } else { Text(c.name) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(Crops.named(crop).name)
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
                LiveStatsPanel(fruits: live.fruits, crop: Crops.named(crop), frozen: live.frozen, fps: live.fps) {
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

    private var busyOverlay: some View {
        ZStack {
            Color.black.opacity(0.4).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView().controlSize(.large).tint(.white)
                Text("جاري التحليل")
                    .font(.headline).foregroundStyle(.white)
                Text("الصورة بتتحلّل على الكمبيوتر")
                    .font(.footnote).foregroundStyle(.white.opacity(0.65))
            }
            .padding(.horizontal, 32).padding(.vertical, 26)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .transition(.opacity)
    }

    private func shoot() {
        if busy { return }
        if host.isEmpty { showSettings = true; return }
        binFocused = false
        guard let packet = ar.capture(bin: binName, crop: crop) else {
            errorText = "الكاميرا لسه بتجهز. استنى ثانية وجرّب تاني."
            return
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        busy = true
        let h = host
        Task {
            do {
                let r = try await API.analyze(host: h, packet: packet)
                await MainActor.run {
                    busy = false
                    if r.ok {
                        resultBox = ResultBox(result: r)
                        binName = ContentView.nextName(binName)
                    } else {
                        errorText = r.message ?? "الكمبيوتر رجّع خطأ أثناء التحليل."
                    }
                }
            } catch {
                await MainActor.run {
                    busy = false
                    errorText = "مش قادر يوصل للكمبيوتر. اتأكد إن run.bat شغال وإن الموبايل والكمبيوتر على نفس الشبكة."
                }
            }
        }
    }

    /// "صندوق 12" -> "صندوق 13"
    static func nextName(_ s: String) -> String {
        let digits = s.reversed().prefix { $0.isASCII && $0.isNumber }
        if digits.isEmpty { return s }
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
