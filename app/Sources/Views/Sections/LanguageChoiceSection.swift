import SwiftUI

/// Settings, Language: the device's own, or one of the app's four, each
/// named in itself, the chosen one ticked.
struct LanguageChoiceSection: View {
    /// The choice, shared with Settings' top list, which says it.
    @Binding var language: String?
    /// "Apple TV language" or "Device language", as Settings names the system's.
    let systemLanguage: String

    var body: some View {
        List {
            ForEach([String?.none] + LanguageChoice.codes.map(Optional.some), id: \.self) { code in
                Button {
                    let old = language ?? "system"
                    LanguageChoice.set(code)
                    language = code
                    Analytics.shared.settingChanged("language", from: old, to: code ?? "system")
                } label: {
                    HStack {
                        Text(verbatim: code.map(LanguageChoice.name) ?? systemLanguage)
                        Spacer()
                        if language == code { Image(systemName: "checkmark") }
                    }
                }
                .accessibilityIdentifier("settings.language.\(code ?? "system")")
            }
        }
    }
}
