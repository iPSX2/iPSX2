// GamePanelView.swift — In-game side panel UI (main page + Save States page container)
// SPDX-License-Identifier: GPL-3.0+

import SwiftUI

enum GamePanelPage {
    case main
    case saveStates
}

enum PanelItem: String {
    case resume
    case restart
    case exit
    case backToLibrary
    case quickLoad
    case quickSave
    case saveStates
    case fastForward
    case slowMotion
    case virtualPad
    case fullScreen
    case osd
}

/// Presentation-only view for the in-game side panel. Gameplay orchestration (pause, actions,
/// controller routing, focus persistence) stays in `GameScreenView`.
struct GamePanelView: View {
    @Binding var panelPage: GamePanelPage
    @Binding var mainFocus: PanelItem
    @Binding var saveFocusSlot: Int

    let width: CGFloat
    let topInset: CGFloat
    let bottomInset: CGFloat
    let isLandscape: Bool
    let items: [PanelItem]
    let focusedItem: PanelItem
    let banner: String?
    let limiter: iPSX2LimiterMode
    let controllerConnected: Bool
    let confirmButton: ConfirmButton
    let armedItem: PanelItem?
    let controllerPulseItem: PanelItem?
    let controllerPulseNonce: Int
    let osdOn: Binding<Bool>
    let padVisible: Binding<Bool>
    let fullScreen: Binding<Bool>

    let onFocus: (PanelItem) -> Void
    let onCancelArmed: () -> Void
    let onClose: () -> Void
    let onBackToMain: () -> Void
    let onSetLimiter: (iPSX2LimiterMode) -> Void
    let onAction: (PanelItem) -> Void
    let onLoaded: () -> Void

    @State private var destructiveFrames: [PanelItem: CGRect] = [:]
    @State private var saveCancelToken = 0

    private var confirmSymbol: String {
        confirmButton == .circle ? "circle" : "xmark"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            pageContent
        }
        .frame(width: width, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .coordinateSpace(name: "panel")
        .ignoresSafeArea()
    }

    private var header: some View {
        HStack(spacing: 4) {
            if panelPage == .saveStates {
                Button {
                    onBackToMain()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                .transition(.blurReplace)
            }
            ZStack(alignment: .leading) {
                if panelPage == .saveStates {
                    Text("Save States")
                        .font(.title3.weight(.semibold))
                        .transition(.blurReplace)
                } else {
                    Text("Menu")
                        .font(.title3.weight(.semibold))
                        .padding(.leading, 8)
                        .transition(.blurReplace)
                }
            }
            Spacer(minLength: 0)
            Button {
                onClose()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close Menu")
        }
        .frame(height: 44)
        .padding(.horizontal, 8)
        .padding(.top, topInset + 12)
        .padding(.bottom, 8)
        .contentShape(Rectangle())
        .animation(.smooth(duration: 0.28), value: panelPage)
        .simultaneousGesture(
            SpatialTapGesture(coordinateSpace: .named("panel"))
                .onEnded { _ in
                    // Touching any non-row header area cancels an armed confirmation.
                    onCancelArmed()
                    saveCancelToken += 1
                }
        )
    }

    private var pageContent: some View {
        ZStack(alignment: .topLeading) {
            if panelPage == .saveStates {
                SaveStatePanelView(
                    focusSlot: $saveFocusSlot,
                    bottomInset: bottomInset,
                    cancelToken: saveCancelToken,
                    onLoaded: onLoaded,
                    onBack: onBackToMain
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                mainPanelList
                    .overlay(alignment: .top) {
                        if let banner {
                            Text(banner)
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(.thinMaterial, in: Capsule())
                                .transition(.move(edge: .top).combined(with: .opacity))
                                .padding(.top, 4)
                        }
                    }
                    .animation(.snappy, value: banner)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .animation(.smooth(duration: 0.28), value: panelPage)
    }

    private var mainPanelList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(items, id: \.self) { item in
                        if Self.shouldInsertDivider(before: item) {
                            sectionDivider
                        }
                        mainRow(item, focused: controllerConnected && focusedItem == item)
                            .id(item)
                    }
                }
                .padding(.bottom, bottomInset + 16)
            }
            .onAppear {
                DispatchQueue.main.async {
                    proxy.scrollTo(focusedItem, anchor: .center)
                }
            }
            .onChange(of: mainFocus) { _, newValue in
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo(newValue, anchor: .center)
                }
            }
        }
        .simultaneousGesture(
            SpatialTapGesture(coordinateSpace: .named("panel"))
                .onEnded { value in
                    guard let armedItem, let frame = destructiveFrames[armedItem] else { return }
                    if !frame.contains(value.location) {
                        onCancelArmed()
                    }
                }
        )
        .animation(.snappy(duration: 0.24, extraBounce: 0.04), value: armedItem)
    }

    private static func shouldInsertDivider(before item: PanelItem) -> Bool {
        item == .quickLoad || item == .fastForward || item == .virtualPad
    }

