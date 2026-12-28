import AppKit
import Combine
import SwiftUI

/// What the window shows, worked out when the timers, filter or search change and not on every clock tick.
@MainActor private final class RecordsUI: ObservableObject {
    struct Day: Identifiable { let id: Date; let entries: [Entry] }
    struct Shown {
        var rows: [Entry] = []
        var history = true
        var filter: Kind?
        var query = ""
        var canClear = false
        var days: [Day] = []
    }
    @Published var hovered: UUID?
    @Published var confirmClear = false
    @Published private(set) var shown = Shown()
    private var feed: AnyCancellable?

    init(_ s: TimerState) {
        feed = Publishers.CombineLatest4(s.$timeline, s.$showHistory, s.$historyFilter, s.$historyQuery)
            .sink { [weak self] in self?.show($0, history: $1, filter: $2, query: $3) }
    }
    private func show(_ timeline: Timeline, history: Bool, filter: Kind?, query: String) {
        let rows = history ? timeline.history : timeline.active
        let canClear = !timeline.history.isEmpty
        // Finishing a timer must not regroup Upcoming's unchanged rows, nor a snooze the whole history.
        guard feed == nil || rows != shown.rows || history != shown.history || filter != shown.filter
                || query != shown.query || canClear != shown.canClear else { return }
        let groups = Dictionary(grouping: timeline.records(history: history, kind: filter, query: query)) {
            Calendar.current.startOfDay(for: $0.endedAt ?? $0.dueAt)
        }
        let days = groups.sorted { history ? $0.key > $1.key : $0.key < $1.key }.map { Day(id: $0.key, entries: $0.value) }
        shown = Shown(rows: rows, history: history, filter: filter, query: query, canClear: canClear, days: days)
    }
}

private struct Countdown: View {
    @ObservedObject var s: TimerState
    let row: Entry
    var body: some View { Text(row.alerted ? "Due" : s.countdown(row)) }
}

struct Records: View {
    @StateObject private var ui: RecordsUI
    @Environment(\.colorScheme) private var scheme
    let s: TimerState
    init(s: TimerState) {
        self.s = s
        _ui = StateObject(wrappedValue: RecordsUI(s))
    }
    private let accent = Color(red: 0.17, green: 0.46, blue: 1)
    private var canvas: Color { scheme == .dark ? Color(white: 0.118) : Color(nsColor: .windowBackgroundColor) }
    private var rowPlate: Color { scheme == .dark ? Color(white: 0.157) : Color.primary.opacity(0.045) }

    private static let dayLabel: DateFormatter = {
        let date = DateFormatter()
        date.setLocalizedDateFormatFromTemplate("EEEE d MMMM yyyy")
        return date
    }()

