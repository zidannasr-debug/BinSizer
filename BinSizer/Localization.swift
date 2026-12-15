import SwiftUI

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
            ContentView()
                .id(lang)   // rebuild every screen when the language changes
            if showSplash {
                SplashView()
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .environment(\.layoutDirection, lang == "ar" ? .rightToLeft : .leftToRight)
        .preferredColorScheme((Appearance(rawValue: appearance) ?? .system).scheme)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.7) {
                withAnimation(.easeInOut(duration: 0.45)) { showSplash = false }
            }
        }
    }
}

/// G-sort logo in the middle with a short, quiet animation.
struct SplashView: View {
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
            withAnimation(.spring(response: 0.6, dampingFraction: 0.72)) { appear = true }
            withAnimation(.easeOut(duration: 1.2).delay(0.25)) { ring = true }
            withAnimation(.easeOut(duration: 0.5).delay(0.45)) { title = true }
        }
    }
}
