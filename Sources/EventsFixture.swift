import AppKit

// Screenshot scenes for reminders that start from a Mac event. The rows are kept in memory only.
extension Desktop {
    func showEventsFixture(_ scene: String) -> Bool {
        switch scene {
        case "events-empty": break
        case "events-list":
            let safari = EventReminder.Trigger.opensApp(id: "com.apple.Safari", name: "Safari")
            for row in [EventReminder(title: "Review client messages", trigger: .startsUp, delay: 30),
                        EventReminder(title: "راجع مواعيد النهارده", trigger: .opensApp(id: "com.apple.iCal", name: "Calendar"), frequency: .oncePerDay),
                        EventReminder(title: "Close the tabs left over from yesterday before opening any new ones", trigger: safari,
                                      delay: 5, frequency: .oncePerDay),
                        EventReminder(title: "Stand up and stretch", trigger: .unlocks, delay: 50, isOn: false)] {
                eventReminders.save(row)
            }
        case "events-add-app":
            let draft = EventDraft()
            draft.title = "Check the invoices"
            draft.choose(id: "com.apple.mail", name: "Mail")
            EventsUI.fixture = draft
        case "events-add-startup":
            let draft = EventDraft()
            draft.title = "راجع رسايل العملاء"
            draft.when = .startsUp
            draft.waits = true
            EventsUI.fixture = draft
        default: return false
        }
        s.settingsTab = 7
        settings()
        return true
    }
}
