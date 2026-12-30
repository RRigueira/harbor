import Testing
@testable import Harbor

@Test func homePathsAreRemovedEverywhere() {
    let text = "/Users/me/a and /Users/me/b"
    #expect(SentryReporting.redactPaths(text, home: "/Users/me") == "~/a and ~/b")
}

@Test func aLongValueIsCut() {
    #expect(SentryReporting.redact(String(repeating: "x", count: 2000)).count == 1501)
}
