// SaveStateView.swift — Save States page inside the in-game side panel
// SPDX-License-Identifier: GPL-3.0+

import SwiftUI

struct SaveStateSlot: Identifiable {
    let index: Int
    let exists: Bool
    let date: Date?
    let screenshot: UIImage?
    let hasBackup: Bool

    var id: Int { index }

    init(_ d: [String: Any]) {
        index      = (d["index"] as? NSNumber)?.intValue ?? 0
        exists     = (d["exists"] as? NSNumber)?.boolValue ?? false
        date       = d["date"] as? Date
        hasBackup  = (d["hasBackup"] as? NSNumber)?.boolValue ?? false
        if let data = d["screenshot"] as? Data {
            screenshot = UIImage(data: data)
        } else {
            screenshot = nil
        }
    }
}

enum SaveStateMode: String, CaseIterable {
    case load = "Load"
    case save = "Save"
}

/// The Save States page shown as a secondary view inside the in-game side panel. Touch keeps the
/// Load/Save mode picker and context menu; a connected controller drives it with direct buttons.
struct SaveStatePanelView: View {
    private enum ArmedSaveAction: Equatable {
        case overwrite(Int)
        case delete(Int)

        var slotIndex: Int {
            switch self {
            case .overwrite(let index), .delete(let index): return index
            }
        }
    }

    @Binding var focusSlot: Int
    let bottomInset: CGFloat
    let cancelToken: Int
    let onLoaded: () -> Void
    let onBack: () -> Void

    @State private var slots: [SaveStateSlot] = []
    @State private var mode: SaveStateMode = .load
    @State private var armedAction: ArmedSaveAction? = nil
    @State private var rowFrames: [Int: CGRect] = [:]
    @State private var controllerPulseSlot: Int? = nil
    @State private var controllerPulseNonce = 0
    @State private var banner: String? = nil
    @State private var gamepad = GamepadObserver.shared
    @State private var settings = SettingsStore.shared

