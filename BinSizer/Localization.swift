import SwiftUI
import UIKit

/// App language and look. Saved on the phone.
enum AppPrefs {
    static var lang: String {
        if let v = UserDefaults.standard.string(forKey: "lang") { return v }
        let sys = Locale.preferredLanguages.first ?? "ar"
        return sys.hasPrefix("ar") ? "ar" : "en"
    }
    static var isArabic: Bool { lang == "ar" }
}

/// Pick the text for the current language.
func tr(_ ar: String, _ en: String) -> String { AppPrefs.isArabic ? ar : en }

enum Appearance: String, CaseIterable {
    case system, light, dark
    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
    var title: String {
        switch self {
        case .system: return tr("زي الموبايل", "Same as phone")
        case .light: return tr("فاتح", "Light")
        case .dark: return tr("غامق", "Dark")
        }
    }
}

/// Wraps the whole app: language direction, light/dark, and the opening animation.
struct RootView: View {
    @AppStorage("lang") private var lang: String = AppPrefs.lang
    @AppStorage("appearance") private var appearance: String = Appearance.system.rawValue
    @State private var showSplash = true

    var body: some View {
        ZStack {
            MainTabs()
                .id(lang)   // rebuild every screen when the language changes
            if showSplash {
                SplashView()
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .environment(\.layoutDirection, lang == "ar" ? .rightToLeft : .leftToRight)
        .environment(\.locale, Locale(identifier: lang == "ar" ? "ar" : "en"))
        .preferredColorScheme((Appearance(rawValue: appearance) ?? .system).scheme)
        .onAppear {
            // short, and shorter still with Reduce Motion: the splash should never hold the user up
            let wait = UIAccessibility.isReduceMotionEnabled ? 0.5 : 1.1
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                animate(.easeInOut(duration: 0.4)) { showSplash = false }
            }
        }
    }
}

/// G-sort logo in the middle with a short, quiet animation.
struct SplashView: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var appear = false
    @State private var ring = false
    @State private var title = false

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: 22) {
                ZStack {
                    Circle()
                        .stroke(brandGreen.opacity(ring ? 0 : 0.35), lineWidth: 2)
                        .frame(width: 170, height: 170)
                        .scaleEffect(ring ? 1.35 : 0.9)
                    Image("Logo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 136, height: 136)
                        .scaleEffect(appear ? 1 : 0.82)
                        .opacity(appear ? 1 : 0)
                        .rotationEffect(.degrees(appear ? 0 : -12))
                }
                Text("G-sort")
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .opacity(title ? 1 : 0)
                    .offset(y: title ? 0 : 8)
            }
        }
        .onAppear {
            if reduce { appear = true; title = true; return }
            withAnimation(.spring(response: 0.55, dampingFraction: 0.72)) { appear = true }
            withAnimation(.easeOut(duration: 1.0).delay(0.15)) { ring = true }
            withAnimation(.easeOut(duration: 0.45).delay(0.3)) { title = true }
        }
        .accessibilityHidden(true)
    }
}


enum AppTab: Hashable { case stats, scan, reports, settings }

/// The app opens on Statistics; the camera only runs on the Scan tab.
struct MainTabs: View {
    @StateObject private var lots = LotStore()
    @ObservedObject private var queue = UploadQueue.shared
    @AppStorage("host") private var host: String = ""
    @AppStorage("crop") private var crop: String = "برتقال"
    @State private var tab: AppTab = .stats
    @AppStorage("calibRequest") private var calibRequest = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TabView(selection: $tab) {
            StatsView(lots: lots) { tab = .settings }
                .tabItem { Label(tr("الإحصائيات", "Statistics"), systemImage: "chart.bar.xaxis") }
                .tag(AppTab.stats)
            ContentView(lots: lots)
                .tabItem { Label(tr("التصوير", "Scan"), systemImage: "camera.viewfinder") }
                .tag(AppTab.scan)
                .toolbarBackground(.visible, for: .tabBar)
                .toolbarBackground(Color.black, for: .tabBar)
                .toolbarColorScheme(.dark, for: .tabBar)
            ReportsView()
                .tabItem { Label(tr("التقارير", "Reports"), systemImage: "doc.text.magnifyingglass") }
                .tag(AppTab.reports)
            SettingsView(host: $host, crop: $crop, inTab: true, onCalibrate: { calibRequest = true; tab = .scan })
                .tabItem { Label(tr("الإعدادات", "Settings"), systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        .tint(brandGreen)
        .task {
            // UI tests run without the system permission alert in the way
            if !ProcessInfo.processInfo.arguments.contains("-uitest") { UploadQueue.askPermission() }
        }
        .task(id: host) {
            await lots.sync(host: host)
            queue.kick()
        }
        .onChange(of: phase) { _, p in if p == .active { queue.kick() } }
    }
}


extension View {
    /// direction and number style of the chosen app language (sheets need it set again)
    func appLanguage() -> some View {
        self.environment(\.layoutDirection, AppPrefs.isArabic ? .rightToLeft : .leftToRight)
            .environment(\.locale, Locale(identifier: AppPrefs.isArabic ? "ar" : "en"))
    }
}
