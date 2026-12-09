import MacWheelsCore
import SwiftUI

struct WheelView: View {
    let presentation: WheelRouter.Presentation

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    private var radius: CGFloat { presentation.layout.radius }
    private var scale: CGFloat { radius / WheelLayout.maximumRadius }
    private var selectedAction: MacWheelsCore.Action? {
        presentation.selected.flatMap { presentation.actions[$0] }
    }

    var body: some View {
        ZStack {
            glassSurface
                .shadow(color: .black.opacity(0.17), radius: 12, x: 0, y: 4)

            ForEach(WheelSlot.allCases) { slot in
                sector(slot)
            }

            Circle()
                .fill(.primary.opacity(0.04))
                .overlay {
                    Circle().strokeBorder(.primary.opacity(0.12), lineWidth: 1)
                }
                .frame(
                    width: presentation.layout.innerRadius * 2,
                    height: presentation.layout.innerRadius * 2
                )

            VStack(spacing: 5 * scale) {
                if let selectedAction {
                    Text(selectedAction.wheelLabel)
                        .font(.system(size: 18 * scale, weight: .semibold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .contentTransition(.opacity)
                }
                Text(selectedAction == nil ? "Move to an action" : "Release to run")
                    .font(.system(size: 11 * scale, weight: .medium))
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
            }
            .multilineTextAlignment(.center)
            .frame(width: 123 * scale)
            .animation(.easeInOut(duration: 0.11), value: presentation.selected)
        }
        .frame(width: radius * 2, height: radius * 2)
    }

    @ViewBuilder
    private var glassSurface: some View {
        if reduceTransparency {
            Circle().fill(Color(nsColor: .windowBackgroundColor))
        } else if #available(macOS 26.0, *) {
            Color.clear
                .glassEffect(.clear, in: Circle())
                .background {
                    Circle().fill(colorScheme == .dark ? .black.opacity(0.18) : .white.opacity(0.16))
                }
        } else {
            Circle().fill(.thinMaterial)
        }
    }

    private func sector(_ slot: WheelSlot) -> some View {
        let action = presentation.actions[slot]
        let hasAction = action.map { $0.preset != .none } ?? false
        let selected = presentation.selected == slot
        let shape = WheelSector(slot: slot, innerFraction: presentation.layout.innerRadius / radius)
        let distance = radius * 0.69

        return ZStack {
            shape.fill(.primary.opacity(hasAction ? 0.048 : 0.018))
            shape.fill(.white.opacity(selected ? (colorScheme == .dark ? 0.32 : 0.56) : 0))
            shape.strokeBorder(.black.opacity(selected && colorScheme == .light ? 0.23 : 0), lineWidth: 3)
            shape.strokeBorder(
                selected ? .white.opacity(0.94) : .primary.opacity(hasAction ? 0.12 : 0.07),
                lineWidth: selected ? 1.5 : 0.7
            )

            VStack(spacing: 5 * scale) {
                if let action, hasAction {
                    ActionIcon(
                        preset: action.preset, iconOverride: action.displayIconOverride,
                        applicationURL: action.applicationURL, appIconSize: 20 * scale
                    )
                        .font(.system(size: 18 * scale, weight: .medium))
                    Text(action.wheelLabel)
                        .font(.system(size: 11 * scale, weight: .semibold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                } else {
                    Image(systemName: "minus")
                        .font(.system(size: 18 * scale, weight: .medium))
                }
            }
            .foregroundStyle(hasAction ? Color.primary : Color.secondary.opacity(0.5))
            .scaleEffect(selected && !reduceMotion ? 1.045 : 1)
            .multilineTextAlignment(.center)
            .frame(width: 94 * scale)
            .position(
                x: radius + CGFloat(sin(slot.angle)) * distance,
                y: radius - CGFloat(cos(slot.angle)) * distance
            )
        }
        .animation(.easeInOut(duration: reduceMotion ? 0.08 : 0.14), value: selected)
    }
}

private struct WheelSector: InsettableShape {
    let slot: WheelSlot
    let innerFraction: CGFloat
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) / 2
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outer = radius - insetAmount
        let inner = radius * innerFraction + insetAmount
        let angle = slot.angle - .pi / 2
        let halfAngle = WheelLayout.sectorHalfAngle - Double(insetAmount / max(inner, 1))
        let start = angle - halfAngle
        let end = angle + halfAngle

        return Path { path in
            path.move(to: CGPoint(x: center.x + outer * cos(start), y: center.y + outer * sin(start)))
            path.addArc(center: center, radius: outer, startAngle: .radians(start), endAngle: .radians(end), clockwise: false)
            path.addLine(to: CGPoint(x: center.x + inner * cos(end), y: center.y + inner * sin(end)))
            path.addArc(center: center, radius: inner, startAngle: .radians(end), endAngle: .radians(start), clockwise: true)
            path.closeSubpath()
        }
    }

    func inset(by amount: CGFloat) -> Self {
        var shape = self
        shape.insetAmount += amount
        return shape
    }
}
