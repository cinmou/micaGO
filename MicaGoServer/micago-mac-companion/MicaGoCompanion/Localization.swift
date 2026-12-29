import Foundation

enum L10n {
    static let languageKey = "appLanguage"
    static let supportedLanguages = ["system", "en", "zh-Hans", "zh-Hant"]

    static var languageIdentifier: String {
        languageIdentifier(for: UserDefaults.standard.string(forKey: languageKey) ?? "system")
    }

    static func languageIdentifier(for choice: String, preferredLanguage: String = Locale.preferredLanguages.first ?? "en") -> String {
        let requested = supportedLanguages.contains(choice) && choice != "system"
            ? choice : preferredLanguage
        let language = requested.lowercased()
        if language.hasPrefix("zh-hant") || language.hasPrefix("zh-tw") || language.hasPrefix("zh-hk") || language.hasPrefix("zh-mo") {
            return "zh-Hant"
        }
        return language.hasPrefix("zh") ? "zh-Hans" : "en"
    }

    static var locale: Locale { Locale(identifier: languageIdentifier) }

    private static func bundle(for lang: String) -> Bundle? {
        Bundle.main.path(forResource: lang, ofType: "lproj").flatMap(Bundle.init(path:))
    }

    static func localized(_ key: String.LocalizationValue) -> String {
        // Select the catalog's language bundle explicitly. Locale also controls
        // formatting; it does not replace Bundle's preferred-language lookup.
        let target = bundle(for: languageIdentifier) ?? Bundle.main
        return String(localized: key, bundle: target, locale: locale)
    }

    static func tr(_ key: String) -> String {
        let lang = languageIdentifier
        let sentinel = "\u{0}"
        if let target = bundle(for: lang) {
            let value = target.localizedString(forKey: key, value: sentinel, table: nil)
            if value != sentinel { return value }
        }
        if lang != "en", let enBundle = bundle(for: "en") {
            let value = enBundle.localizedString(forKey: key, value: sentinel, table: nil)
            if value != sentinel { return value }
        }
        return Bundle.main.localizedString(forKey: key, value: key, table: nil)
    }
}
