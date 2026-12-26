// GamepadObserver.swift — Tracks connected controllers and their UI input
// SPDX-License-Identifier: GPL-3.0+

import GameController
import Observation

/// Actions the in-game panel reacts to. Face-button actions follow the emulator's PS2 button
/// mapping, with the confirm/back pair swapped by the "Confirm Button" preference.
enum GamepadUIAction {
    case up
    case down
    case confirm
    case back
    case save
    case delete
}

/// Observes physical game controllers through GameController: connection state, the Home button,
/// and translated panel-navigation actions.
@Observable
final class GamepadObserver: @unchecked Sendable {
    static let shared = GamepadObserver()

    /// True when at least one physical controller is connected.
    private(set) var isConnected = false

    /// True when at least one connected controller exposes a Home button.
    private(set) var hasHomeButtonController = false

    /// Incremented every time a connected controller's Home button is pressed down.
    private(set) var homePressCount = 0

    /// Last translated UI action and a monotonically increasing counter views can observe.
    private(set) var lastUIAction: GamepadUIAction?
    private(set) var uiActionCount = 0

    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    @ObservationIgnored private var consumedActionCount = -1
    @ObservationIgnored private var dpadVertical: GamepadUIAction?
    @ObservationIgnored private var stickVertical: GamepadUIAction?
    @ObservationIgnored private var navDirection: GamepadUIAction?
    @ObservationIgnored private var navTimer: Timer?

    private init() {
        for controller in GCController.controllers() {
            configure(controller)
        }
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: .GCControllerDidConnect, object: nil, queue: .main
        ) { [weak self] note in
            guard let controller = note.object as? GCController else { return }
            self?.configure(controller)
        })
        observers.append(center.addObserver(
            forName: .GCControllerDidDisconnect, object: nil, queue: .main
        ) { [weak self] _ in
            self?.dpadVertical = nil
            self?.stickVertical = nil
            self?.updateNavigation()
            self?.refresh()
        })
        refresh()
    }

    private func configure(_ controller: GCController) {
        // Deliver input callbacks on the main queue so UI state is only touched there.
        controller.handlerQueue = .main
        let profile = controller.physicalInputProfile

        for (name, button) in profile.buttons {
            if name == GCInputButtonHome { continue }
            guard let sdl = Self.sdlButton(forElementName: name, controller: controller) else { continue }
            button.pressedChangedHandler = { [weak self] _, _, pressed in
                guard pressed else { return }
                self?.handlePhysicalButton(sdl: sdl)
            }
        }

        if let home = profile.buttons[GCInputButtonHome] {
            // Claim the Home button from the system gesture so presses reach the app.
            home.preferredSystemGestureState = .disabled
            home.pressedChangedHandler = { [weak self] _, _, pressed in
                guard pressed else { return }
                self?.homePressCount += 1
            }
        }

        // Panel navigation is always the left stick / D-pad, independent of button remapping.
        if let extended = controller.extendedGamepad {
            extended.dpad.valueChangedHandler = { [weak self] _, _, y in
                self?.dpadVertical = y > 0.5 ? .up : (y < -0.5 ? .down : nil)
                self?.updateNavigation()
            }
            extended.leftThumbstick.valueChangedHandler = { [weak self] _, _, y in
                self?.stickVertical = y > 0.5 ? .up : (y < -0.5 ? .down : nil)
                self?.updateNavigation()
            }
        }

        refresh()
    }

    private func refresh() {
        let controllers = GCController.controllers()
        isConnected = !controllers.isEmpty
        hasHomeButtonController = controllers.contains {
            $0.physicalInputProfile.buttons[GCInputButtonHome] != nil
        }
    }

    // MARK: - UI actions

    /// Translates a physical SDL gamepad button into the PS2 face button it is mapped to, then
    /// applies the confirm-button preference.
    private func handlePhysicalButton(sdl: Int) {
        let cross = Int(iPSX2Bridge.getButtonMapping(4))
        let circle = Int(iPSX2Bridge.getButtonMapping(5))
        let square = Int(iPSX2Bridge.getButtonMapping(6))
        let triangle = Int(iPSX2Bridge.getButtonMapping(7))

        let confirmIsCircle = SettingsStore.shared.confirmButton == .circle
        let confirmSDL = confirmIsCircle ? circle : cross
        let backSDL = confirmIsCircle ? cross : circle

        if sdl == triangle {
            emit(.save)
        } else if sdl == square {
            emit(.delete)
        } else if sdl == confirmSDL {
            emit(.confirm)
        } else if sdl == backSDL {
            emit(.back)
        }
    }

    private func emit(_ action: GamepadUIAction) {
        lastUIAction = action
        uiActionCount += 1
    }

    /// Returns the latest action at most once, so a parent and child panel view observing the
    /// same counter cannot both handle the same press.
    func consumeLastAction() -> GamepadUIAction? {
        guard uiActionCount != consumedActionCount else { return nil }
        consumedActionCount = uiActionCount
        return lastUIAction
    }

    /// Applies auto-repeat to the current vertical navigation direction: one immediate step,
    /// then a 0.35s delay before repeating every 0.1s while held.
    private func updateNavigation() {
        let direction = dpadVertical ?? stickVertical
        guard direction != navDirection else { return }

        navDirection = direction
        navTimer?.invalidate()
        navTimer = nil

        guard let direction else { return }
        emit(direction)

        navTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.navDirection == direction else { return }
                self.emit(direction)
                self.navTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, self.navDirection == direction else { return }
                        self.emit(direction)
                    }
                }
            }
        }
    }

    /// Reverse of the SDL button indices used by the emulator's button-mapping settings. Must
    /// mirror SDL_mfijoystick.m: Nintendo-layout controllers swap A/B and X/Y so that SDL sees
    /// physical PS positions rather than the printed labels.
    private static func sdlButton(forElementName name: String, controller: GCController) -> Int? {
        let category = controller.productCategory
        let hasNintendoButtons = category == "Switch Pro Controller"
            || category == "Nintendo Switch Joy-Con (L/R)"
        let isSingleJoyCon = category == "Nintendo Switch Joy-Con (L)"
            || category == "Nintendo Switch Joy-Con (R)"

        switch name {
        case GCInputButtonA:
            return hasNintendoButtons ? 1 : 0
        case GCInputButtonB:
            if hasNintendoButtons { return 0 }
            return isSingleJoyCon ? 2 : 1
        case GCInputButtonX:
            if hasNintendoButtons { return 3 }
            return isSingleJoyCon ? 1 : 2
        case GCInputButtonY:
            return hasNintendoButtons ? 2 : 3
        case GCInputButtonOptions: return 4
        case GCInputButtonHome: return 5
        case GCInputButtonMenu: return 6
        case GCInputLeftThumbstickButton: return 7
        case GCInputRightThumbstickButton: return 8
        case GCInputLeftShoulder: return 9
        case GCInputRightShoulder: return 10
        case GCInputButtonShare: return 15
        default: return nil
        }
    }
}
