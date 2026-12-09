import SwiftUI
import CommitCore

extension View {
    func commitAppearance() -> some View {
        tint(Theme.accent)
            .foregroundStyle(Theme.foreground)
            .preferredColorScheme(.dark)
    }

    func commitCanvas() -> some View {
        background(Theme.background.ignoresSafeArea())
    }

    func commitScrollBackground() -> some View {
        scrollContentBackground(.hidden)
            .commitCanvas()
    }

    func commitSecondaryButton() -> some View {
        buttonStyle(.bordered)
            .tint(Theme.foreground)
    }

    func surface(cornerRadius: CGFloat = 12, opacity: Double = 0.08) -> some View {
        background(Theme.foreground.opacity(opacity), in: RoundedRectangle(cornerRadius: cornerRadius))
    }
}

struct HabitIcon: View {
    let systemName: String
    let isCompleted: Bool

    var body: some View {
        Image(systemName: systemName)
            .foregroundStyle(isCompleted ? Theme.accent : Theme.foreground)
    }
}

struct HabitCompletionSymbol: View {
    let done: Bool

    var body: some View {
        Image(systemName: done ? "checkmark.circle.fill" : "circle")
            .symbolRenderingMode(.palette)
            .foregroundStyle(done ? Theme.foreground : Theme.foreground.opacity(0.45), Theme.accent)
    }
}
