import Foundation

/// Use literal English keys and a feature table, including for accessibility text.
func L(_ table: String, _ key: String, _ arguments: CVarArg...) -> String {
    let value = Bundle.main.localizedString(forKey: key, value: key, table: table)
    return arguments.isEmpty ? value : String(format: value, arguments: arguments)
}

func isolated(_ value: String) -> String { "\u{2066}" + value + "\u{2069}" }

let isArabic = Bundle.main.preferredLocalizations.first?.hasPrefix("ar") == true
