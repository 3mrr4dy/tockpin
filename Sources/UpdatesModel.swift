import Foundation

/// A release version such as 0.4.0 or v0.5.0-beta.1, ordered as semver.org describes.
struct AppVersion: Comparable, CustomStringConvertible {
    let numbers: [Int]
    let prerelease: [String]

    init?(_ text: String) {
        var rest = text.trimmingCharacters(in: .whitespacesAndNewlines)[...]
        if rest.first == "v" { rest = rest.dropFirst() }
        rest = rest.prefix { $0 != "+" } // build metadata has no order
        let halves = rest.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let numbers = (halves.first ?? "").split(separator: ".", omittingEmptySubsequences: false).compactMap(Self.number)
        let fields = (halves.first ?? "").split(separator: ".", omittingEmptySubsequences: false).count
        guard numbers.count == fields, (1...3).contains(fields) else { return nil }
        self.numbers = numbers + Array(repeating: 0, count: 3 - fields)
        prerelease = halves.count == 2 ? halves[1].split(separator: ".", omittingEmptySubsequences: false).map(String.init) : []
        guard prerelease.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } })
        else { return nil }
    }

    var description: String {
        numbers.map(String.init).joined(separator: ".") + (prerelease.isEmpty ? "" : "-" + prerelease.joined(separator: "."))
    }

    private static func number<Text: StringProtocol>(_ text: Text) -> Int? {
        text.allSatisfy { $0.isASCII && $0.isNumber } ? Int(text) : nil
    }

    static func < (a: Self, b: Self) -> Bool {
        if a.numbers != b.numbers { return a.numbers.lexicographicallyPrecedes(b.numbers) }
        if a.prerelease.isEmpty || b.prerelease.isEmpty { return !a.prerelease.isEmpty && b.prerelease.isEmpty }
        for (x, y) in zip(a.prerelease, b.prerelease) where x != y {
            switch (number(x), number(y)) {
            case let (m?, n?): return m < n
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return x < y
            }
        }
        return a.prerelease.count < b.prerelease.count
    }
}

struct AppRelease: Equatable {
    let version: AppVersion
    let page: URL

    /// The page opens in the browser on a click, so only this project's page for this very version is accepted.
    /// Comparing whole path parts keeps out "..", which a browser would follow to another project.
    init?(tag: String, page: String) {
        guard let version = AppVersion(tag), let url = URL(string: page), url.scheme == "https", url.host == "github.com",
              url.user == nil, url.port == nil, url.query == nil, url.fragment == nil,
              url.pathComponents.dropLast().map({ $0.lowercased() }) == ["/", "3mrr4dy", "tockpin", "releases", "tag"],
              AppVersion(url.lastPathComponent) == version else { return nil }
        self.version = version
        self.page = url
    }
}

enum UpdateResult: Equatable {
    case upToDate, available(AppRelease), noRelease, busy, offline, unreadable

    static let feed = URL(string: "https://api.github.com/repos/3mrr4dy/tockpin/releases/latest")!

    init(status: Int, body: Data, running: AppVersion) {
        struct Response: Decodable {
            let tag_name: String
            let html_url: String
            let draft: Bool?
            let prerelease: Bool?
        }
        switch status {
        case 200:
            guard let answer = try? JSONDecoder().decode(Response.self, from: body), answer.draft != true, answer.prerelease != true,
                  let release = AppRelease(tag: answer.tag_name, page: answer.html_url) else { self = .unreadable; return }
            self = release.version > running ? .available(release) : .upToDate
        case 404: self = .noRelease
        case 403, 429, 500...599: self = .busy
        default: self = .unreadable
        }
    }

    var message: String {
        switch self {
        case .upToDate: "Tockpin is up to date."
        case .available(let release): "Tockpin \(release.version) is available."
        case .noRelease: "No release has been published yet."
        case .busy: "GitHub isn’t answering right now. Try again later."
        case .offline: "Couldn’t reach GitHub. Check your internet connection and try again."
        case .unreadable: "GitHub’s answer couldn’t be read. Open the Tockpin page on GitHub to check for a new version."
        }
    }
}

enum UpdateSchedule {
    static let interval: TimeInterval = 24 * 60 * 60

    /// A last check in the future means the clock was set back, so it can't be trusted to hold off the next one.
    static func isDue(last: Date?, now: Date) -> Bool {
        guard let last else { return true }
        return last > now || now.timeIntervalSince(last) >= interval
    }

    /// Without a network nothing reached GitHub, so the day's check is still owed.
    static func countsAsCheck(_ error: URLError.Code) -> Bool {
        ![.notConnectedToInternet, .cannotFindHost, .dnsLookupFailed].contains(error)
    }
}
