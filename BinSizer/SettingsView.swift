import SwiftUI

struct StatusLine: Identifiable {
    enum Kind { case ok, warn, fail }
    let id = UUID()
    let kind: Kind
    let text: String

    var color: Color {
        switch kind {
        case .ok: return DS.success
        case .warn: return DS.warning
        case .fail: return DS.danger
        }
    }
}

struct SettingsView: View {
    @Binding var host: String
    @Binding var crop: String
    var inTab: Bool = false
    var onCalibrate: (() -> Void)? = nil
    @AppStorage("liveSizeFactor") private var liveFactor: Double = 1.0
    @Environment(\.dismiss) private var dismiss
    @State private var lines: [StatusLine] = []
    @State private var testing = false
    @AppStorage("lang") private var lang: String = AppPrefs.lang
    @AppStorage("appearance") private var appearance: String = Appearance.system.rawValue
    @AppStorage("twoPhotos") private var twoPhotos = false
    @AppStorage("deviceAnalysis") private var deviceAnalysis = true
    @AppStorage("useLevel") private var useLevel = true
    @AppStorage("frameHints") private var frameHints = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text(tr("العنوان", "Address"))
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
                            Text(tr("اختبار الاتصال", "Test connection"))
                            Spacer()
                            if testing { ProgressView() }
                        }
                    }
                    .disabled(testing || host.isEmpty)

                    ForEach(lines) { line in
                        Label {
                            Text(line.text).font(.subheadline)
                        } icon: {
                            Image(systemName: line.kind == .ok ? "checkmark.circle.fill" : (line.kind == .warn ? "exclamationmark.triangle.fill" : "xmark.octagon.fill"))
                                .foregroundStyle(line.color)
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                } header: {
                    Text(tr("الكمبيوتر", "PC"))
                } footer: {
                    Text(tr("العنوان بيظهر في الصفحة الرئيسية في برنامج G-sort على الكمبيوتر. لازم الموبايل والكمبيوتر يكونوا على نفس الشبكة.", "The address is shown on the Home page of G-sort on the PC. The phone and the PC must be on the same network."))
                }

                Section {
                    Button {
                        if let onCalibrate { onCalibrate() }
                    } label: {
                        Label(tr("معايرة الـ LiDAR بالكور الزرقا", "Calibrate LiDAR with the blue balls"), systemImage: "scope")
                    }
                } header: {
                    Text(tr("المعايرة", "Calibration"))
                } footer: {
                    Text(tr("بتصوّر الكورتين اللي قطرهم معروف، والبرنامج بيظبط القياس لوحده للتصوير وللـ Live Check مع بعض.",
                            "Photograph the two balls of known size; the app corrects the sizes of bin photos and Live Check together."))
                }
                Section {
                    Stepper(value: $liveFactor, in: 0.6...1.5, step: 0.01) {
                        HStack {
                            Text(tr("تصحيح حجم Live Check", "Live Check size correction"))
                            Spacer()
                            Text(String(format: "× %.2f", liveFactor)).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text(tr("لو Live Check بيطلّع الأقطار أكبر أو أصغر من القدمة، عدّل المعامل هنا أو من زرار المسطرة جوه Live Check.",
                            "If Live Check reads diameters larger or smaller than a caliper, adjust the factor here or with the ruler button inside Live Check."))
                }
                Section {
                    Picker(tr("الصنف", "Crop"), selection: $crop) {
                        ForEach(Crops.all, id: \.name) { c in Text(c.display).tag(c.name) }
                    }
                    NavigationLink {
                        SizeTableView()
                    } label: {
                        Label(tr("جدول المقاسات (الوزن والـ Count)", "Size table (weight and count)"), systemImage: "tablecells")
                    }
                    Toggle(tr("ميزان مية (يستنى الموبايل يبقى مستوي)", "Spirit level (wait until the phone is flat)"), isOn: $useLevel)
                    Toggle(tr("إرشاد مكان الصندوق في الإطار", "Guide the bin into the frame"), isOn: $frameHints)
                    Toggle(tr("صورتين لكل صندوق (هز الصندوق بينهم)", "Two photos per bin (shake the bin between them)"), isOn: $twoPhotos)
                    Toggle(tr("تحليل على الموبايل كمان", "Also analyse on the phone"), isOn: $deviceAnalysis)
                        .disabled(!DeviceAnalyzer.available)
                } header: {
                    Text(tr("التصوير", "Scanning"))
                } footer: {
                    Text(DeviceAnalyzer.available
                         ? tr("الصورة التانية بتزوّد عدد الحبات المقاسة وبتبيّن اللي كان تحت، والاتنين بيتحسبوا صندوق واحد. التحليل على الموبايل بيدّي نتيجة مبدئية في ثواني حتى من غير كمبيوتر، والكمبيوتر بيدّي النهائية.",
                              "The second photo measures more fruit and shows what was underneath; both count as one bin. Phone analysis gives a first result in seconds even without the PC; the PC gives the final one.")
                         : tr("الصورة التانية بتزوّد عدد الحبات المقاسة وبتبيّن اللي كان تحت، والاتنين بيتحسبوا صندوق واحد. موديلات التحليل على الموبايل مش في النسخة دي من التطبيق.",
                              "The second photo measures more fruit and shows what was underneath; both count as one bin. The phone analysis models are not in this version of the app."))
                }

                Section {
                    Picker(tr("اللغة", "Language"), selection: $lang) {
                        Text("العربية").tag("ar")
                        Text("English").tag("en")
                    }
                    Picker(tr("المظهر", "Appearance"), selection: $appearance) {
                        ForEach(Appearance.allCases, id: \.rawValue) { a in Text(a.title).tag(a.rawValue) }
                    }
                } header: {
                    Text(tr("عام", "General"))
                }

                Section {
                    HStack {
                        Text(tr("الإصدار", "Version"))
                        Spacer()
                        Text(appVersion).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            .navigationTitle(tr("الإعدادات", "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !inTab {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(tr("تم", "Done")) { dismiss() }.fontWeight(.semibold)
                    }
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
                out.append(p.ok ? StatusLine(kind: .ok, text: tr("متصل بالكمبيوتر", "Connected to the PC"))
                                : StatusLine(kind: .warn, text: tr("الكمبيوتر رد، بس فيه مشكلة", "The PC answered, but reported a problem")))
                out.append(p.ai == true ? StatusLine(kind: .ok, text: tr("موديل الذكاء الاصطناعي شغال", "AI model is running"))
                                        : StatusLine(kind: .warn, text: tr("الموديل مش متحمّل، شغال بالطريقة التقليدية", "AI model not loaded, using the classic method")))
                if p.defect_model == true {
                    out.append(StatusLine(kind: .ok, text: tr("موديل العيوب شغال", "Defect model is running")))
                }
            } catch {
                out.append(StatusLine(kind: .fail, text: tr("مش قادر يوصل. اتأكد إن G-sort شغال على الكمبيوتر والعنوان صح.", "Can't connect. Make sure G-sort is running on the PC and the address is right.")))
            }
            await MainActor.run {
                if out.contains(where: { $0.kind == .fail }) { Haptics.error() } else { Haptics.success() }
                animate { lines = out }
                testing = false
            }
        }
    }
}
