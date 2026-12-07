import SwiftUI
import CommitCore

/// Two boundaries on one track; values are the number of missed habits at each boundary.
struct ThresholdRangeSlider: View {
    @Binding var medium: Int
    @Binding var high: Int
    @State private var upperBound = 10

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width - 24)
            let mediumX = 12 + width * CGFloat(medium) / CGFloat(upperBound)
            let highX = 12 + width * CGFloat(high) / CGFloat(upperBound)
            let centerY = geometry.size.height / 2
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.highMissColor)
                    .frame(width: width, height: 8).offset(x: 12)
                Rectangle().fill(Theme.mediumMissColor)
                    .frame(width: max(0, highX - mediumX), height: 8).offset(x: mediumX)
                Capsule().fill(Theme.lowMissColor)
                    .frame(width: max(0, mediumX - 12), height: 8).offset(x: 12)
                thumb("Medium starts at", value: medium, x: mediumX, y: centerY, width: width, isMedium: true)
                thumb("High starts at", value: high, x: highX, y: centerY, width: width, isMedium: false)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .coordinateSpace(name: "thresholdTrack")
        }
        .onAppear { updateUpperBound() }
    }

    private func thumb(_ label: String, value: Int, x: CGFloat, y: CGFloat, width: CGFloat, isMedium: Bool) -> some View {
        Circle()
            .fill(Theme.background)
            .overlay(Circle().strokeBorder(isMedium ? Theme.mediumMissColor : Theme.highMissColor, lineWidth: 3))
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
            .position(x: x, y: y)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("thresholdTrack"))
                .onChanged { gesture in
                    let fraction = min(1, max(0, (gesture.location.x - 12) / width))
                    setValue(Int((fraction * CGFloat(upperBound)).rounded()), isMedium: isMedium)
                }
                .onEnded { _ in updateUpperBound() })
            .focusable()
            .onMoveCommand { direction in
                if direction == .left { adjust(-1, isMedium: isMedium) }
                if direction == .right { adjust(1, isMedium: isMedium) }
            }
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue("\(value) missed habits")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: adjust(1, isMedium: isMedium)
                case .decrement: adjust(-1, isMedium: isMedium)
                @unknown default: break
                }
            }
    }

    private func setValue(_ value: Int, isMedium: Bool) {
        if isMedium { medium = min(high - 1, max(1, value)) }
        else { high = min(100, max(medium + 1, value)) }
    }

    private func adjust(_ delta: Int, isMedium: Bool) {
        setValue((isMedium ? medium : high) + delta, isMedium: isMedium)
        updateUpperBound()
    }

    private func updateUpperBound() {
        upperBound = max(10, min(100, high + 2))
    }
}