    @ViewBuilder
    private func mainRow(_ item: PanelItem, focused: Bool) -> some View {
        switch item {
        case .resume:
            actionRow("Resume", systemImage: "play.fill", focused: focused, pulseToken: rowPulseToken(.resume)) {
                onAction(.resume)
            }
        // Several settings only take effect on a fresh boot. Without this the only way to
        // get one was to leave the game, stop the VM and start it again from the library.
        case .restart:
            destructiveRow("Restart", systemImage: "arrow.clockwise", item: .restart, armedVerb: "restart", focused: focused)
        case .exit:
            destructiveRow("Quit Game", systemImage: "power", item: .exit, armedVerb: "quit", focused: focused)
        case .backToLibrary:
            actionRow("Back to Library", systemImage: "list.bullet", focused: focused, pulseToken: rowPulseToken(.backToLibrary)) {
                onAction(.backToLibrary)
            }
        // [S2] Quick slot 1 is here so the common case is one tap without opening a page;
        // the Save States page is for choosing a slot and seeing thumbnails.
        case .quickLoad:
            actionRow("Quick Load", systemImage: "tray.and.arrow.down", focused: focused, pulseToken: rowPulseToken(.quickLoad)) {
                onAction(.quickLoad)
            }
        case .quickSave:
            actionRow("Quick Save", systemImage: "tray.and.arrow.up", focused: focused, pulseToken: rowPulseToken(.quickSave)) {
                onAction(.quickSave)
            }
        case .saveStates:
            actionRow("Save States…", systemImage: "square.stack", focused: focused, pulseToken: rowPulseToken(.saveStates)) {
                onAction(.saveStates)
            }
        // [SPEED] Fast-forward and slow-motion are toggles rather than a picker: during play
        // you want one tap to go fast and one tap to come back, not a menu of four modes.
        // Selecting one clears the other, since the limiter holds a single mode.
        case .fastForward:
            toggleRow("Fast Forward", systemImage: "forward.fill", isOn: focusing(.fastForward, Binding(
                get: { limiter == .turbo },
                set: { on in onSetLimiter(on ? .turbo : .normal) }
            )), focused: focused)
        case .slowMotion:
            toggleRow("Slow Motion", systemImage: "backward.fill", isOn: focusing(.slowMotion, Binding(
                get: { limiter == .slowMotion },
                set: { on in onSetLimiter(on ? .slowMotion : .normal) }
            )), focused: focused)
        case .virtualPad:
            toggleRow("Virtual Pad", systemImage: "gamecontroller", isOn: focusing(.virtualPad, padVisible), focused: focused)
        case .fullScreen:
            toggleRow("Full Screen", systemImage: "arrow.up.left.and.arrow.down.right", isOn: focusing(.fullScreen, fullScreen), focused: focused)
        // Turning the overlay back on restores whatever preset was last chosen in Settings,
        // rather than dropping to Simple and quietly discarding the user's selection.
        case .osd:
            toggleRow("OSD", systemImage: "speedometer", isOn: focusing(.osd, osdOn), focused: focused)
        }
    }

    private func destructiveRow(_ title: String, systemImage: String, item: PanelItem, armedVerb: String, focused: Bool) -> some View {
        let armed = armedItem == item
        let displayTitle = armed
            ? (controllerConnected ? "Press again to \(armedVerb)" : "Tap again to \(armedVerb)")
            : title
        let displayIcon = armed && controllerConnected ? confirmSymbol : systemImage

        return actionRow(displayTitle, systemImage: displayIcon, focused: focused, tone: armed ? .confirming : .destructive, pulseToken: rowPulseToken(item)) {
            onAction(item)
        }
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named("panel"))
        } action: { frame in
            destructiveFrames[item] = frame
        }
    }

    private func focusing(_ item: PanelItem, _ binding: Binding<Bool>) -> Binding<Bool> {
        Binding(
            get: { binding.wrappedValue },
            set: { newValue in
                onFocus(item)
                onCancelArmed()
                binding.wrappedValue = newValue
            }
        )
    }

    private func toggleRow(_ title: String, systemImage: String, isOn: Binding<Bool>, focused: Bool) -> some View {
        Toggle(isOn: isOn) {
            Label(title, systemImage: systemImage)
                .labelStyle(PanelLabelStyle())
        }
        .toggleStyle(.switch)
        .padding(.leading, PanelMetrics.rowLeadingPadding)
        .padding(.trailing, PanelMetrics.rowTrailingPadding)
        .frame(maxWidth: .infinity, minHeight: PanelMetrics.rowHeight, maxHeight: PanelMetrics.rowHeight)
        .panelRowHighlight(focused)
    }

    private func rowPulseToken(_ item: PanelItem) -> Int {
        controllerPulseItem == item ? controllerPulseNonce : 0
    }

    private func actionRow(_ title: String, systemImage: String, focused: Bool, tone: PanelRowTone = .normal, pulseToken: Int = 0, action: @escaping () -> Void) -> some View {
        PanelRowButton(focused: focused, tone: tone, shape: .capsule, pulseToken: pulseToken, action: action) {
            ZStack(alignment: .leading) {
                Label(title, systemImage: systemImage)
                    .labelStyle(PanelLabelStyle())
                    .id("\(title)|\(systemImage)")
                    .transition(.blurReplace)
            }
            .fontWeight(tone == .confirming ? .semibold : .regular)
            .foregroundStyle(tone.foreground)
            .frame(maxWidth: .infinity, minHeight: PanelMetrics.toggleContentHeight, alignment: .leading)
            .padding(.leading, PanelMetrics.rowLeadingPadding)
            .padding(.trailing, PanelMetrics.rowTrailingPadding)
            .frame(maxWidth: .infinity, minHeight: PanelMetrics.rowHeight, maxHeight: PanelMetrics.rowHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .padding(.horizontal, 8)
    }

    private var sectionDivider: some View {
        Divider()
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
    }
}
