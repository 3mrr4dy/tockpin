import SwiftUI

struct EntryPressFeedback: ButtonStyle {
    let enabled: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(enabled && configuration.isPressed ? 0.97 : 1)
            .animation(enabled ? .easeOut(duration: 0.09) : nil, value: configuration.isPressed)
    }
}

struct EntryShellMotion: ViewModifier {
    let width: CGFloat
    let height: CGFloat
    let alpha: Double
    let anchor: UnitPoint
    func body(content: Content) -> some View {
        content.scaleEffect(x: width, y: height, anchor: anchor).opacity(alpha)
    }
}

struct StatusClipOpen: AnimatableModifier {
    var progress: CGFloat
    let part: EntryMotion.StatusOpenPart
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let pose = EntryMotion.statusOpenPose(progress, part: part)
        content.scaleEffect(x: pose.width, y: pose.height)
            .offset(x: pose.x, y: pose.y).opacity(pose.alpha)
    }
}

struct StatusClipExit: AnimatableModifier {
    var progress: CGFloat
    let control: Bool
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let pose = EntryMotion.statusExitPose(progress, control: control)
        content.scaleEffect(x: pose.width, y: pose.height)
            .offset(x: pose.x).opacity(pose.alpha)
    }
}
