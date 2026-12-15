import SwiftUI

struct SettingsView: View {
    @Binding var host: String
    @Binding var crop: String
    @Environment(\.dismiss) private var dismiss
    @State private var status: String = ""
    @State private var testing = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("مثلاً 192.168.1.20", text: $host)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .environment(\.layoutDirection, .leftToRight)
                    Button(testing ? "بيجرّب…" : "اختبر الاتصال") { test() }
                        .disabled(testing || host.isEmpty)
                    if !status.isEmpty {
                        Text(status).font(.footnote)
                    }
                } header: {
                    Text("عنوان الكمبيوتر")
                } footer: {
                    Text("العنوان بيظهر في الشاشة السودا بتاعة run.bat على الكمبيوتر. الموبايل والكمبيوتر لازم يكونوا على نفس الشبكة.")
                }

                Section {
                    TextField("مثلاً برتقال", text: $crop)
                } header: {
                    Text("المحصول")
                }
            }
            .navigationTitle("الإعدادات")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("تم") { dismiss() }
                }
            }
        }
    }

    private func test() {
        testing = true
        status = ""
        let h = host
        Task {
            var s = ""
            do {
                let p = try await API.ping(host: h)
                s = p.ok ? "✓ متصل بالكمبيوتر" : "الكمبيوتر رد بس فيه مشكلة"
                if p.ai == true { s += "\n✓ موديل الذكاء الاصطناعي شغال" } else { s += "\n⚠ شغال بالطريقة التقليدية (الموديل مش متحمّل)" }
                if p.defect_model == true { s += "\n✓ موديل العيوب شغال" }
            } catch {
                s = "✗ مش قادر أوصل. اتأكد إن run.bat شغال والعنوان صح.\n" + error.localizedDescription
            }
            await MainActor.run {
                status = s
                testing = false
            }
        }
    }
}
