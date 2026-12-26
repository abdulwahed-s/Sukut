import Foundation

/// The language iOS chose for Sukut: Arabic, or English for every other language.
let arabic = Bundle.main.preferredLocalizations.first?.hasPrefix("ar") ?? false

/// Dates, lengths and counts follow the phone's own number style, in the language Sukut is shown in.
let shownLocale: Locale = Locale.current.language.languageCode?.identifier == (arabic ? "ar" : "en") ? .current : Locale(identifier: arabic ? "ar" : "en")

/// Every visible or spoken text is written once in each language, side by side.
func L(_ english: String, _ arabicText: String) -> String { arabic ? arabicText : english }

/// Keeps numbers with a sign or unit, file types and addresses in their own order inside Arabic text.
func isolated(_ text: String) -> String { "\u{2066}" + text + "\u{2069}" }

/// "−10 dB", "0 dB" or "+4 dB".
func decibels(_ value: Int) -> String { isolated((value > 0 ? "+" : value < 0 ? "−" : "") + "\(abs(value)) dB") }
func spokenDecibels(_ value: Int) -> String {
    let sign = value < 0 ? L("minus ", "سالب ") : value > 0 ? L("plus ", "زائد ") : ""
    return sign + "\(abs(value)) " + (abs(value) == 1 ? L("decibel", "ديسيبل") : L("decibels", "ديسيبل"))
}
