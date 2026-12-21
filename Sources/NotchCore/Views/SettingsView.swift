import AppKit
import SwiftUI

private enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case appearance = "Size & Display"
    case nowPlaying = "Now Playing"
    case interaction = "Interaction"
    case hud = "HUD"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "macbook"
        case .nowPlaying: "music.note"
        case .interaction: "cursorarrow.click"
        case .hud: "speaker.wave.2"
        }
    }
}

public struct SettingsView: View {
    @Bindable public var settings: SettingsStore
    public var coordinator: NotchCoordinator
    public var onDisplaySettingsChanged: () -> Void
    public var onQuit: () -> Void

    @State private var selectedSection: SettingsSection = .general
    @State private var configStatusMessage: String?
    @State private var configStatusIsError = false

    public init(
        settings: SettingsStore,
        coordinator: NotchCoordinator,
        onDisplaySettingsChanged: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.settings = settings
        self.coordinator = coordinator
        self.onDisplaySettingsChanged = onDisplaySettingsChanged
        self.onQuit = onQuit
    }

    public var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detailContent
                .padding(.top, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.all)
        .modifier(DisplaySettingsSyncModifier(settings: settings, onDisplaySettingsChanged: onDisplaySettingsChanged))
        .modifier(CoordinatorSettingsSyncModifier(settings: settings, coordinator: coordinator))
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 1) {
                Text("NOAFANA")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.primary)
                Text("no one asked for another notch app")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)

            ForEach(SettingsSection.allCases) { section in
                let isSelected = selectedSection == section
                Button {
                    selectedSection = section
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: section.icon)
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 18)
                            .foregroundStyle(isSelected ? .white : .secondary)
                        Text(section.rawValue)
                            .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? .white : .primary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isSelected ? Color.accentColor : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 38)
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .frame(width: 178)
        .frame(maxHeight: .infinity)
        .background(SidebarMaterialView())
    }

    @ViewBuilder
    private var detailContent: some View {
        switch selectedSection {
        case .general:
            generalTab
        case .appearance:
            appearanceTab
        case .nowPlaying:
            nowPlayingTab
        case .interaction:
            interactionTab
        case .hud:
            hudTab
        }
    }

    // MARK: - General

    private var generalTab: some View {
        VStack(spacing: 0) {
            Form {
                Section("App") {
                    Toggle("Launch at Login", isOn: $settings.launchAtLogin)
                    Toggle("Show Menu Bar Icon", isOn: $settings.showMenuBarIcon)
                }

                Section("Behavior") {
                    Toggle("Enable File Shelf", isOn: $settings.enableShelf)
                    Toggle("Hide in Fullscreen Apps", isOn: $settings.hideInFullscreen)
                    Picker("When Idle", selection: $settings.idleBehavior) {
                        ForEach(IdleBehavior.allCases) { item in
                            Text(item.label).tag(item)
                        }
                    }
                }

                Section("Configuration") {
                    HStack(spacing: 10) {
                        Text("Backup or restore your settings as JSON.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Export…") {
                            exportConfig()
                        }
                        .buttonStyle(SettingsActionButtonStyle(compact: true))

                        Button("Import…") {
                            importConfig()
                        }
                        .buttonStyle(SettingsActionButtonStyle(compact: true))
                    }
                    if let message = configStatusMessage {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(configStatusIsError ? Color.red : Color.green)
                    }
                }
            }
            .formStyle(.grouped)

            HStack(spacing: 12) {
                Button("Reset All Settings") {
                    settings.resetToDefaults()
                    configStatusMessage = nil
                    onDisplaySettingsChanged()
                }
                .buttonStyle(SettingsActionButtonStyle())

                Button("Quit NOAFANA") {
                    onQuit()
                }
                .buttonStyle(SettingsActionButtonStyle(isDestructive: true))
            }
            .padding(.horizontal, 20)
            .padding(.top, 2)
            .padding(.bottom, 18)
        }
    }

    private func exportConfig() {
        let data: Data
        do {
            data = try settings.exportConfigData()
        } catch {
            configStatusIsError = true
            configStatusMessage = "Export failed: \(error.localizedDescription)"
            return
        }

        // Run the native macOS Save dialog in a short-lived osascript process so macOS doesn't keep
        // a ~59 MB Open and Save Panel Service + QuickLookUIService XPC helper alive forever.
        let script = """
        set destFile to choose file name with prompt "Export NOAFANA Configuration" default name "noafana-config.json"
        return POSIX path of destFile
        """
        Task { @MainActor in
            guard let chosenPath = await Self.runFileDialogScript(script) else { return }
            let finalPath = chosenPath.lowercased().hasSuffix(".json") ? chosenPath : chosenPath + ".json"
            let url = URL(fileURLWithPath: finalPath)
            do {
                try data.write(to: url, options: .atomic)
                configStatusIsError = false
                configStatusMessage = "Exported to \(url.lastPathComponent)."
            } catch {
                configStatusIsError = true
                configStatusMessage = "Export failed: \(error.localizedDescription)"
            }
        }
    }

    private func importConfig() {
        let script = """
        set chosenFile to choose file with prompt "Import NOAFANA Configuration" of type {"public.json", "json"}
        return POSIX path of chosenFile
        """
        Task { @MainActor in
            guard let chosenPath = await Self.runFileDialogScript(script) else { return }
            let url = URL(fileURLWithPath: chosenPath)
            do {
                let data = try Data(contentsOf: url)
                try settings.importConfigData(data)
                onDisplaySettingsChanged()
                coordinator.fullscreenMonitor.evaluate()
                coordinator.syncAudioSpectrum()
                coordinator.syncHUDInterception()
                coordinator.onStateChanged?()
                configStatusIsError = false
                configStatusMessage = "Imported \(url.lastPathComponent)."
            } catch {
                configStatusIsError = true
                configStatusMessage = "Import failed: \(error.localizedDescription)"
            }
        }
    }

    private nonisolated static func runFileDialogScript(_ script: String) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                proc.arguments = ["-e", script]
                let outPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = FileHandle.nullDevice
                do {
                    try proc.run()
                    let data = outPipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    guard proc.terminationStatus == 0,
                          let path = String(data: data, encoding: .utf8)?
                              .trimmingCharacters(in: .whitespacesAndNewlines),
                          !path.isEmpty else {
                        continuation.resume(returning: nil)
                        return
                    }
                    continuation.resume(returning: path)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    // MARK: - Appearance & Displays

    private var appearanceTab: some View {
        VStack(spacing: 0) {
            Form {
                Section("Displays") {
                    Toggle("Show Notch on External Displays", isOn: $settings.showOnExternalDisplays)
                    if settings.showOnExternalDisplays {
                        Picker("External Display Style", selection: $settings.externalDisplayStyle) {
                            ForEach(ExternalDisplayStyle.allCases) { style in
                                Text(style.label).tag(style)
                            }
                        }
                    }
                }

                Section("Compact Notch Size") {
                    sliderRow(
                        title: "Wing Width",
                        value: $settings.compactWingWidth,
                        range: 26...64,
                        step: 1,
                        defaultValue: SettingsStore.Defaults.compactWingWidth,
                        unit: "pt",
                        decimals: 0,
                        onAdjust: { coordinator.previewCompactFromSettings() }
                    )
                    sliderRow(
                        title: "Height Offset",
                        value: $settings.compactHeightAdjust,
                        range: -4...8,
                        step: 1,
                        defaultValue: SettingsStore.Defaults.compactHeightAdjust,
                        unit: "pt",
                        decimals: 0,
                        onAdjust: { coordinator.previewCompactFromSettings() }
                    )
                    sliderRow(
                        title: "Artwork Radius",
                        value: $settings.artworkCornerRadius,
                        range: 2...12,
                        step: 1,
                        defaultValue: SettingsStore.Defaults.artworkCornerRadius,
                        unit: "pt",
                        decimals: 0,
                        onAdjust: { coordinator.previewCompactFromSettings() }
                    )
                }

                Section("Expanded Card Size") {
                    sliderRow(
                        title: "Expanded Width",
                        value: $settings.expandedWidth,
                        range: 320...480,
                        step: 4,
                        defaultValue: SettingsStore.Defaults.expandedWidth,
                        unit: "pt",
                        decimals: 0,
                        onAdjust: { coordinator.previewExpandedFromSettings() }
                    )
                    sliderRow(
                        title: "Expanded Height",
                        value: $settings.expandedHeight,
                        range: 164...224,
                        step: 2,
                        defaultValue: SettingsStore.Defaults.expandedHeight,
                        unit: "pt",
                        decimals: 0,
                        onAdjust: { coordinator.previewExpandedFromSettings() }
                    )
                    sliderRow(
                        title: "Top Padding",
                        value: $settings.expandedTopPadding,
                        range: 0...24,
                        step: 1,
                        defaultValue: SettingsStore.Defaults.expandedTopPadding,
                        unit: "pt",
                        decimals: 0,
                        onAdjust: { coordinator.previewExpandedFromSettings() }
                    )
                }
            }
            .formStyle(.grouped)

            HStack {
                Button("Reset Sizes to Default") {
                    settings.resetSizesToDefaults()
                    onDisplaySettingsChanged()
                }
                .buttonStyle(SettingsActionButtonStyle())
            }
            .padding(.horizontal, 20)
            .padding(.top, 2)
            .padding(.bottom, 18)
        }
    }

    // MARK: - Now Playing & Visualizer

    private var nowPlayingTab: some View {
        Form {
            Section("Now Playing") {
                Toggle("Enable Now Playing", isOn: $settings.enableNowPlaying)
                Toggle("Brief Title Peek on Track Change", isOn: $settings.showTrackChangePeek)
                sliderRow(
                    title: "Auto-Hide After Pause",
                    value: $settings.hideWhenPausedDelay,
                    range: 0...60,
                    step: 1,
                    defaultValue: SettingsStore.Defaults.hideWhenPausedDelay,
                    unit: settings.hideWhenPausedDelay <= 0 ? "off" : "s",
                    decimals: 0
                )
            }

            Section("Visualizer") {
                Picker("Style", selection: $settings.visualizerStyle) {
                    ForEach(VisualizerStyle.allCases) { style in
                        Text(style.label).tag(style)
                    }
                }

                HStack {
                    Stepper("Bar Count: \(settings.visualizerBarCount)", value: $settings.visualizerBarCount, in: 3...7)
                    Spacer()
                    if settings.visualizerBarCount != SettingsStore.Defaults.visualizerBarCount {
                        Button {
                            settings.visualizerBarCount = SettingsStore.Defaults.visualizerBarCount
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Reset to default (\(SettingsStore.Defaults.visualizerBarCount))")
                    }
                }

                Picker("Color", selection: $settings.visualizerColorMode) {
                    ForEach(VisualizerColorMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }

                if settings.visualizerColorMode == .custom {
                    ColorPicker(
                        "Custom Bar Color",
                        selection: customColorBinding,
                        supportsOpacity: false
                    )
                }

                Toggle(isOn: $settings.reactiveVisualizer) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Audio-Reactive (System Audio)")
                        Text("When off, uses lightweight animated bars with no audio capture.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if settings.reactiveVisualizer {
                    sliderRow(
                        title: "Reactivity",
                        value: $settings.visualizerReactivity,
                        range: 0.25...2.50,
                        step: 0.05,
                        defaultValue: SettingsStore.Defaults.visualizerReactivity,
                        unit: "×",
                        decimals: 2
                    )

                    HStack(spacing: 6) {
                        Circle()
                            .fill(coordinator.audioSpectrum.isRunning ? Color.green : Color.secondary)
                            .frame(width: 7, height: 7)
                        Text(
                            coordinator.audioSpectrum.lastError
                                ?? (coordinator.audioSpectrum.isRunning
                                    ? "Listening to system audio while playing."
                                    : "Idle — starts automatically when audio plays.")
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
            }

            Section("Background Gradient") {
                Toggle("Enable Gradient", isOn: $settings.accentBackgroundGradient)

                if settings.accentBackgroundGradient {
                    Picker("Color", selection: $settings.gradientColorMode) {
                        ForEach(GradientColorMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }

                    if settings.gradientColorMode == .custom {
                        ColorPicker(
                            "Custom Gradient Color",
                            selection: customGradientColorBinding,
                            supportsOpacity: false
                        )
                    }

                    sliderRow(
                        title: "Intensity",
                        value: $settings.accentGradientIntensity,
                        range: 0...100,
                        step: 5,
                        defaultValue: SettingsStore.Defaults.accentGradientIntensity,
                        unit: "%",
                        decimals: 0
                    )
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Interaction & Timing

    private var interactionTab: some View {
        Form {
            Section("Expansion") {
                Picker("Expand Trigger", selection: $settings.expandTrigger) {
                    ForEach(ExpandTrigger.allCases) { trigger in
                        Text(trigger.label).tag(trigger)
                    }
                }

                sliderRow(
                    title: "Hover Open Delay",
                    value: $settings.hoverExpandDelay,
                    range: 0.04...0.60,
                    step: 0.02,
                    defaultValue: SettingsStore.Defaults.hoverExpandDelay,
                    unit: "s",
                    decimals: 2
                )

                sliderRow(
                    title: "Hover Close Delay",
                    value: $settings.hoverCollapseDelay,
                    range: 0.08...0.80,
                    step: 0.02,
                    defaultValue: SettingsStore.Defaults.hoverCollapseDelay,
                    unit: "s",
                    decimals: 2
                )
            }

            Section("Scroll Gesture") {
                Picker("Scroll on Notch", selection: $settings.scrollAction) {
                    ForEach(ScrollAction.allCases) { action in
                        Text(action.label).tag(action)
                    }
                }
                if settings.scrollAction != .off {
                    Toggle("Natural Scrolling Direction", isOn: $settings.naturalScrollDirection)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - HUD

    private var hudTab: some View {
        VStack(spacing: 0) {
            Form {
            Section("System HUDs") {
                Toggle("Volume & Mute HUD", isOn: $settings.enableVolumeHUD)
                Toggle("Brightness HUD", isOn: $settings.enableBrightnessHUD)
            }

            Section("Default macOS Corner HUD") {
                Toggle("Hide Default macOS Corner HUD", isOn: $settings.replaceSystemHUD)
                if settings.replaceSystemHUD {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(coordinator.isSystemHUDIntercepted ? Color.green : Color.orange)
                                .frame(width: 7, height: 7)
                            Text(
                                coordinator.isSystemHUDIntercepted
                                    ? "Active (\(coordinator.hudTapMode ?? "Tap")) — intercepting hardware keys."
                                    : "Inactive — macOS is blocking the event tap."
                            )
                            .font(.caption.weight(.medium))
                            .foregroundStyle(coordinator.isSystemHUDIntercepted ? .primary : .secondary)
                        }

                        if !coordinator.isSystemHUDIntercepted {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("Accessibility:")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text(coordinator.isAccessibilityGranted ? "Granted" : "Required")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(coordinator.isAccessibilityGranted ? .green : .orange)
                                    Spacer()
                                    Button("Open Accessibility") {
                                        _ = SystemHUDMonitor.requestAccessibilityPermission()
                                        SystemHUDMonitor.openAccessibilitySettings()
                                    }
                                    .buttonStyle(SettingsActionButtonStyle(compact: true, minWidth: 148))
                                }

                                HStack {
                                    Text("Input Monitoring:")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text(coordinator.isInputMonitoringGranted ? "Granted" : "Recommended")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(coordinator.isInputMonitoringGranted ? .green : .secondary)
                                    Spacer()
                                    Button("Open Input Monitoring") {
                                        _ = SystemHUDMonitor.requestInputMonitoringPermission()
                                        SystemHUDMonitor.openInputMonitoringSettings()
                                    }
                                    .buttonStyle(SettingsActionButtonStyle(compact: true, minWidth: 148))
                                }

                                Text("If the app was rebuilt, remove & re-add it in Privacy & Security.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 2)
                            }
                            .padding(.top, 4)
                        }
                    }
                    .task(id: settings.replaceSystemHUD) {
                        // Poll gently only while the HUD settings tab is open and interception is inactive.
                        coordinator.syncHUDInterception()
                        while !Task.isCancelled && !coordinator.isSystemHUDIntercepted {
                            try? await Task.sleep(for: .seconds(1.2))
                            guard !Task.isCancelled else { break }
                            coordinator.syncHUDInterception()
                        }
                    }
                }
            }

            Section("HUD Appearance") {
                Picker("HUD Layout", selection: $settings.hudStyle) {
                    ForEach(HUDStyle.allCases) { style in
                        Text(style.label).tag(style)
                    }
                }
                .onChange(of: settings.hudStyle) { _, _ in
                    coordinator.handleHUDUpdate(
                        HUDState(
                            kind: .volume,
                            value: coordinator.hudMonitor.currentVolume,
                            isMuted: coordinator.hudMonitor.isMuted
                        )
                    )
                }
                if settings.hudStyle == .expandedPill {
                    Toggle("Keep Artwork & Visualizer During HUD", isOn: $settings.keepNowPlayingDuringHUD)
                    Toggle("Show Percentage", isOn: $settings.hudShowPercentage)
                    if settings.accentBackgroundGradient {
                        Toggle("Apply Background Gradient to HUD", isOn: $settings.applyGradientToHUD)
                    }
                }
                sliderRow(
                    title: "Auto-Hide Duration",
                    value: $settings.hudDuration,
                    range: 0.5...3.0,
                    step: 0.1,
                    defaultValue: SettingsStore.Defaults.hudDuration,
                    unit: "s",
                    decimals: 1
                )
            }
        }
        .formStyle(.grouped)

        HStack(spacing: 12) {
            Button("Test Volume HUD") {
                coordinator.handleHUDUpdate(
                    HUDState(
                        kind: .volume,
                        value: coordinator.hudMonitor.currentVolume,
                        isMuted: coordinator.hudMonitor.isMuted
                    )
                )
            }
            .buttonStyle(SettingsActionButtonStyle())

            Button("Test Brightness HUD") {
                coordinator.handleHUDUpdate(
                    HUDState(
                        kind: .brightness,
                        value: coordinator.hudMonitor.currentBrightness,
                        isMuted: false
                    )
                )
            }
            .buttonStyle(SettingsActionButtonStyle())
        }
        .padding(.horizontal, 20)
        .padding(.top, 2)
        .padding(.bottom, 18)
        }
    }

    private var customColorBinding: Binding<Color> {
        hexColorBinding(
            get: { settings.customVisualizerHex },
            set: { settings.customVisualizerHex = $0 }
        )
    }

    private var customGradientColorBinding: Binding<Color> {
        hexColorBinding(
            get: { settings.customGradientHex },
            set: { settings.customGradientHex = $0 }
        )
    }

    private func hexColorBinding(get: @escaping () -> String, set: @escaping (String) -> Void) -> Binding<Color> {
        Binding(
            get: {
                let c = ColorExtractor.color(fromHex: get())
                return Color(red: c.r, green: c.g, blue: c.b)
            },
            set: { newColor in
                if let nsColor = NSColor(newColor).usingColorSpace(.sRGB) {
                    let rgba = RGBAColor(
                        r: Double(nsColor.redComponent),
                        g: Double(nsColor.greenComponent),
                        b: Double(nsColor.blueComponent)
                    )
                    set(ColorExtractor.hexString(from: rgba))
                }
            }
        )
    }

    @ViewBuilder
    private func sliderRow(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        defaultValue: Double,
        unit: String,
        decimals: Int,
        onAdjust: (() -> Void)? = nil
    ) -> some View {
        NumericSliderRow(
            title: title,
            value: value,
            range: range,
            step: step,
            defaultValue: defaultValue,
            unit: unit,
            decimals: decimals,
            onAdjust: onAdjust
        )
    }
}

private struct NumericSliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let defaultValue: Double
    let unit: String
    let decimals: Int
    var onAdjust: (() -> Void)? = nil

    @State private var draftText: String = ""
    @FocusState private var isEditing: Bool

    private var isAtDefault: Bool {
        abs(value - defaultValue) <= max(step * 0.25, 0.001)
    }

    private var defaultFraction: CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        let clamped = min(max(defaultValue, range.lowerBound), range.upperBound)
        return CGFloat((clamped - range.lowerBound) / span)
    }

    private var steppedBinding: Binding<Double> {
        Binding(
            get: { value },
            set: { raw in
                guard step > 0 else {
                    value = raw
                    onAdjust?()
                    return
                }
                let rounded = (raw / step).rounded() * step
                value = min(max(rounded, range.lowerBound), range.upperBound)
                onAdjust?()
            }
        )
    }

    var body: some View {
        let sliderWidth: CGFloat = 132
        let knobInset: CGFloat = 7
        let tickX = knobInset + (sliderWidth - knobInset * 2) * defaultFraction

        LabeledContent {
            HStack(alignment: .center, spacing: 6) {
                ZStack(alignment: .leading) {
                    // Subtle tick marking the default position (hidden when already at default).
                    Capsule()
                        .fill(Color.secondary.opacity(0.65))
                        .frame(width: 2, height: 10)
                        .offset(x: tickX - 1, y: 0)
                        .opacity(isAtDefault ? 0 : 1)
                        .allowsHitTesting(false)

                    Slider(value: steppedBinding, in: range, onEditingChanged: { editing in
                        if editing {
                            onAdjust?()
                        }
                    })
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: sliderWidth)
                }
                .frame(width: sliderWidth)
                .help("Default: \(formatted(defaultValue))\(unit == "off" ? "s" : unit)")

                TextField("", text: $draftText)
                    .labelsHidden()
                    .controlSize(.small)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption.monospacedDigit())
                    .multilineTextAlignment(.trailing)
                    .frame(width: 46)
                    .focused($isEditing)
                    .onSubmit {
                        commitDraft()
                    }
                    .onChange(of: isEditing) { _, focused in
                        if focused {
                            onAdjust?()
                        } else {
                            commitDraft()
                        }
                    }

                Text(unit)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 18, alignment: .leading)

                Button {
                    value = defaultValue
                    draftText = formatted(defaultValue)
                    onAdjust?()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(isAtDefault ? 0 : 1)
                .disabled(isAtDefault)
                .help("Reset to default (\(formatted(defaultValue))\(unit == "off" ? "s" : unit))")
            }
        } label: {
            Text(title)
        }
        .onAppear {
            draftText = formatted(value)
        }
        .onDisappear {
            if isEditing {
                commitDraft()
            }
        }
        .onChange(of: value) { _, newValue in
            if !isEditing {
                draftText = formatted(newValue)
            }
        }
    }

    private func formatted(_ val: Double) -> String {
        if decimals <= 0 {
            if abs(val - val.rounded()) < 0.01 {
                return "\(Int(val.rounded()))"
            }
            return String(format: "%.1f", val)
        }
        return String(format: "%.\(decimals)f", val)
    }

    private func commitDraft() {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = Double(trimmed) {
            let clamped = min(max(parsed, range.lowerBound), range.upperBound)
            value = clamped
            draftText = formatted(clamped)
            onAdjust?()
        } else {
            draftText = formatted(value)
        }
    }
}

private struct DisplaySettingsSyncModifier: ViewModifier {
    var settings: SettingsStore
    var onDisplaySettingsChanged: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: settings.showOnExternalDisplays) { _, _ in onDisplaySettingsChanged() }
            .onChange(of: settings.externalDisplayStyle) { _, _ in onDisplaySettingsChanged() }
            .onChange(of: settings.compactWingWidth) { _, _ in onDisplaySettingsChanged() }
            .onChange(of: settings.compactHeightAdjust) { _, _ in onDisplaySettingsChanged() }
            .onChange(of: settings.expandedWidth) { _, _ in onDisplaySettingsChanged() }
            .onChange(of: settings.expandedHeight) { _, _ in onDisplaySettingsChanged() }
            .onChange(of: settings.hudStyle) { _, _ in onDisplaySettingsChanged() }
    }
}

private struct CoordinatorSettingsSyncModifier: ViewModifier {
    var settings: SettingsStore
    var coordinator: NotchCoordinator

    func body(content: Content) -> some View {
        content
            .onChange(of: settings.idleBehavior) { _, _ in coordinator.onStateChanged?() }
            .onChange(of: settings.showOnExternalDisplays) { _, _ in coordinator.syncAudioSpectrum() }
            .onChange(of: settings.hideInFullscreen) { _, _ in
                coordinator.fullscreenMonitor.evaluate()
                coordinator.syncAudioSpectrum()
                coordinator.onStateChanged?()
            }
            .onChange(of: settings.enableNowPlaying) { _, _ in
                coordinator.syncAudioSpectrum()
                coordinator.onStateChanged?()
            }
            .onChange(of: settings.reactiveVisualizer) { _, _ in
                coordinator.syncAudioSpectrum()
                coordinator.onStateChanged?()
            }
            .onChange(of: settings.visualizerStyle) { _, _ in
                coordinator.syncAudioSpectrum()
            }
            .onChange(of: settings.enableShelf) { _, enabled in
                if !enabled && coordinator.expandedTab == .shelf {
                    coordinator.expandedTab = .player
                }
                coordinator.onStateChanged?()
            }
            .onChange(of: settings.keepNowPlayingDuringHUD) { _, _ in coordinator.onStateChanged?() }
            .onChange(of: settings.replaceSystemHUD) { _, newVal in
                if newVal && !SystemHUDMonitor.isAccessibilityGranted {
                    _ = SystemHUDMonitor.requestAccessibilityPermission()
                }
                coordinator.syncHUDInterception()
            }
            .onChange(of: settings.enableVolumeHUD) { _, _ in coordinator.syncHUDInterception() }
            .onChange(of: settings.enableBrightnessHUD) { _, _ in coordinator.syncHUDInterception() }
    }
}

private struct SettingsActionButtonStyle: ButtonStyle {
    var isDestructive: Bool = false
    var compact: Bool = false
    var minWidth: CGFloat? = nil

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
            .foregroundStyle(isDestructive ? Color.red.opacity(0.95) : Color.primary)
            .padding(.horizontal, compact ? 11 : 16)
            .padding(.vertical, compact ? 5 : 7)
            .frame(minWidth: minWidth)
            .background(
                RoundedRectangle(cornerRadius: compact ? 7 : 9, style: .continuous)
                    .fill(
                        isDestructive
                            ? Color.red.opacity(configuration.isPressed ? 0.22 : 0.12)
                            : Color.primary.opacity(configuration.isPressed ? 0.16 : 0.08)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 7 : 9, style: .continuous)
                    .strokeBorder(
                        isDestructive
                            ? Color.red.opacity(0.32)
                            : Color.primary.opacity(0.14),
                        lineWidth: 0.75
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
    }
}

private struct SidebarMaterialView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
