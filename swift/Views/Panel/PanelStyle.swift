// PanelStyle.swift — Shared metrics, label style, and row tones for the in-game panel
// SPDX-License-Identifier: GPL-3.0+

import SwiftUI

enum PanelMetrics {
    /// Native switch height, used as the reference content height for all main rows.
    static let toggleContentHeight: CGFloat = 31
    static let rowVerticalPadding: CGFloat = 8
    static let rowLeadingPadding: CGFloat = 14
    static let rowTrailingPadding: CGFloat = 11
    /// Main panel row height (toggle height + vertical padding), shared by capsule and secondary radius.
    static let rowHeight: CGFloat = toggleContentHeight + rowVerticalPadding * 2
    static let highlightRadius: CGFloat = rowHeight / 2
    static let iconSide: CGFloat = 22
    static let thumbnailCornerRadius: CGFloat = 16
}

/// Visual state of a panel row. Confirming is the inline "press again" destructive state.
enum PanelRowTone {
    case normal
    case destructive
    case confirming

    var foreground: Color {
        switch self {
        case .normal: return .primary
        case .destructive: return .red
        case .confirming: return .white
        }
    }

    func fill(focused: Bool) -> Color {
        switch self {
        case .normal:
            return focused ? Color.accentColor.opacity(0.22) : .clear
        case .destructive:
            return focused ? Color.red.opacity(0.22) : .clear
        case .confirming:
            return .red
        }
    }

    func stroke(focused: Bool) -> Color {
        switch self {
        case .normal:
            return focused ? .accentColor : .clear
        case .destructive:
            return focused ? .red : .clear
        case .confirming:
            return .clear
        }
    }

    /// Tint drawn behind the row content while the button is pressed.
    var pressedOverlay: Color {
        switch self {
        case .normal: return Color.accentColor.opacity(0.30)
        case .destructive: return Color.red.opacity(0.30)
        case .confirming: return Color.white.opacity(0.18)
        }
    }
}

/// Keeps every row icon centered in the same square so titles line up across items.
struct PanelLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            configuration.icon
                .frame(width: PanelMetrics.iconSide, height: PanelMetrics.iconSide)
            configuration.title
        }
    }
}

enum PanelRowShape {
    case capsule
    case rounded

    var anyShape: AnyShape {
        switch self {
        case .capsule: return AnyShape(Capsule())
        case .rounded: return AnyShape(RoundedRectangle(cornerRadius: PanelMetrics.highlightRadius))
        }
    }
}

/// Fill behind a row. The confirming (destructive armed) state sweeps a solid red fill in from
/// the leading edge instead of just snapping the background color.
private struct PanelRowFill: View {
    let shape: AnyShape
    let tone: PanelRowTone
    let focused: Bool

    var body: some View {
        GeometryReader { proxy in
            let sweep = tone == .confirming ? proxy.size.width : 0
            ZStack(alignment: .leading) {
                shape.fill(tone == .confirming ? Color.clear : tone.fill(focused: focused))
                shape.fill(Color.red)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: sweep, height: proxy.size.height)
                    }
            }
            .animation(.snappy(duration: 0.24, extraBounce: 0.04), value: sweep)
        }
    }
}

/// Touch feedback for a panel row button. The press tint sits behind the label so text stays
/// bright. Press-in, hold, and the brief post-release pulse all drive the same symmetric spring
/// for both the scale and the tint.
private struct PanelButtonStyle: ButtonStyle {
    let focused: Bool
    let tone: PanelRowTone
    let shape: PanelRowShape
    let pulse: Bool

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed || pulse
        let geometry = shape.anyShape

        return configuration.label
            .background {
                ZStack {
                    PanelRowFill(shape: geometry, tone: tone, focused: focused)
                    geometry
                        .fill(tone.pressedOverlay)
                        .opacity(pressed ? 1 : 0)
                }
            }
            .overlay {
                shapeStroke
            }
            .scaleEffect(pressed ? 0.96 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.6), value: pressed)
    }

    @ViewBuilder
    private var shapeStroke: some View {
        switch shape {
        case .capsule:
            Capsule().strokeBorder(tone.stroke(focused: focused), lineWidth: 2)
        case .rounded:
            RoundedRectangle(cornerRadius: PanelMetrics.highlightRadius)
                .strokeBorder(tone.stroke(focused: focused), lineWidth: 2)
        }
    }
}

/// Button wrapper that adds a short press pulse on activation so a quick tap still visibly
/// compresses even if the finger was lifted before the next frame. Controller activation goes
/// through the panel's orchestration code rather than this Button, so pulsing stays touch-only.
struct PanelRowButton<Label: View>: View {
    let focused: Bool
    let tone: PanelRowTone
    let shape: PanelRowShape
    let pulseToken: Int
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    @State private var pulse = false
    @State private var pulseTask: Task<Void, Never>?

    var body: some View {
        Button {
            triggerPulse()
            action()
        } label: {
            label()
        }
        .buttonStyle(PanelButtonStyle(focused: focused, tone: tone, shape: shape, pulse: pulse))
        .onChange(of: pulseToken) { _, newValue in
            if newValue != 0 { triggerPulse() }
        }
    }

    private func triggerPulse() {
        pulseTask?.cancel()
        pulse = true
        pulseTask = Task {
            try? await Task.sleep(for: .milliseconds(110))
            guard !Task.isCancelled else { return }
            pulse = false
        }
    }
}

extension View {
    /// Highlight fill/stroke without extra layout padding.
    func panelHighlight(focused: Bool, shape: PanelRowShape, tone: PanelRowTone = .normal) -> some View {
        self
            .background(PanelRowFill(shape: shape.anyShape, tone: tone, focused: focused))
            .overlay {
                switch shape {
                case .capsule:
                    Capsule().strokeBorder(tone.stroke(focused: focused), lineWidth: 2)
                case .rounded:
                    RoundedRectangle(cornerRadius: PanelMetrics.highlightRadius)
                        .strokeBorder(tone.stroke(focused: focused), lineWidth: 2)
                }
            }
    }

    /// Main-panel row highlight with its standard horizontal inset.
    func panelRowHighlight(_ focused: Bool, shape: PanelRowShape = .capsule, tone: PanelRowTone = .normal) -> some View {
        panelHighlight(focused: focused, shape: shape, tone: tone)
            .padding(.horizontal, 8)
    }
}