    private static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    private static let absolute: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    var body: some View {
        Group {
            if !iPSX2Bridge.canUseSaveStates() {
                unavailable
            } else {
                content
            }
        }
        .onAppear(perform: reload)
        .onChange(of: gamepad.uiActionCount) { _, _ in
            handleAction(gamepad.consumeLastAction())
        }
        .onChange(of: cancelToken) { _, _ in
            disarm()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("iPSX2SaveStateSaved"))) { _ in
            reload()
            flash("Saved")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("iPSX2SaveStateLoaded"))) { note in
            let ok = (note.userInfo?["success"] as? NSNumber)?.boolValue ?? false
            if ok {
                onLoaded()
            } else {
                flash("Load failed")
            }
        }
    }

    private var content: some View {
        VStack(spacing: 10) {
            Picker("Mode", selection: $mode) {
                ForEach(SaveStateMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(slots) { slot in
                            slotRow(slot)
                                .id(slot.index)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 4)
                }
                .onAppear {
                    DispatchQueue.main.async {
                        proxy.scrollTo(focusSlot, anchor: .center)
                    }
                }
                .onChange(of: focusSlot) { _, newValue in
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(newValue, anchor: .center)
                    }
                }
            }

            tips
                .padding(.horizontal, 16)
                .padding(.bottom, bottomInset + 12)
        }
        .padding(.top, 4)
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
        .animation(.snappy(duration: 0.24, extraBounce: 0.04), value: armedAction)
        .simultaneousGesture(
            SpatialTapGesture(coordinateSpace: .named("panel"))
                .onEnded { value in
                    guard let armedAction, let frame = rowFrames[armedAction.slotIndex] else { return }
                    if !frame.contains(value.location) {
                        disarm()
                    }
                }
        )
    }

    private var tips: some View {
        VStack(spacing: 4) {
            // Touch instructions stay visible even while a controller is connected, and
            // long-press stays available in both Load and Save modes.
            Text((mode == .load ? "Tap a slot to load it." : "Tap a slot to save into it.")
                 + " Touch and hold for more.")
            if gamepad.isConnected {
                controllerHint
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }

    private var controllerHint: Text {
        let confirmIsCircle = settings.confirmButton == .circle
        let confirmSymbol = confirmIsCircle ? "circle" : "xmark"
        let backSymbol = confirmIsCircle ? "xmark" : "circle"
        return Text("\(Image(systemName: confirmSymbol)) Load · \(Image(systemName: "triangle")) Save · \(Image(systemName: "square")) Delete · \(Image(systemName: backSymbol)) Back")
    }

    private func slotRow(_ slot: SaveStateSlot) -> some View {
        let enabled = (mode == .save) || slot.exists
        let focused = gamepad.isConnected && focusSlot == slot.index
        let armed = armedAction?.slotIndex == slot.index

        return PanelRowButton(
            focused: armed || focused,
            tone: armed ? .confirming : .normal,
            shape: .rounded,
            pulseToken: controllerPulseSlot == slot.index ? controllerPulseNonce : 0,
            action: { tap(slot) }
        ) {
            ZStack(alignment: .leading) {
                if armed, let armedAction {
                    Label(armedTitle(armedAction), systemImage: armedIcon(armedAction))
                        .labelStyle(PanelLabelStyle())
                        .font(.body.weight(.semibold))
                        .foregroundStyle(PanelRowTone.confirming.foreground)
                        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                        .transition(.blurReplace)
                } else {
                    HStack(spacing: 12) {
                        Text("\(slot.index)")
                            .font(.headline.monospacedDigit())
                            .frame(width: 22, alignment: .leading)

                        VStack(alignment: .leading, spacing: 2) {
                            if slot.exists, let date = slot.date {
                                Text(Self.absolute.string(from: date))
                                    .font(.caption.weight(.medium))
                                    .monospacedDigit()
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                Text(Self.relative.localizedString(for: date, relativeTo: Date()))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            } else {
                                Text("Empty")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        thumbnail(slot)
                    }
                    .transition(.blurReplace)
                }
            }
            .opacity(armed ? 1 : (enabled ? 1.0 : 0.4))
            .padding(8)
            .padding(.leading, 4)
            .contentShape(Rectangle())
        }
        .disabled(!enabled && !armed)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named("panel"))
        } action: { frame in
            rowFrames[slot.index] = frame
        }
        .contextMenu {
            if slot.exists {
                Button {
                    if gamepad.isConnected { focusSlot = slot.index }
                    disarm()
                    iPSX2Bridge.loadState(fromSlot: Int32(slot.index), backup: false)
                    haptic(.medium)
                } label: { Label("Load", systemImage: "tray.and.arrow.down") }

                Button {
                    arm(.overwrite(slot.index))
                } label: { Label("Overwrite", systemImage: "tray.and.arrow.up") }

                if slot.hasBackup {
                    Button {
                        if gamepad.isConnected { focusSlot = slot.index }
                        disarm()
                        iPSX2Bridge.loadState(fromSlot: Int32(slot.index), backup: true)
                        haptic(.medium)
                    } label: { Label("Load Backup", systemImage: "clock.arrow.circlepath") }
                }

                Divider()
                Button(role: .destructive) {
                    arm(.delete(slot.index))
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            } else {
                Button {
                    if gamepad.isConnected { focusSlot = slot.index }
                    disarm()
                    save(slot.index)
                } label: { Label("Save Here", systemImage: "tray.and.arrow.up") }
            }
        }
        .accessibilityLabel(slot.exists
            ? "Slot \(slot.index), saved \(slot.date.map { Self.relative.localizedString(for: $0, relativeTo: Date()) } ?? "")"
            : "Slot \(slot.index), empty")
    }

    private func armedTitle(_ action: ArmedSaveAction) -> String {
        let verb: String
        switch action {
        case .overwrite: verb = "overwrite"
        case .delete: verb = "delete"
        }
        return gamepad.isConnected ? "Press again to \(verb)" : "Tap again to \(verb)"
    }

    private func armedIcon(_ action: ArmedSaveAction) -> String {
        if gamepad.isConnected {
            switch action {
            case .overwrite: return "triangle"
            case .delete: return "square"
            }
        }
        switch action {
        case .overwrite: return "tray.and.arrow.up"
        case .delete: return "trash"
        }
    }

    private func thumbnail(_ slot: SaveStateSlot) -> some View {
        ZStack {
            if let img = slot.screenshot {
                Image(uiImage: img).resizable().aspectRatio(contentMode: .fill)
            } else if slot.exists {
                // A state written before thumbnails existed. It is perfectly loadable, so
                // it must not look like an empty slot — solid fill and a document icon,
                // not the dashed "nothing here" box.
                RoundedRectangle(cornerRadius: PanelMetrics.thumbnailCornerRadius)
                    .fill(.quaternary)
                    .overlay {
                        Image(systemName: "doc.fill")
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
            } else {
                RoundedRectangle(cornerRadius: PanelMetrics.thumbnailCornerRadius)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5]))
                    .foregroundStyle(.tertiary)
                    .overlay {
                        Image(systemName: mode == .save ? "plus" : "square.slash")
                            .font(.body)
                            .foregroundStyle(.tertiary)
                    }
            }
        }
        .frame(width: 96, height: 54)
        .clipShape(RoundedRectangle(cornerRadius: PanelMetrics.thumbnailCornerRadius))
    }

    private var unavailable: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray.slash").font(.system(size: 40)).foregroundStyle(.secondary)
            Text("Save States Unavailable").font(.headline)
            Text("Start a game with a readable disc serial to use save state slots.")
                .font(.footnote).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Touch actions

    private func tap(_ slot: SaveStateSlot) {
        if gamepad.isConnected {
            focusSlot = slot.index
        }
        if let armed = armedAction, armed.slotIndex == slot.index {
            confirm(armed)
            return
        }
        disarm()
        switch mode {
        case .load:
            guard slot.exists else { return }
            iPSX2Bridge.loadState(fromSlot: Int32(slot.index), backup: false)
            haptic(.medium)
        case .save:
            if slot.exists {
                arm(.overwrite(slot.index))
            } else {
                save(slot.index)
            }
        }
    }

    private func arm(_ action: ArmedSaveAction) {
        if gamepad.isConnected {
            focusSlot = action.slotIndex
        }
        withAnimation(.snappy(duration: 0.24, extraBounce: 0.04)) {
            armedAction = action
        }
    }

    private func disarm() {
        guard armedAction != nil else { return }
        withAnimation(.snappy(duration: 0.2)) {
            armedAction = nil
        }
    }

    private func confirm(_ action: ArmedSaveAction) {
        withAnimation(.snappy(duration: 0.2)) {
            armedAction = nil
        }
        switch action {
        case .overwrite(let index):
            save(index)
        case .delete(let index):
            _ = iPSX2Bridge.deleteState(inSlot: Int32(index))
            reload()
            haptic(.rigid)
        }
    }

    private func save(_ index: Int) {
        iPSX2Bridge.saveState(toSlot: Int32(index))
        haptic(.medium)
    }

    private func reload() {
        slots = iPSX2Bridge.saveStateSlots().map { SaveStateSlot($0) }
        if !slots.isEmpty && !slots.contains(where: { $0.index == focusSlot }) {
            focusSlot = slots[0].index
        }
    }

    private func flash(_ text: String) {
        banner = text
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            if banner == text { banner = nil }
        }
    }

    private func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    // MARK: - Controller actions

    private func triggerControllerPulse(_ slotIndex: Int) {
        controllerPulseSlot = slotIndex
        controllerPulseNonce += 1
    }

    private func handleAction(_ action: GamepadUIAction?) {
        guard let action else { return }

        if let armed = armedAction {
            switch action {
            case .save:
                if case .overwrite = armed {
                    triggerControllerPulse(armed.slotIndex)
                    confirm(armed)
                    return
                }
            case .delete:
                if case .delete = armed {
                    triggerControllerPulse(armed.slotIndex)
                    confirm(armed)
                    return
                }
            case .back:
                disarm()
                return
            default:
                break
            }
            disarm()
        }

        if action == .back {
            onBack()
            return
        }
        guard !slots.isEmpty else { return }

        switch action {
        case .up:
            moveFocus(-1)
        case .down:
            moveFocus(1)
        case .confirm:
            guard let slot = focusedSlot, slot.exists else { return }
            triggerControllerPulse(slot.index)
            iPSX2Bridge.loadState(fromSlot: Int32(slot.index), backup: false)
            haptic(.medium)
        case .save:
            guard let slot = focusedSlot else { return }
            triggerControllerPulse(slot.index)
            if slot.exists {
                arm(.overwrite(slot.index))
            } else {
                save(slot.index)
            }
        case .delete:
            guard let slot = focusedSlot, slot.exists else { return }
            triggerControllerPulse(slot.index)
            arm(.delete(slot.index))
        case .back:
            break
        }
    }

    private var focusedSlot: SaveStateSlot? {
        slots.first { $0.index == focusSlot }
    }

    private func moveFocus(_ delta: Int) {
        guard !slots.isEmpty else { return }
        let current = slots.firstIndex { $0.index == focusSlot } ?? 0
        let target = ((current + delta) % slots.count + slots.count) % slots.count
        focusSlot = slots[target].index
    }
}
