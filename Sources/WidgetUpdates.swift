import Combine
import Foundation

/// Passes the timer state's changes on to the widget's views. While the panel is hidden, a clock tick by itself
/// redraws nothing; any other change still arrives, so the panel is already up to date when it opens.
@MainActor final class WidgetUpdates: ObservableObject {
    private var subscriptions = Set<AnyCancellable>()
    private var held = 0
    private var willFlush = false

    init(_ state: TimerState, panelVisible: @escaping @MainActor () -> Bool) {
        state.objectWillChange.sink { [weak self, unowned state] in
            guard let self else { return }
            if WidgetProbe.always || state.showWidget || panelVisible() { self.objectWillChange.send() } else { self.hold() }
        }.store(in: &subscriptions)
        // Every tick announces itself twice, first as a change of the whole object. Take that one back.
        state.$now.dropFirst().sink { [weak self, unowned state] _ in
            if !WidgetProbe.always && !state.showWidget && !panelVisible() { self?.held -= 1 }
        }.store(in: &subscriptions)
        state.$showWidget.dropFirst().filter { $0 }.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &subscriptions)
    }

    private func hold() {
        held += 1
        guard !willFlush else { return }
        willFlush = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let changed = self.held > 0
            self.willFlush = false
            self.held = 0
            if changed { self.objectWillChange.send() }
        }
    }
}

@MainActor enum WidgetProbe { static var always = false; static var count = 0; static func hit() { count += 1 } }
