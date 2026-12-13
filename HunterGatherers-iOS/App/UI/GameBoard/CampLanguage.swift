import Foundation

enum CampLanguage {
    static func text(_ locale: Locale, _ english: String, _ russian: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? russian : english
    }
}
