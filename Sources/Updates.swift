import AppKit
import SwiftUI

/// Looks for a newer release on GitHub. It never downloads or replaces anything: the person opens the release page.
@MainActor final class UpdateCheck: ObservableObject {
    @Published private(set) var available: AppRelease?
    /// The latest answer worth showing. A failed daily check leaves it alone.
    @Published private(set) var lastResult: UpdateResult?
    @Published private(set) var checking = false
    @Published var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            prefs.set(isEnabled, forKey: "dailyUpdateCheck")
            checkIfDue()
        }
    }

    private let prefs: UserDefaults
    private let running: AppVersion?
    private var timer: Timer?
    private let session: URLSession = {
        let setup = URLSessionConfiguration.ephemeral
        setup.timeoutIntervalForRequest = 15
        setup.timeoutIntervalForResource = 30
        return URLSession(configuration: setup)
    }()

    init(prefs: UserDefaults = .standard,
         version: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") {
        self.prefs = prefs
        running = AppVersion(version)
        isEnabled = prefs.object(forKey: "dailyUpdateCheck") as? Bool ?? true
        // Reopening the app the same day doesn't ask GitHub again, so remember what it said.
        if let tag = prefs.string(forKey: "updateVersion"), let page = prefs.string(forKey: "updatePage"),
           let release = AppRelease(tag: tag, page: page), let running, release.version > running {
            available = release
            lastResult = .available(release)
        }
    }

    /// Call once after launch. The hourly timer only looks at the clock; GitHub is asked once a day.
    func startDaily() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 60 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
        timer.tolerance = 10 * 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        checkIfDue()
    }

    func checkNow() { check(manual: true) }

    func openReleasePage() {
        if let available { NSWorkspace.shared.open(available.page) }
    }

    private func checkIfDue() {
        guard isEnabled, timer != nil,
              UpdateSchedule.isDue(last: prefs.object(forKey: "lastUpdateCheck") as? Date, now: Date()) else { return }
        check(manual: false)
    }

    private func check(manual: Bool) {
        guard !checking, let running else { return }
        checking = true
        Task {
            let result = await ask(running)
            checking = false
            switch result {
            case .available(let release): remember(release)
            case .upToDate, .noRelease: remember(nil)
            case .busy, .offline, .unreadable: if !manual { return }
            }
            lastResult = result
        }
    }

    private func ask(_ running: AppVersion) async -> UpdateResult {
        var request = URLRequest(url: UpdateResult.feed)
        // URLSession would otherwise send the app build, the macOS version and the person's languages.
        request.setValue("Tockpin", forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        do {
            let (body, response) = try await session.data(for: request)
            prefs.set(Date(), forKey: "lastUpdateCheck")
            return UpdateResult(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: body, running: running)
        } catch {
            if UpdateSchedule.countsAsCheck((error as? URLError)?.code ?? .unknown) { prefs.set(Date(), forKey: "lastUpdateCheck") }
            return .offline
        }
    }

    private func remember(_ release: AppRelease?) {
        available = release
        prefs.set(release?.version.description, forKey: "updateVersion")
        prefs.set(release?.page.absoluteString, forKey: "updatePage")
    }
}

/// Two rows for the About tab. The toggle takes its style from the page around it.
struct UpdateRow: View {
    @ObservedObject var updates: UpdateCheck

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(updates.checking ? "Checking for updates…" : updates.lastResult?.message ?? "Updates")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if updates.available != nil {
                    Button("Open release page") { updates.openReleasePage() }
                } else {
                    Button("Check now") { updates.checkNow() }.disabled(updates.checking)
                }
            }.frame(minHeight: 48)
            Rectangle().fill(Color.primary.opacity(0.075)).frame(height: 1)
            HStack(spacing: 8) {
                Text("Check for updates every day")
                Spacer(minLength: 8)
                Toggle("Check for updates every day", isOn: $updates.isEnabled)
                    .labelsHidden()
                    .accessibilityLabel("Check for updates every day")
            }.frame(minHeight: 48)
        }
    }
}
