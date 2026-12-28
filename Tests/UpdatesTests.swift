import Foundation

func runUpdatesTests() throws {
    var failures = 0
    defer { fflush(stdout); precondition(failures == 0, "\(failures) update checks failed") }
    func check(_ value: Bool, _ name: String) {
        if !value { failures += 1 }
        print((value ? "PASS: " : "FAIL: ") + name)
    }
    let ladder = ["0.3.0", "0.4.0-alpha", "0.4.0-alpha.1", "0.4.0-alpha.beta", "0.4.0-beta.2", "0.4.0-beta.11", "v0.4.0", "0.4.1", "0.10.0", "1.0"]
        .compactMap(AppVersion.init)
    check(ladder.count == 10 && zip(ladder, ladder.dropFirst()).allSatisfy { $0 < $1 && !($1 < $0) }, "versions sort by number, not as text")
    check(AppVersion("v0.4.0+63") == AppVersion("0.4") && AppVersion(" 0.4.0\n")?.description == "0.4.0", "equal versions written differently match")
    check(["", "v", "latest", "0.4.x", "1..2", "1.2.3.4", "1.-2", "+1", "0.4.0-", "0.4.0-a..b", "99999999999999999999"]
        .allSatisfy { AppVersion($0) == nil }, "tags that aren't versions are refused")

    let running = AppVersion("0.4.0")!
    let releasePage = "https://github.com/3mrr4dy/tockpin/releases/tag/v0.5.0"
    func answer(_ status: Int = 200, tag: String = "v0.5.0", page: String? = nil, extra: String = "") -> UpdateResult {
        let page = page ?? "https://github.com/3mrr4dy/tockpin/releases/tag/" + tag
        return UpdateResult(status: status, body: Data(#"{"tag_name":"\#(tag)","html_url":"\#(page)","name":"Tockpin"\#(extra)}"#.utf8), running: running)
    }
    check(answer() == .available(AppRelease(tag: "0.5.0", page: releasePage)!) && answer().message == "Tockpin 0.5.0 is available.",
          "a newer release is offered with its page")
    check(answer(tag: "v0.4.0") == .upToDate && answer(tag: "v0.3.9") == .upToDate, "the same or an older release isn't an update")
    check(answer(extra: #","prerelease":true"#) == .unreadable && answer(extra: #","draft":true"#) == .unreadable, "test releases are never offered")
    check(["http://github.com/3mrr4dy/tockpin/releases/tag/v0.5.0", "https://github.com.example.com/3mrr4dy/tockpin/releases/tag/v0.5.0",
           "https://github.com/someone/else/releases/tag/v0.5.0", "https://x@github.com/3mrr4dy/tockpin/releases/tag/v0.5.0", "file:///Applications",
           "https://github.com/3mrr4dy/tockpin/releases/../../../someone/else", "https://github.com/3mrr4dy/tockpin/releases/tag/%2e%2e/%2e%2e/%2e%2e/%2e%2e/someone/else",
           "https://github.com/3mrr4dy/tockpin/releases/tag/v0.4.0", "https://github.com/3mrr4dy/tockpin/releases/tag/v0.5.0?return_to=https://example.com"]
        .allSatisfy { answer(page: $0) == .unreadable }, "only this project's release page can be opened")
    check(answer(404) == .noRelease && answer(403) == .busy && answer(503) == .busy && answer(204) == .unreadable &&
          UpdateResult(status: 200, body: Data("<html>".utf8), running: running) == .unreadable, "failed answers keep their reason")

    let now = Date(timeIntervalSince1970: 1_800_000_000)
    check(UpdateSchedule.isDue(last: nil, now: now) && !UpdateSchedule.isDue(last: now.addingTimeInterval(-86_399), now: now) &&
          UpdateSchedule.isDue(last: now.addingTimeInterval(-86_400), now: now) && UpdateSchedule.isDue(last: now.addingTimeInterval(60), now: now),
          "one check a day, and a clock set back doesn't stop them")
    check(!UpdateSchedule.countsAsCheck(.notConnectedToInternet) && UpdateSchedule.countsAsCheck(.timedOut), "being offline doesn't use up the day's check")
}