    private var empty: (String, String) {
        if !ui.shown.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ("No Results", "Try a different search term.")
        }
        if !ui.shown.history { return ("Nothing Scheduled", "New timers will appear here.") }
        switch ui.shown.filter {
        case .reminder: return ("No Reminders", "Your reminders will appear here.")
        case .task: return ("No Tasks", "Your tasks will appear here.")
        case nil: return ("No History", "Your timers will appear here.")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            if ui.shown.days.isEmpty {
                ContentUnavailableView(empty.0, systemImage: ui.shown.query.isEmpty ? "clock" : "magnifyingglass",
                                       description: Text(empty.1)).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 23) {
                        ForEach(ui.shown.days) { day in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(Self.dayLabel.string(from: day.id))
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 2)
                                    .accessibilityAddTraits(.isHeader)
                                ForEach(day.entries) { row in record(row) }
                            }
                        }
                    }.padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 15)
                }
            }
            search
        }
        .frame(minWidth: 470, minHeight: 355)
        .background(canvas)
        .ignoresSafeArea(.container, edges: .top)
        .alert("Delete All History?", isPresented: $ui.confirmClear) {
            Button("Delete All History", role: .destructive) { s.change { $0.removeHistory() }; ui.hovered = nil }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently removes completed and cancelled timers from History. Running timers are kept.")
        }
        .onDeleteCommand {
            if let itemID = ui.hovered, ui.shown.history,
               ui.shown.days.contains(where: { $0.entries.contains { $0.id == itemID } }) {
                s.change { $0.removeHistory(itemID) }; self.ui.hovered = nil
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Text(ui.shown.history ? "History" : "Upcoming").font(.system(size: 17, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Menu {
                Toggle("Show Upcoming", isOn: Binding(get: { !ui.shown.history }, set: { s.showHistory = !$0; ui.hovered = nil }))
                Divider()
                Button("Delete All History", role: .destructive) { ui.confirmClear = true }
                    .disabled(!ui.shown.canClear)
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "ellipsis.circle").font(.system(size: 13))
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                }
            }.menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize().accessibilityLabel("History options")
            Spacer(minLength: 6)
            filters
        }.frame(height: 43).padding(.top, 34).padding(.horizontal, 24)
    }

    private var filters: some View {
        let categories: [(String, Kind?)] = [(ui.shown.history ? "All History" : "All Upcoming", nil), ("Tasks", .task), ("Reminders", .reminder)]
        return HStack(spacing: 1) {
            ForEach(categories.indices, id: \.self) { index in
                let category = categories[index]
                let selected = ui.shown.filter == category.1
                Button { s.historyFilter = category.1; ui.hovered = nil } label: {
                    Text(category.0).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .background(selected ? accent : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                 .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.frame(width: 258)
         .background(Color.primary.opacity(0.092), in: RoundedRectangle(cornerRadius: 6))
         .accessibilityElement(children: .contain)
         .accessibilityLabel("History type")
    }

    private var search: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(ui.shown.history ? "Search History" : "Search Upcoming", text: Binding(get: { ui.shown.query }, set: { s.historyQuery = $0 }))
                    .textFieldStyle(.plain).font(.system(size: 13))
                if !ui.shown.query.isEmpty {
                    Button { s.historyQuery = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("Clear Search")
                }
            }.frame(height: 55).padding(.horizontal, 29)
        }.background(canvas)
    }

    private func record(_ row: Entry) -> some View {
        let time = (row.endedAt ?? row.dueAt).formatted(date: .omitted, time: .shortened)
        let minutes = max(1, Int((row.dueAt.timeIntervalSince(row.createdAt) / 60).rounded()))
        let plate = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return HStack(spacing: 12) {
            RoundedIcon(row.kind == .reminder ? .timer : .check, size: 16)
                .foregroundStyle(.secondary).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(row.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                Text(row.cancelled ? "\(time)  ·  \(minutes) min  ·  Cancelled" : "\(time)  ·  \(minutes) min")
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if row.endedAt != nil {
                Button(role: .destructive) { s.change { $0.removeHistory(row.id) }; ui.hovered = nil } label: {
                    Image(systemName: "trash").font(.system(size: 13)).frame(width: 24, height: 24)
                }.buttonStyle(.plain).opacity(ui.hovered == row.id ? 1 : 0)
                 .allowsHitTesting(ui.hovered == row.id).accessibilityLabel("Delete this item")
            } else {
                Countdown(s: s, row: row).monospacedDigit().font(.caption).foregroundStyle(.secondary)
                Menu {
                    Button("+1 min") { s.extend(row, by: 1) }
                    Button("+10 min") { s.extend(row, by: 10) }
                    Divider()
                    Button(row.kind == .task ? "Done" : "Close") { s.finish(row) }
                    Button("Cancel", role: .destructive) { s.finish(row, cancel: true) }
                } label: { RoundedIcon(.more, size: 15) }.menuIndicator(.hidden).fixedSize()
            }
        }.padding(.horizontal, 18).frame(height: 61).background(rowPlate, in: plate)
         .contentShape(plate)
         .onHover { inside in if inside { ui.hovered = row.id } else if ui.hovered == row.id { ui.hovered = nil } }
         .contextMenu {
            if row.endedAt != nil {
                Button("Delete this item", role: .destructive) { s.change { $0.removeHistory(row.id) } }
            }
         }
    }
}
