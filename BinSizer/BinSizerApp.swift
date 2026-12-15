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

let brandGreen = Color(red: 0.12, green: 0.36, blue: 0.23)
let brandOrange = Color(red: 1.0, green: 0.48, blue: 0.10)

struct ResultBox: Identifiable {
    let id = UUID()
    let result: AnalyzeResult
}

struct ContentView: View {
    @StateObject private var ar = ARManager()
    @AppStorage("host") private var host: String = ""
    @AppStorage("crop") private var crop: String = "برتقال"
    @State private var binName: String = ""
    @State private var busy = false
    @State private var resultBox: ResultBox? = nil
    @State private var errorText: String? = nil
    @State private var showSettings = false

    var body: some View {
        ZStack {
            if ar.supported {
                ARViewContainer(session: ar.session).ignoresSafeArea()
            } else {
                Color.black.ignoresSafeArea()
                Text("الموبايل ده مفيهوش LiDAR.\nالتطبيق محتاج آيفون Pro.")
                    .foregroundColor(.white).multilineTextAlignment(.center).padding()
            }

            // aiming frame
            RoundedRectangle(cornerRadius: 18)
                .stroke(Color.white.opacity(0.7), style: StrokeStyle(lineWidth: 2, dash: [10, 8]))
                .padding(.horizontal, 24)
                .padding(.vertical, 150)
                .allowsHitTesting(false)

            VStack(spacing: 12) {
                HStack {
                    Label(ar.distanceText, systemImage: "ruler")
                        .font(.headline)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                    Spacer()
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.title2)
                            .padding(10)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .foregroundColor(.primary)
                }
                .padding(.horizontal)
                Text("صوّر من فوق الصندوق على بُعد 60 لـ 100 سم")
                    .font(.footnote)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())

                Spacer()

                VStack(spacing: 12) {
                    HStack {
                        TextField("اسم أو رقم الصندوق", text: $binName)
                            .textFieldStyle(.roundedBorder)
                        Text(crop.isEmpty ? "المحصول؟" : crop)
                            .font(.subheadline)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(brandGreen.opacity(0.85), in: Capsule())
                            .foregroundColor(.white)
                    }
                    Button(action: shoot) {
                        ZStack {
                            Circle().fill(brandOrange).frame(width: 82, height: 82)
                            Circle().stroke(Color.white, lineWidth: 4).frame(width: 94, height: 94)
                            Image(systemName: "camera.fill").font(.title).foregroundColor(.black)
                        }
                    }
                    .disabled(busy || !ar.supported)
                }
                .padding()
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
                .padding(.horizontal)
                .padding(.bottom, 8)
            }

            if busy {
                Color.black.opacity(0.45).ignoresSafeArea()
                VStack(spacing: 14) {
                    ProgressView().scaleEffect(1.6).tint(.white)
                    Text("بيحلّل على الكمبيوتر…").foregroundColor(.white).font(.headline)
                }
            }
        }
        .onAppear {
            ar.start()
            if host.isEmpty { showSettings = true }
        }
        .onDisappear { ar.pause() }
        .sheet(isPresented: $showSettings) {
            SettingsView(host: $host, crop: $crop)
                .environment(\.layoutDirection, .rightToLeft)
        }
        .fullScreenCover(item: $resultBox) { box in
            ResultView(result: box.result) { resultBox = nil }
                .environment(\.layoutDirection, .rightToLeft)
        }
        .alert("مشكلة", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("تمام", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private func shoot() {
        if busy { return }
        if host.isEmpty { showSettings = true; return }
        guard let packet = ar.capture(bin: binName, crop: crop) else {
            errorText = "الكاميرا لسه مجهزتش، استنى ثانية وجرّب تاني."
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
                        errorText = r.message ?? "حصلت مشكلة في التحليل."
                    }
                }
            } catch {
                await MainActor.run {
                    busy = false
                    errorText = "مش قادر أوصل للكمبيوتر. اتأكد إن run.bat شغال وإن الموبايل والكمبيوتر على نفس الشبكة.\n\n" + error.localizedDescription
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
