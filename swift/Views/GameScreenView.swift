// GameScreenView.swift — Unified game screen (Metal + Virtual Pad + Menu)
// SPDX-License-Identifier: GPL-3.0+

import SwiftUI

struct GameScreenView: View {
    @State private var appState = AppState.shared
    @State private var settings = SettingsStore.shared
    @State private var gamepad = GamepadObserver.shared
    @State private var showPanel = false
    @State private var panelPage: GamePanelPage = .main
    @State private var mainFocus: PanelItem = .resume
    @State private var saveFocusSlot = 1
    @State private var limiter: iPSX2LimiterMode = .normal
    @State private var isLandscapeNow = false
    @State private var panelBanner: String? = nil
    @State private var quickLoadPending = false
    @State private var armedMainItem: PanelItem? = nil
    @State private var controllerPulseItem: PanelItem? = nil
    @State private var controllerPulseNonce = 0
    /// What the OSD toggle comes back to. Seeded from the stored preset on appear so that a
    /// session which starts with the overlay off still has something to restore.
    @State private var lastOsdPreset: OsdPreset = .simple

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            let panelWidth = min(300, geo.size.width * 0.75)
            let panelItems = mainItems(isLandscape: isLandscape)

            ZStack(alignment: .trailing) {
                if isLandscape {
                    // Landscape: always use full screen area for Metal + pad
                    // so that pad coordinates match the layout editor exactly.
                    ZStack {
                        MetalGameView()
                        if settings.padVisible {
                            VirtualControllerView(isLandscape: true)
                        }
                        menuOverlay(isLandscape: true)
                    }
                    .ignoresSafeArea()  // Always fullscreen layout in landscape
                } else {
                    // Portrait: Metal top half, pad bottom half, within safe area
                    VStack(spacing: 0) {
                        MetalGameView()
                            .frame(height: geo.size.height / 2)
                        if settings.padVisible {
                            VirtualControllerView()
                                .frame(height: geo.size.height / 2)
                        } else {
                            Spacer()
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        menuOverlay(isLandscape: false)
                    }
                }

                if showPanel {
                    // Dim the whole game area (including the virtual pad) and close on tap.
                    Color.black.opacity(0.2)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture { closePanel() }
                        .transition(.opacity)
                        .zIndex(1)

                    Color.black.opacity(0.5)
                        .padding([.vertical, .trailing], -100)
                        .blur(radius: 50)
                        .frame(width: panelWidth)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                        .zIndex(2)

                    GamePanelView(
                        panelPage: $panelPage,
                        mainFocus: $mainFocus,
                        saveFocusSlot: $saveFocusSlot,
                        width: panelWidth,
                        topInset: geo.safeAreaInsets.top,
                        bottomInset: geo.safeAreaInsets.bottom,
                        isLandscape: isLandscape,
                        items: panelItems,
                        focusedItem: resolvedMainFocus(in: panelItems),
                        banner: panelBanner,
                        limiter: limiter,
                        controllerConnected: gamepad.isConnected,
                        confirmButton: settings.confirmButton,
                        armedItem: armedMainItem,
                        controllerPulseItem: controllerPulseItem,
                        controllerPulseNonce: controllerPulseNonce,
                        osdOn: osdBinding,
                        padVisible: $settings.padVisible,
                        fullScreen: $settings.fullScreen,
                        onFocus: { item in
                            if gamepad.isConnected { mainFocus = item }
                        },
                        onCancelArmed: { cancelArmedMain() },
                        onClose: { closePanel() },
                        onBackToMain: { backToMainPanel() },
                        onSetLimiter: { setLimiter($0) },
                        onAction: { performMainItem($0) },
                        onLoaded: { closePanel() }
                    )
                    .transition(PanelTransition())
                    .zIndex(3)
                }
            }
            .animation(.smooth(), value: showPanel)
            .onChange(of: geo.size, initial: true) { _, newSize in
                isLandscapeNow = newSize.width > newSize.height
            }
        }
        .onChange(of: settings.fullScreen) { _, newValue in
            iPSX2Bridge.setFullScreen(newValue)
        }
        .onChange(of: showPanel) { _, _ in
            syncPausedState()
        }
        .onChange(of: gamepad.homePressCount) { _, _ in
            togglePanelFromGamepad()
        }
        .onChange(of: gamepad.uiActionCount) { _, _ in
            handleGamepadAction()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("iPSX2SaveStateSaved"))) { _ in
            guard showPanel, panelPage == .main else { return }
            flashBanner("Saved")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("iPSX2SaveStateLoaded"))) { note in
            guard quickLoadPending else { return }
            quickLoadPending = false
            let ok = (note.userInfo?["success"] as? NSNumber)?.boolValue ?? false
            guard showPanel, panelPage == .main else { return }
            if ok {
                closePanel()
            } else {
                flashBanner("Load failed")
            }
        }
        .onAppear {
            limiter = iPSX2Bridge.limiterMode()
            if settings.osdPreset != .off { lastOsdPreset = settings.osdPreset }
            iPSX2Bridge.setFullScreen(settings.fullScreen)
            syncPausedState()
        }
        .onChange(of: settings.osdPreset) { _, newValue in
            if newValue != .off { lastOsdPreset = newValue }
        }
    }

    private func menuOverlay(isLandscape: Bool) -> some View {
        VStack {
            // A controller with a Home button opens the panel with it, so the on-screen
            // button would be redundant. Controllers without Home keep the button.
            let showMenu = !gamepad.hasHomeButtonController && !showPanel
            HStack {
                Spacer()
                if showMenu {
                    menuButton
                        .transition(.scale(0.7).combined(with: .opacity))
                }
            }
            .padding(.top, isLandscape ? 8 : 4)
            .padding(.trailing, isLandscape ? 8 : 4)
            .animation(.smooth, value: showMenu)
            Spacer()
        }
    }

    private var menuButton: some View {
        Button {
            openPanel()
        } label: {
            Image(systemName: "ellipsis.circle.fill")
                .font(.title2)
                .foregroundStyle(.white.opacity(0.5))
                .frame(width: 44, height: 44)
                .background(.black.opacity(0.15), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Menu")
    }

    // MARK: - Side panel state

    /// The emulator pause state is derived solely from the UI: the game is paused exactly when
    /// the panel is on screen, and running otherwise.
    private func syncPausedState() {
        iPSX2Bridge.setPaused(showPanel)
    }

    private func openPanel() {
        guard !showPanel else { return }
        panelPage = .main
        armedMainItem = nil
        let items = mainItems(isLandscape: isLandscapeNow)
        mainFocus = resolvedMainFocus(in: items)
        showPanel = true
    }

    private func closePanel() {
        guard showPanel else { return }
        armedMainItem = nil
        // Buttons held for panel navigation (e.g. Circle on Resume) must not leak into the game.
        iPSX2Bridge.suppressGamepadUntilRelease()
        showPanel = false
        panelPage = .main
    }

    private func backToMainPanel() {
        armedMainItem = nil
        panelPage = .main
    }

    private func cancelArmedMain() {
        guard armedMainItem != nil else { return }
        withAnimation(.snappy(duration: 0.2)) {
            armedMainItem = nil
        }
    }

    private func togglePanelFromGamepad() {
        if showPanel {
            closePanel()
        } else {
            openPanel()
        }
    }

    private func setLimiter(_ mode: iPSX2LimiterMode) {
        iPSX2Bridge.setLimiterMode(mode)
        limiter = mode
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    // MARK: - Main panel items

    private func mainItems(isLandscape: Bool) -> [PanelItem] {
        var items: [PanelItem] = [.resume]
        if appState.runningGamePath != nil, appState.runningGameName != nil {
            items.append(.restart)
        }
        items += [.exit, .backToLibrary, .quickLoad, .quickSave, .saveStates, .fastForward, .slowMotion, .virtualPad]
        if isLandscape { items.append(.fullScreen) }
        items.append(.osd)
        return items
    }

    private func resolvedMainFocus(in items: [PanelItem]) -> PanelItem {
        items.contains(mainFocus) ? mainFocus : (items.first ?? .resume)
    }

    private var osdBinding: Binding<Bool> {
        Binding(
            get: { settings.osdPreset != .off },
            set: { on in settings.osdPreset = on ? lastOsdPreset : .off }
        )
    }

    private func performMainItem(_ item: PanelItem) {
        if gamepad.isConnected {
            mainFocus = item
        }
        let destructive = item == .restart || item == .exit
        if destructive {
            if armedMainItem == item {
                armedMainItem = nil
                executeDestructive(item)
            } else {
                withAnimation(.snappy(duration: 0.2)) {
                    armedMainItem = item
                }
            }
            return
        }

        armedMainItem = nil
        switch item {
        case .resume:
            closePanel()
        case .restart, .exit:
            break
        case .backToLibrary:
            closePanel()
            appState.returnToMenu()
        case .quickLoad:
            quickLoadPending = true
            iPSX2Bridge.loadState(fromSlot: 1, backup: false)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .quickSave:
            iPSX2Bridge.saveState(toSlot: 1)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .saveStates:
            panelPage = .saveStates
        case .fastForward:
            setLimiter(limiter == .turbo ? .normal : .turbo)
        case .slowMotion:
            setLimiter(limiter == .slowMotion ? .normal : .slowMotion)
        case .virtualPad:
            settings.padVisible.toggle()
        case .fullScreen:
            settings.fullScreen.toggle()
        case .osd:
            osdBinding.wrappedValue.toggle()
        }
    }

    private func executeDestructive(_ item: PanelItem) {
        switch item {
        case .restart:
            if let path = appState.runningGamePath, let title = appState.runningGameName {
                closePanel()
                appState.shutdownAndBoot(path: path, title: title)
            }
        case .exit:
            quitGame()
        default:
            break
        }
    }

    private func quitGame() {
        armedMainItem = nil
        closePanel()
        iPSX2Bridge.requestVMStop()
        appState.runningGameName = nil
        appState.runningGamePath = nil
        appState.returnToMenu()
    }

    private func handleGamepadAction() {
        guard showPanel, panelPage == .main else { return }
        guard let action = gamepad.consumeLastAction() else { return }

        let items = mainItems(isLandscape: isLandscapeNow)
        guard !items.isEmpty else { return }
        let current = resolvedMainFocus(in: items)
        let index = items.firstIndex(of: current) ?? 0

        switch action {
        case .up:
            cancelArmedMain()
            mainFocus = items[(index - 1 + items.count) % items.count]
        case .down:
            cancelArmedMain()
            mainFocus = items[(index + 1) % items.count]
        case .confirm:
            mainFocus = current
            controllerPulseItem = current
            controllerPulseNonce += 1
            performMainItem(current)
        case .back:
            if armedMainItem != nil {
                cancelArmedMain()
            } else {
                closePanel()
            }
        case .save, .delete:
            break
        }
    }

    private func flashBanner(_ text: String) {
        panelBanner = text
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            if panelBanner == text { panelBanner = nil }
        }
    }
}

private struct PanelTransition: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        let isIdentity = phase == .identity
        content
            .offset(x: isIdentity ? 0 : 150)
            .opacity(isIdentity ? 1 : 0)
            .blur(radius: isIdentity ? 0 : 5)
            .scaleEffect(isIdentity ? 1 : 0.9)
    }
}
