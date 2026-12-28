import SwiftUI

extension Preferences {
    private static let tracks: [(CuePlayer.FocusTrack, String, String)] = [
        (.ticking, "Ticking", "clock"), (.heartbeat, "Heartbeat", "heart"),
        (.binaural, "Binaural", "record.circle"), (.relax, "Relax Beat", "waveform")
    ]

    private func soundTile(_ track: CuePlayer.FocusTrack, name: String, icon: String) -> some View {
        let selected = s.focusTrack == track
        let playing = selected && s.focusSoundPreview
        let plate = RoundedRectangle(cornerRadius: 8)
        return Button {
            if !selected { app.setFocusPreview(false); s.focusTrack = track }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 17, weight: .medium))
                Text(name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(selected ? Color.tockpinBlue : .secondary)
            .frame(maxWidth: .infinity, minHeight: 90)
            .background(selected ? Color.tockpinBlue.opacity(0.085) : .clear, in: plate)
            .overlay { plate.strokeBorder(selected ? Color.tockpinBlue.opacity(0.8) : Color.primary.opacity(0.065)) }
            .contentShape(plate)
        }.buttonStyle(.plain)
         .accessibilityAddTraits(selected ? .isSelected : [])
         .overlay(alignment: .topTrailing) {
             Button {
                 if !selected { s.focusTrack = track }
                 app.setFocusPreview(!playing)
             } label: {
                 Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill")
                     .foregroundStyle(Color.tockpinBlue).font(.system(size: 14))
             }.buttonStyle(.plain).padding(6)
              .opacity(ui.hoveredTrack == track || playing ? 1 : 0)
              .accessibilityLabel(playing ? "Stop \(name) preview" : "Preview \(name)")
         }
         .onHover { over in
             if over { ui.hoveredTrack = track }
             else if ui.hoveredTrack == track { ui.hoveredTrack = nil }
         }
    }

    var focus: some View {
        SettingsPage(top: 26) {
            Text("Focus").font(.system(size: 23, weight: .bold)).accessibilityAddTraits(.isHeader)
            SettingsHint("Extras for task timers.").padding(.top, 7).padding(.bottom, 14)
            if s.hasAvailableSounds {
                SettingsRow("Background sound", height: 42) { SettingsSwitch("Background sound", setting(\.focusSoundsEnabled)) }.disabled(!s.focusMode)
                SettingsHint("Plays while a task timer is running. Point at a sound to hear it first.")
                    .padding(.bottom, 14)
                HStack(spacing: 8) {
                    ForEach(Self.tracks.indices, id: \.self) { index in
                        let data = Self.tracks[index]
                        soundTile(data.0, name: data.1, icon: data.2)
                    }
                }.disabled(!s.focusMode)
            }
            SettingsRule().padding(.top, 24)
            SettingsRow("Show the task’s title in the widget") {
                SettingsSwitch("Show the task’s title in the widget", setting(\.fullTaskText))
            }.disabled(!s.focusMode)
            SettingsRule()
            SettingsRow("Play a sound when a task ends") {
                Button { app.previewCue(.task) } label: { Image(systemName: "play.circle") }
                    .buttonStyle(.borderless).accessibilityLabel("Play this sound")
                SettingsSwitch("Play a sound when a task ends", setting(\.taskAlertSound))
            }.disabled(!s.sound)
            DisclosureGroup("Advanced") {
                SettingsRow("Use background sound and task titles") { SettingsSwitch("Use background sound and task titles", setting(\.focusMode)) }
            }.padding(.top, 12)
        }
    }
}
