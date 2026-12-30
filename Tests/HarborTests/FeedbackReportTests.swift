import Testing
@testable import Harbor

private func report(_ message: String, kind: FeedbackKind = .problem, log: String? = nil) -> FeedbackReport {
    FeedbackReport(kind: kind, message: message, appVersion: "0.1.0 (1)", systemVersion: "macOS 14", log: log)
}

@Test func titleUsesTheFirstLineCutAt72() {
    #expect(report("It broke\nwith details").title == "[Problem] It broke")
    #expect(report(String(repeating: "a", count: 100)).title == "[Problem] " + String(repeating: "a", count: 72))
    #expect(report("  \n ", kind: .suggestion).title == "[Suggestion] from Harbor")
}

@Test func bodyCarriesTheLogOnlyWhenAttached() {
    #expect(!report("x").body.contains("Recent log"))
    #expect(report("x", log: "boom").body.contains("## Recent log\n```\nboom\n```"))
    #expect(report("").body.contains("(no description)"))
}

@Test func issueCarriesTheLabelAndGoesToThisRepository() throws {
    let url = try #require(report("x", kind: .source).issueURL)
    #expect(url.absoluteString.hasPrefix("https://github.com/RRigueira/harbor/issues/new?"))
    #expect(url.absoluteString.contains("labels=source"))
}
