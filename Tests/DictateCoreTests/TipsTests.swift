import Testing
@testable import DictateCore

@Suite struct TipsTests {
    @Test func titlesAreUnique() {
        let titles = (Tips.all + Tips.help).map(\.title)
        #expect(Set(titles).count == titles.count)
    }

    @Test func everyTopicHasATip() {
        for topic in Tip.Topic.allCases { #expect(!Tips.about(topic).isEmpty, "\(topic)") }
    }

    /// A tip is one short line on the Tips page.
    @Test func tipsAreShort() {
        for tip in Tips.all {
            #expect(tip.text.count <= 150, "\(tip.title)")
            #expect(tip.title.count <= 45, "\(tip.title)")
        }
    }

    /// A fix opens a Settings page, and `basics` isn't one.
    @Test func everyFixHasAPage() {
        #expect(!Tips.help.contains { $0.topic == .basics })
    }
}
