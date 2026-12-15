import SwiftUI

struct StatusLine: Identifiable {
    enum Kind { case ok, warn, fail }
    let id = UUID()
    let kind: Kind
    let text: String

    var color: Color {
        switch kind {
        case .ok: return Color(red: 0.20, green: 0.65, blue: 0.35)
        case .warn: return Color(red: 0.90, green: 0.60, blue: 0.10)
        case .fail: return Color(red: 0.85, green: 0.25, blue: 0.20)
        }
    }
}

struct SettingsView: View {
    @Binding var host: String
    @Binding var crop: String
    @Environment(\.dismiss) private var dismiss
    @State private var lines: [StatusLine] = []
    @State private var testing = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("العنوان")
                        Spacer(minLength: 16)
                        TextField("192.168.1.20", text: $host)
                            .keyboardType(.numbersAndPunctuation)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .environment(\.layoutDirection, .leftToRight)
                    }

                    Button {
                        test()
                    } label: {
                        HStack {
                            Text("اختبار الاتصال")
                            Spacer()
                            if testing { ProgressView() }
                        }
                    }
                    .disabled(testing || host.isEmpty)

                    ForEach(lines) { line in
                        HStack(spacing: 10) {
                            Circle().fill(line.color).frame(width: 8, height: 8)
                            Text(line.text).font(.subheadline)
                        }
                    }
                } header: {
                    Text("الكمبيوتر")
                } footer: {
                    Text("العنوان بيظهر في شاشة run.bat على الكمبيوتر. لازم الموبايل والكمبيوتر يكونوا على نفس شبكة الـ Wi-Fi.")
                }

                Section {
                    HStack {
                        Text("المحصول")
                        Spacer(minLength: 16)
                        TextField("برتقال", text: $crop)
                            .multilineTextAlignment(.trailing)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("التصوير")
                }

                Section {
                    HStack {
                        Text("الإصدار")
                        Spacer()
                        Text(appVersion).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            .navigationTitle("الإعدادات")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("تم") { dismiss() }.fontWeight(.semibold)
                }
            }
        }
    }

    private var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0"
    }

    private func test() {
        testing = true
        lines = []
        let h = host
        Task {
            var out: [StatusLine] = []
            do {
                let p = try await API.ping(host: h)
                out.append(p.ok ? StatusLine(kind: .ok, text: "متصل بالكمبيوتر")
                                : StatusLine(kind: .warn, text: "الكمبيوتر رد، بس فيه مشكلة"))
                out.append(p.ai == true ? StatusLine(kind: .ok, text: "موديل الذكاء الاصطناعي شغال")
                                        : StatusLine(kind: .warn, text: "الموديل مش متحمّل، شغال بالطريقة التقليدية"))
                if p.defect_model == true {
                    out.append(StatusLine(kind: .ok, text: "موديل العيوب شغال"))
                }
            } catch {
                out.append(StatusLine(kind: .fail, text: "مش قادر يوصل. اتأكد إن run.bat شغال والعنوان صح."))
            }
            await MainActor.run {
                lines = out
                testing = false
            }
        }
    }
}
