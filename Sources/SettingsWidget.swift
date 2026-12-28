import SwiftUI

extension Preferences {
    private var widgetEffects: [(String, String)] {
        var effects = [("Blur", "Frozen Blur")]
        if #available(macOS 26, *) { effects.append(("Liquid Glass", "Liquid Glass")) }
        if s.glassStyle == "Regular" { effects.append(("Strong Blur", "Regular")) }
        return effects
    }

    var widget: some View {
        SettingsPage(top: 10) {
            SettingsRow("Widget", height: 34, bold: true) {
                Text("Hide in full screen")
                Toggle("Hide in full screen", isOn: Binding(get: { s.hideWidgetInFullscreen }, set: app.setFullscreenWidgetHidden))
                    .toggleStyle(ReferenceSettingsCheckbox()).accessibilityLabel("Hide in full screen")
            }
            SettingsRow("Always on Desktop", height: 46) {
                SettingsSwitch("Always on Desktop", Binding(get: { s.pinWidget }, set: app.setWidgetPinned))
            }
            SettingsRule()
            SettingsRow("Default Type") {
                ChoiceStrip("Default Type", setting(\.defaultMode), Kind.allCases.map { ($0.rawValue, $0) }, width: 156)
            }
            SettingsRule()
            SettingsRow("Widget Effect") {
                ChoiceStrip("Widget Effect", setting(\.glassStyle), widgetEffects, width: widgetEffects.count == 3 ? 232 : 190)
            }
            SettingsRule()
            SettingsRow("Monitor") {
                Picker("Monitor", selection: Binding(get: { s.settingsPreferredDisplay },
                                                    set: app.selectWidgetDisplay)) {
                    Text("Current Display").tag(UInt32(0))
                    ForEach(app.displays) { display in Text(display.name).tag(display.id) }
                }.labelsHidden().frame(maxWidth: 164)
            }
            SettingsRule()
            SettingsRow("Position") {
                if s.widgetPlacement == "Custom" {
                    Button { ui.choosingPosition = true } label: { Image(systemName: "scope") }
                        .buttonStyle(.borderless).accessibilityLabel("Adjust custom position")
                }
                ChoiceStrip("Position", Binding(get: { s.widgetPlacement }, set: {
                    app.applyPlacement($0)
                    if $0 == "Custom" { ui.choosingPosition = true }
                }), [("Top", "Top"), ("Bottom", "Bottom"), ("Custom", "Custom")], width: 204)
            }
            SettingsRule()
            SettingsRow("Size", height: 40) {
                Text("Small").font(.caption2).foregroundStyle(.secondary)
                Slider(value: Binding(get: { Double(WidgetDensity.allCases.firstIndex(of: s.widgetDensity) ?? 1) },
                    set: { app.setWidgetDensity(WidgetDensity.allCases[max(0, min(2, Int($0.rounded())))]) }),
                    in: 0...2, step: 1
                ).frame(width: 134).accessibilityLabel("Widget Size")
                Text("Large").font(.caption2).foregroundStyle(.secondary)
            }
            SettingsRule()
            SettingsRow("Sound and trackpad feedback") {
                SettingsSwitch("Sound and trackpad feedback", Binding(
                    get: { s.audioHaptics || s.dragSounds }, set: { s.audioHaptics = $0; s.dragSounds = $0 }))
            }
            SettingsHint("Soft ticks, and taps on a trackpad that supports them, while you drag to set a time.")
            DisclosureGroup("Advanced") {
                SettingsRow("Animate widget") { SettingsSwitch("Animate widget", setting(\.animateWidget)) }
                SettingsRow("Bounce when a timer ends") { SettingsSwitch("Bounce when a timer ends", setting(\.widgetBounce)) }.disabled(!s.animateWidget)
                SettingsRow("Stronger blur behind the widget") {
                    Button("Use Strong Blur") { s.glassStyle = "Regular" }
                }
            }.padding(.top, 18)
        }
    }
}

private final class PositionChooserUI: ObservableObject {
    @Published var screen: UInt32 = 0
    @Published var point = CGPoint(x: 0.5, y: 0.93)
}

struct PositionChooser: View {
    @StateObject private var ui = PositionChooserUI()
    @Environment(\.dismiss) private var dismiss
    let app: Desktop
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Position").font(.title2.weight(.semibold))
            Picker("Display", selection: $ui.screen) {
                Text("Current Display").tag(UInt32(0))
                ForEach(app.displays, id: \.id) { display in Text(display.name).tag(display.id) }
            }
            Text("Drag the widget to where you want it to appear.").foregroundStyle(.secondary)
            GeometryReader { geometry in
                let w = max(1, geometry.size.width - 68), h = max(1, geometry.size.height - 32)
                RoundedRectangle(cornerRadius: 13).fill(.quaternary)
                    .overlay(alignment: .top) { Capsule().fill(.tertiary).frame(width: 30, height: 3).padding(.top, 5) }
                    .overlay(alignment: .topLeading) {
                        HStack(spacing: 6) { RoundedIcon(.add, size: 11); Text("5:00").font(.caption.monospacedDigit()) }
                            .frame(width: 68, height: 32).background(.regularMaterial, in: Capsule())
                            .offset(x: ui.point.x * w, y: (1 - ui.point.y) * h)
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                        ui.point = CGPoint(x: min(1, max(0, (event.location.x - 34) / w)),
                                        y: 1 - min(1, max(0, (event.location.y - 16) / h)))
                    })
                    .accessibilityLabel("Widget position preview")
            }.frame(height: 178)
            HStack {
                Button("Top") { ui.point = CGPoint(x: 0.5, y: 1) }
                Button("Bottom") { ui.point = CGPoint(x: 0.5, y: 0) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Done") { app.savePlacement(screen: ui.screen, point: ui.point); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 420)
         .onAppear { ui.point = app.positionPreview(); ui.screen = app.preferredScreenID }
    }
}
