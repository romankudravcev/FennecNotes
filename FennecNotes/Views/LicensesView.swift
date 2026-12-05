import SwiftUI

/// Hilfe › Lizenzen: the notices of all third-party work in the app (Resources/ThirdPartyNotices.txt).
struct LicensesView: View {
    private let text: String = {
        guard let url = Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return String(localized: "Die Lizenzhinweise fehlen in diesem Build.") }
        return text
    }()

    var body: some View {
        ScrollView {
            Text(text)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
        }
        .frame(minWidth: 560, minHeight: 420)
    }
}
