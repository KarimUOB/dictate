import DictateCore
import SwiftUI

/// Every tip, by topic, then the fixes for common problems.
struct TipsPage: View {
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject var store = Store.shared

    var body: some View {
        CardPage {
            CardSection {
                ToggleRow(symbol: "lightbulb", title: "Show tips around the app",
                          detail: "Tips under each page and in the panel, and a tip in the pill when a feature would have helped with what you just did.",
                          isOn: $store.settings.showTips)
            }
            CardSection("Getting Started") { rows(Tips.about(.basics)) }
            ForEach(Tip.Topic.allCases.filter { $0 != .basics }, id: \.self) { topic in
                CardSection(SettingsPage(rawValue: topic.rawValue)?.title) { rows(Tips.about(topic)) }
            }
            CardSection("If Something Isn't Working") {
                ForEach(Tips.help) { tip in
                    CardRow(symbol: tip.symbol, title: tip.title, detail: tip.text) {
                        if let page = SettingsPage(rawValue: tip.topic.rawValue) {
                            Button("Open \(page.title)") { nav.page = page }
                        }
                    }
                }
                CardRow(symbol: "ladybug", title: "Still stuck?", detail: "Tell me what happened and what you expected.") {
                    Link("Report a problem", destination: URL(string: "https://github.com/KarimUOB/dictate/issues")!)
                }
            }
        }
    }

    private func rows(_ tips: [Tip]) -> some View {
        ForEach(tips) { CardRow(symbol: $0.symbol, title: $0.title, detail: $0.text) {} }
    }
}
