import Testing

@testable import Safari

@MainActor struct SearchTests {
    private func entry(_ title: String, _ address: String = "https://example.org/") -> Entry {
        Entry(id: title, section: "", title: title, address: address)
    }

    @Test func everyWordHasToMatch() {
        let entries = [entry("Swift Forums"), entry("Swift", "https://swift.example.org/forums"), entry("Forums")]
        #expect(entries.matching("swift forums").map(\.title) == ["Swift Forums", "Swift"])
        #expect(entries.matching("rust").isEmpty)
        #expect(entries.matching("").count == 3)
    }

    @Test func titlesComeBeforeAddresses() {
        let entries = [entry("Home", "https://news.example.org/"), entry("News")]
        #expect(entries.matching("news").map(\.title) == ["News", "Home"])
    }

    @Test func caseAndAccentsDoNotMatter() {
        #expect([entry("Café Zürich")].matching("cafe ZURICH").count == 1)
    }

    @Test(arguments: ["中文", "zhongwen", "zhong wen", "zwbt", "biaoti"])
    func chineseIsFoundByPinyin(text: String) {
        #expect([entry("中文标题")].matching(text).count == 1)
    }

    @Test func pinyinDoesNotMatchWhatIsNotThere() {
        #expect([entry("中文标题")].matching("shouji").isEmpty)
    }
}
