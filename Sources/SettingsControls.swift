import SwiftUI

extension Color {
    static let tockpinBlue = Color(red: 41 / 255.0, green: 112 / 255.0, blue: 251 / 255.0)
}

struct SettingsPage<Content: View>: View {
    var top: CGFloat = 22
    var bottom: CGFloat = 24
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 35)
                .padding(.top, top)
                .padding(.bottom, bottom)
        }
        .font(.system(size: 13))
        .toggleStyle(.switch)
    }
}

struct SettingsRow<Content: View>: View {
    let title: String
    let height: CGFloat
    let bold: Bool
    let content: Content

    init(_ title: String, height: CGFloat = 48, bold: Bool = false, @ViewBuilder _ content: () -> Content) {
        self.title = title
        self.height = height
        self.bold = bold
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(title).fontWeight(bold ? .semibold : .regular)
            Spacer(minLength: 8)
            content
        }.frame(minHeight: height)
    }
}

struct SettingsRule: View {
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View { Rectangle().fill(Color.primary.opacity(contrast == .increased ? 0.3 : 0.075)).frame(height: 1) }
}

struct SettingsHint: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct SettingsSwitch: View {
    let title: String
    @Binding var isOn: Bool

    init(_ title: String, _ isOn: Binding<Bool>) {
        self.title = title
        _isOn = isOn
    }

    var body: some View {
        Toggle(title, isOn: $isOn)
            .toggleStyle(SettingsSwitchStyle())
            .accessibilityLabel(title)
    }
}

struct ChoiceStrip<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let choices: [(String, Value)]
    let width: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    init(_ label: String, _ selection: Binding<Value>, _ choices: [(String, Value)], width: CGFloat) {
        self.label = label
        _selection = selection
        self.choices = choices
        self.width = width
    }

    var body: some View {
        HStack(spacing: 1) {
            ForEach(choices.indices, id: \.self) { index in
                let choice = choices[index]
                let selected = selection == choice.1
                Button { selection = choice.1 } label: {
                    Text(choice.0)
                        .lineLimit(1)
                        .minimumScaleFactor(0.84)
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .background(selected ? Color.tockpinBlue : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.frame(width: width)
         .background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
         .overlay { if contrast == .increased { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.6)).allowsHitTesting(false) } }
         .accessibilityElement(children: .contain)
         .accessibilityLabel(label)
    }
}

struct SettingsCheckboxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            RoundedRectangle(cornerRadius: 4)
                .fill(configuration.isOn ? Color.tockpinBlue : Color.primary.opacity(0.13))
                .frame(width: 16, height: 16)
                .overlay {
                    if configuration.isOn {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

struct SettingsSwitchStyle: ToggleStyle {
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            Capsule()
                .fill(configuration.isOn ? Color.tockpinBlue : Color.primary.opacity(0.13))
                .frame(width: 54, height: 24)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(configuration.isOn ? Color(red: 0.79, green: 0.91, blue: 1) : Color(white: 0.87))
                        .frame(width: 32, height: 20)
                        .overlay { if contrast == .increased { Capsule().strokeBorder(Color.primary.opacity(0.6)) } }
                        .padding(.horizontal, 2)
                }
                .overlay { if contrast == .increased { Capsule().strokeBorder(Color.primary.opacity(0.6)) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}
