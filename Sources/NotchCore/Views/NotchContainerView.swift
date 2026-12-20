import AppKit
import SwiftUI
import UniformTypeIdentifiers

public struct NotchContainerView: View {
    @Bindable public var coordinator: NotchCoordinator
    public let metrics: ScreenNotchMetrics
    public let displayID: CGDirectDisplayID?

    @State private var isDraggingSeek = false
    @State private var seekDraftTime: Double = 0
    @State private var isDraggingVolume = false
    @State private var volumeDraft: Double = 0.5
    @State private var isDraggingBrightness = false

    public init(
        coordinator: NotchCoordinator,
        metrics: ScreenNotchMetrics,
        displayID: CGDirectDisplayID?
    ) {
        self.coordinator = coordinator
        self.metrics = metrics
        self.displayID = displayID
    }

    public var body: some View {
        let state = coordinator.presentationState(for: displayID)
        let geom = NotchGeometry.compute(
            metrics: metrics,
            state: state,
            settings: coordinator.settings,
            hasVisibleTrack: coordinator.hasVisibleTrack
        )

        let shape = NotchShape(
            topEarRadius: geom.topEarRadius,
            bottomCornerRadius: geom.bottomCornerRadius,
            isFloatingPill: geom.isFloatingPill
        )

        ZStack(alignment: .top) {
            notchBody(state: state, geom: geom)
                .frame(width: geom.contentWidth, height: geom.contentHeight, alignment: .top)
                .background(notchBackground(state: state, geom: geom))
                .overlay {
                    if geom.isFloatingPill {
                        shape.stroke(Color.white.opacity(0.10), lineWidth: 0.75)
                    }
                }
                .clipShape(shape)
                .shadow(
                    color: .black.opacity(geom.isFloatingPill ? 0.35 : 0.0),
                    radius: 8,
                    y: 3
                )
                .opacity(state == .hidden ? 0 : 1)
                .padding(.top, geom.topOffset)
                .contentShape(shape)
                .onTapGesture {
                    coordinator.handleNotchClick()
                }
                .onDrop(of: [.fileURL], isTargeted: Binding(
                    get: { coordinator.isDropTargeted },
                    set: { targeted in
                        coordinator.isDropTargeted = targeted
                        if targeted {
                            coordinator.handleFileDragOverNotch()
                        }
                    }
                )) { providers in
                    handleDrop(providers: providers)
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.28, dampingFraction: 0.88), value: NotchAnimState(state: state, geom: geom))
        .onChange(of: coordinator.hudMonitor.currentVolume) { _, newValue in
            if !isDraggingVolume {
                volumeDraft = newValue
            }
        }
        .onAppear {
            volumeDraft = coordinator.hudMonitor.currentVolume
        }
    }

    @ViewBuilder
    private func notchBackground(state: NotchPresentationState, geom: NotchGeometryResult) -> some View {
        let baseColor = (!metrics.hasHardwareNotch && state == .idleHoverTarget)
            ? Color.black.opacity(0.01)
            : Color.black

        let isExpandedState = state == .expanded
        let isShelfOpen = isExpandedState && coordinator.settings.enableShelf && coordinator.expandedTab == .shelf
        let isDropDownHUD = state == .hud
            && coordinator.settings.hudStyle == .expandedPill
            && coordinator.settings.applyGradientToHUD
            && coordinator.settings.keepNowPlayingDuringHUD
            && coordinator.hasVisibleTrack
        let hasColorSource = coordinator.settings.gradientColorMode == .custom || coordinator.hasVisibleTrack
        let intensity = min(max(coordinator.settings.accentGradientIntensity, 0), 100)
        let strength = intensity / 50.0

        let showGradient = coordinator.settings.accentBackgroundGradient
            && intensity > 0.5
            && hasColorSource
            && ((isExpandedState && !isShelfOpen) || isDropDownHUD)

        let resolvedAccent: RGBAColor = coordinator.settings.gradientColorMode == .custom
            ? ColorExtractor.color(fromHex: coordinator.settings.customGradientHex)
            : (coordinator.currentTrack?.accentColor ?? .defaultAccent)
        let accent = Color(red: resolvedAccent.r, green: resolvedAccent.g, blue: resolvedAccent.b)

        // Keep the entire physical-notch band pure #000000 so it blends seamlessly with the hardware cutout.
        let topBlackEnd: CGFloat = metrics.hasHardwareNotch
            ? min(max((metrics.notchHeight + 2) / max(geom.contentHeight, 1), 0.22), 0.98)
            : 0.0

        let midStop: CGFloat = min(topBlackEnd + (1.0 - topBlackEnd) * 0.48, 0.99)

        ZStack {
            baseColor

            if showGradient && topBlackEnd < 0.95 {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .clear, location: topBlackEnd),
                        .init(color: accent.opacity(0.09 * strength), location: midStop),
                        .init(color: accent.opacity(0.21 * strength), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.45), value: resolvedAccent)
        .animation(.easeInOut(duration: 0.20), value: showGradient)
        .animation(.easeOut(duration: 0.15), value: intensity)
    }

    @ViewBuilder
    private func notchBody(state: NotchPresentationState, geom: NotchGeometryResult) -> some View {
        let compactGeom = NotchGeometry.compute(metrics: metrics, state: .compactNowPlaying, settings: coordinator.settings, hasVisibleTrack: coordinator.hasVisibleTrack)
        let peekGeom = NotchGeometry.compute(metrics: metrics, state: .peekNowPlaying, settings: coordinator.settings, hasVisibleTrack: coordinator.hasVisibleTrack)
        let hudGeom = NotchGeometry.compute(metrics: metrics, state: .hud, settings: coordinator.settings, hasVisibleTrack: coordinator.hasVisibleTrack)
        let expandedGeom = NotchGeometry.compute(metrics: metrics, state: .expanded, settings: coordinator.settings, hasVisibleTrack: coordinator.hasVisibleTrack)

        let isHUD = state == .hud
        let isPeek = state == .peekNowPlaying
        let isExpanded = state == .expanded
        let isExpandedShelf = isExpanded && coordinator.settings.enableShelf && coordinator.expandedTab == .shelf
        let isExpandedPlayer = isExpanded && !isExpandedShelf && coordinator.hasVisibleTrack
        let isAtExpandedSlot = isExpanded && coordinator.hasVisibleTrack
        let keepMediaDuringHUD = coordinator.settings.hudStyle == .expandedPill
            && coordinator.settings.keepNowPlayingDuringHUD
            && coordinator.hasVisibleTrack
        let showCompactRow = state == .compactNowPlaying || (isHUD && keepMediaDuringHUD)
        let showHeroMedia = (showCompactRow || isPeek || isExpandedPlayer) && coordinator.hasVisibleTrack

        ZStack(alignment: .top) {
            peekNowPlayingView(geom: peekGeom)
                .frame(width: peekGeom.contentWidth, height: peekGeom.contentHeight, alignment: .top)
                .opacity(isPeek ? 1 : 0)
                .animation(
                    isPeek
                        ? .easeOut(duration: 0.12).delay(0.05)
                        : .easeIn(duration: 0.07),
                    value: isPeek
                )
                .allowsHitTesting(false)

            hudView(geom: hudGeom)
                .frame(width: hudGeom.contentWidth, height: hudGeom.contentHeight, alignment: .top)
                .opacity(isHUD ? 1 : 0)
                .animation(
                    isHUD
                        ? .easeOut(duration: 0.10).delay(0.02)
                        : .easeIn(duration: 0.08),
                    value: isHUD
                )
                .scaleEffect(isHUD ? 1.0 : 0.94, anchor: .top)
                .allowsHitTesting(false)

            expandedView(geom: expandedGeom, isVisible: isExpanded)
                .frame(width: expandedGeom.contentWidth, height: expandedGeom.contentHeight, alignment: .top)
                .opacity(isExpanded ? 1 : 0)
                .animation(
                    isExpanded
                        ? .easeOut(duration: 0.14).delay(0.04)
                        : .easeIn(duration: 0.08),
                    value: isExpanded
                )
                .scaleEffect(isExpanded ? 1.0 : 0.96, anchor: .top)
                .allowsHitTesting(isExpanded)

            // Single shared artwork & visualizer layer that smoothly morphs between compact, peek, HUD, and expanded.
            // Keeps parked at expanded coordinates during Shelf switches so it fades cleanly in place instead of jumping.
            heroMediaLayer(
                compactGeom: compactGeom,
                peekGeom: peekGeom,
                expandedGeom: expandedGeom,
                isPeek: isPeek,
                isAtExpandedSlot: isAtExpandedSlot,
                isVisible: showHeroMedia
            )
        }
    }

    private struct ExpandedPlayerMetrics {
        let topBarHeight: CGFloat
        let topPadding: CGFloat
        let artSize: CGFloat
        let artRadius: CGFloat
        let titleSize: CGFloat
        let artistSize: CGFloat
        let albumSize: CGFloat
        let visScale: CGFloat
        let scrubberTrackHeight: CGFloat
        let scrubberHitHeight: CGFloat
        let playButtonSize: CGFloat
        let skipButtonSize: CGFloat
        let secondaryButtonSize: CGFloat
        let transportFrame: CGFloat
        let transportSpacing: CGFloat
        let timeFontSize: CGFloat
        let extraHeight: CGFloat
    }

    private func expandedMetrics(for geom: NotchGeometryResult) -> ExpandedPlayerMetrics {
        let topBarHeight: CGFloat = metrics.hasHardwareNotch ? metrics.notchHeight : 34
        let topPadding = CGFloat(coordinator.settings.expandedTopPadding)
        let bodyHeight = max(geom.contentHeight - topBarHeight - topPadding - 10, 100)
        let extra = max(bodyHeight - 116, 0)
        return ExpandedPlayerMetrics(
            topBarHeight: topBarHeight,
            topPadding: topPadding,
            artSize: min(52 + extra * 0.52, 82),
            artRadius: min(10 + extra * 0.08, 14),
            titleSize: min(13.5 + extra * 0.045, 16.0),
            artistSize: min(11.5 + extra * 0.032, 13.5),
            albumSize: min(10.5 + extra * 0.025, 12.0),
            visScale: min(1.0 + extra * 0.006, 1.32),
            scrubberTrackHeight: min(4 + extra * 0.035, 6),
            scrubberHitHeight: min(12 + extra * 0.08, 16),
            playButtonSize: min(19 + extra * 0.09, 24),
            skipButtonSize: min(15 + extra * 0.07, 19),
            secondaryButtonSize: min(12.5 + extra * 0.05, 15),
            transportFrame: min(28 + extra * 0.12, 34),
            transportSpacing: min(18 + extra * 0.14, 28),
            timeFontSize: min(10 + extra * 0.02, 11.5),
            extraHeight: extra
        )
    }

    // MARK: - Shared Morphing Artwork & Visualizer

    @ViewBuilder
    private func heroMediaLayer(
        compactGeom: NotchGeometryResult,
        peekGeom: NotchGeometryResult,
        expandedGeom: NotchGeometryResult,
        isPeek: Bool,
        isAtExpandedSlot: Bool,
        isVisible: Bool
    ) -> some View {
        let exp = expandedMetrics(for: expandedGeom)
        let visWidth = CGFloat(coordinator.settings.visualizerBarCount) * 5.0 + 2
        let compactSidePad = compactGeom.topEarRadius + 7
        let compactArtSize = min(max(compactGeom.contentHeight - 13, 18), 25)
        let peekSidePad = peekGeom.topEarRadius + 7
        let peekArtSize = min(max(peekGeom.contentHeight - 13, 18), 25)
        let expSidePad = expandedGeom.topEarRadius + 18

        let heroArtSize: CGFloat = isAtExpandedSlot ? exp.artSize : (isPeek ? peekArtSize : compactArtSize)
        let heroArtRadius: CGFloat = isAtExpandedSlot ? exp.artRadius : CGFloat(coordinator.settings.artworkCornerRadius)
        let heroArtX: CGFloat = isAtExpandedSlot
            ? (-expandedGeom.contentWidth / 2 + expSidePad + exp.artSize / 2)
            : (isPeek
                ? (-peekGeom.contentWidth / 2 + peekSidePad + peekArtSize / 2)
                : (-compactGeom.contentWidth / 2 + compactSidePad + compactArtSize / 2))
        let heroArtY: CGFloat = isAtExpandedSlot
            ? (exp.topBarHeight + exp.topPadding + exp.artSize / 2)
            : (isPeek ? peekGeom.contentHeight / 2 : compactGeom.contentHeight / 2)

        let heroVisX: CGFloat = isAtExpandedSlot
            ? (expandedGeom.contentWidth / 2 - expSidePad - (visWidth * exp.visScale) / 2)
            : (isPeek
                ? (peekGeom.contentWidth / 2 - peekSidePad - visWidth / 2)
                : (compactGeom.contentWidth / 2 - compactSidePad - visWidth / 2))
        let heroVisY: CGFloat = heroArtY

        let baseArtSize: CGFloat = 82
        let scale = heroArtSize / baseArtSize
        let artVisibilityScale: CGFloat = isVisible ? 1.0 : 0.94
        let visVisibilityScale: CGFloat = isVisible ? 1.0 : 0.90

        ZStack(alignment: .top) {
            artworkThumb(size: baseArtSize, cornerRadius: heroArtRadius / max(scale, 0.01))
                .scaleEffect(scale * artVisibilityScale)
                .offset(x: heroArtX, y: heroArtY - baseArtSize / 2)

            VisualizerView(
                isPlaying: coordinator.currentTrack?.isPlaying ?? false,
                isActive: isVisible,
                barCount: coordinator.settings.visualizerBarCount,
                style: coordinator.settings.visualizerStyle,
                color: coordinator.activeVisualizerColor,
                maxHeight: 16,
                isReactive: coordinator.settings.reactiveVisualizer,
                reactivity: coordinator.settings.visualizerReactivity,
                audioSpectrum: coordinator.audioSpectrum
            )
            .frame(width: visWidth, height: 24)
            .scaleEffect((isAtExpandedSlot ? exp.visScale : 0.94) * visVisibilityScale)
            .offset(x: heroVisX, y: heroVisY - 12)
        }
        .opacity(isVisible ? 1 : 0)
        .animation(.easeInOut(duration: 0.14), value: isVisible)
        .allowsHitTesting(false)
    }

    // MARK: - Track Change Peek

    @ViewBuilder
    private func peekNowPlayingView(geom: NotchGeometryResult) -> some View {
        let sidePad = geom.topEarRadius + 7
        let centerGap = metrics.hasHardwareNotch ? metrics.notchWidth : 64
        let wingWidth = max((geom.contentWidth - centerGap) / 2, 40)
        let artSize = min(max(geom.contentHeight - 13, 18), 25)
        let visWidth = CGFloat(coordinator.settings.visualizerBarCount) * 5.0 + 2
        let track = coordinator.currentTrack

        HStack(spacing: 0) {
            HStack(spacing: 7) {
                Color.clear
                    .frame(width: artSize, height: artSize)
                Text(track?.title ?? "")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.leading, sidePad)
            .frame(width: wingWidth, height: geom.contentHeight)

            Spacer(minLength: 0)
                .frame(width: centerGap)

            HStack(spacing: 6) {
                Spacer(minLength: 0)
                if let artist = track?.artist, !artist.isEmpty {
                    Text(artist)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Color.clear
                    .frame(width: visWidth, height: artSize)
            }
            .padding(.trailing, sidePad)
            .frame(width: wingWidth, height: geom.contentHeight)
        }
    }

    // MARK: - Volume / Brightness HUD

    @ViewBuilder
    private func hudView(geom: NotchGeometryResult) -> some View {
        let hud = coordinator.activeHUD ?? HUDState(kind: .volume, value: coordinator.hudMonitor.currentVolume, isMuted: coordinator.hudMonitor.isMuted)
        let iconName = hudIconName(for: hud)
        let accent: Color = hud.kind == .brightness
            ? Color(red: 1.0, green: 0.84, blue: 0.35)
            : (hud.isMuted ? .white.opacity(0.45) : .white)
        let displayValue = hud.isMuted ? 0 : hud.value
        let percent = Int((displayValue * 100).rounded())

        let keepPlayingRow = coordinator.settings.hudStyle == .expandedPill
            && coordinator.settings.keepNowPlayingDuringHUD
            && coordinator.hasVisibleTrack

        if keepPlayingRow {
            let compactHeight = max(26, metrics.notchHeight + CGFloat(coordinator.settings.compactHeightAdjust))
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                    .frame(height: compactHeight)

                HStack(spacing: 9) {
                    Image(systemName: iconName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accent)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 16)

                    hudProgressBar(value: displayValue, fill: accent)
                        .frame(height: 5)

                    if coordinator.settings.hudShowPercentage {
                        Text("\(percent)%")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.78))
                            .contentTransition(.numericText(value: Double(percent)))
                            .frame(width: 32, alignment: .trailing)
                    }
                }
                .padding(.horizontal, geom.topEarRadius + 14)
                .padding(.bottom, 4)
                .frame(maxHeight: .infinity)
            }
        } else if coordinator.settings.hudStyle == .wings {
            let sidePad = geom.topEarRadius + 5
            let centerGap = metrics.hasHardwareNotch ? metrics.notchWidth : 72
            let wingWidth = max((geom.contentWidth - centerGap) / 2, 42)
            let barWidth = max(wingWidth - sidePad - 2, 26)

            HStack(spacing: 0) {
                HStack {
                    Image(systemName: iconName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(accent)
                        .contentTransition(.symbolEffect(.replace))
                    Spacer(minLength: 0)
                }
                .padding(.leading, sidePad)
                .frame(width: wingWidth, height: geom.contentHeight)

                Spacer(minLength: 0)
                    .frame(width: centerGap)

                HStack {
                    Spacer(minLength: 0)
                    hudProgressBar(value: displayValue, fill: accent)
                        .frame(width: barWidth, height: 5.5)
                }
                .padding(.trailing, sidePad)
                .frame(width: wingWidth, height: geom.contentHeight)
            }
        } else {
            let topPad = metrics.hasHardwareNotch ? metrics.notchHeight : 8
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                    .frame(height: topPad)

                HStack(spacing: 8) {
                    Image(systemName: iconName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(accent)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 16)

                    hudProgressBar(value: displayValue, fill: accent)
                        .frame(height: 5)

                    if coordinator.settings.hudShowPercentage {
                        Text("\(percent)%")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.8))
                            .contentTransition(.numericText(value: Double(percent)))
                            .frame(width: 32, alignment: .trailing)
                    }
                }
                .padding(.horizontal, geom.topEarRadius + 12)
                .padding(.bottom, 4)
                .frame(maxHeight: .infinity)
            }
        }
    }

    private func hudIconName(for hud: HUDState) -> String {
        switch hud.kind {
        case .brightness:
            return hud.value < 0.35 ? "sun.min.fill" : "sun.max.fill"
        case .volume:
            if hud.isMuted || hud.value <= 0.005 {
                return "speaker.slash.fill"
            } else if hud.value < 0.33 {
                return "speaker.wave.1.fill"
            } else if hud.value < 0.66 {
                return "speaker.wave.2.fill"
            } else {
                return "speaker.wave.3.fill"
            }
        }
    }

    @ViewBuilder
    private func hudProgressBar(value: Double, fill: Color) -> some View {
        let clamped = min(max(value, 0), 1)
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.18))
                Capsule(style: .continuous)
                    .fill(fill)
                    .frame(width: max(proxy.size.height, proxy.size.width * CGFloat(clamped)))
            }
            .animation(.spring(response: 0.24, dampingFraction: 0.88), value: clamped)
        }
    }

    // MARK: - Expanded Card

    @ViewBuilder
    private func expandedView(geom: NotchGeometryResult, isVisible: Bool) -> some View {
        let exp = expandedMetrics(for: geom)
        let sidePad = geom.topEarRadius + 18
        let showShelf = coordinator.settings.enableShelf && coordinator.expandedTab == .shelf

        VStack(spacing: exp.topPadding) {
            // Top Wing Bar flanking the physical notch (Left: Player/Shelf, Right: Settings)
            expandedTopBar(geom: geom, height: exp.topBarHeight)

            ZStack(alignment: .top) {
                Group {
                    if let track = coordinator.currentTrack, !track.isEmpty {
                        expandedPlayerContent(track: track, isVisible: isVisible && !showShelf, exp: exp)
                    } else {
                        expandedIdleContent
                    }
                }
                .opacity(showShelf ? 0 : 1)
                .scaleEffect(showShelf ? 0.97 : 1.0)
                .allowsHitTesting(!showShelf)

                if coordinator.settings.enableShelf {
                    shelfContent
                        .opacity(showShelf ? 1 : 0)
                        .scaleEffect(showShelf ? 1.0 : 0.97)
                        .allowsHitTesting(showShelf)
                }
            }
            .animation(.easeInOut(duration: 0.14), value: showShelf)
            .padding(.horizontal, sidePad)
            .padding(.bottom, 10)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private func expandedTopBar(geom: NotchGeometryResult, height: CGFloat) -> some View {
        let centerGap = metrics.hasHardwareNotch ? metrics.notchWidth : 120
        let wingWidth = max((geom.contentWidth - centerGap) / 2, 54)
        let edgePad = geom.topEarRadius + 14

        HStack(spacing: 0) {
            // Top-Left Wing: Single Shelf Toggle Pill
            HStack(spacing: 0) {
                if coordinator.settings.enableShelf {
                    let isShelf = coordinator.expandedTab == .shelf
                    topTabPill(
                        icon: "tray.fill",
                        isSelected: isShelf,
                        badgeCount: coordinator.shelf.items.count
                    ) {
                        coordinator.expandedTab = isShelf ? .player : .shelf
                    }
                    .help(isShelf ? "Back to Now Playing" : "Open File Shelf")
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, edgePad)
            .frame(width: wingWidth, height: height)

            Spacer(minLength: 0)
                .frame(width: centerGap)

            // Top-Right Wing: Quick Shelf AirDrop + Settings Gear
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                if coordinator.settings.enableShelf,
                   coordinator.expandedTab == .shelf,
                   !coordinator.shelf.items.isEmpty {
                    Button {
                        coordinator.shelf.airDropAll()
                    } label: {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.75))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("AirDrop Shelf Files")
                }
                settingsButton
            }
            .padding(.trailing, edgePad)
            .frame(width: wingWidth, height: height)
        }
        .frame(height: height)
    }

    @ViewBuilder
    private func topTabPill(
        icon: String,
        isSelected: Bool,
        badgeCount: Int,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                if badgeCount > 0 {
                    Text("\(badgeCount)")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                }
            }
            .foregroundStyle(isSelected ? .white : .white.opacity(0.55))
            .frame(height: 22)
            .padding(.horizontal, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var shelfContent: some View {
        VStack(spacing: 8) {
            if coordinator.shelf.items.isEmpty {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        Color.white.opacity(coordinator.isDropTargeted ? 0.55 : 0.16),
                        style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                    )
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.white.opacity(coordinator.isDropTargeted ? 0.08 : 0.03))
                    )
                    .overlay {
                        VStack(spacing: 5) {
                            Image(systemName: "tray.and.arrow.down")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(.white.opacity(0.65))
                            Text("Drop files here to hold or AirDrop")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.55))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(coordinator.shelf.items) { item in
                            shelfItemChip(item)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                HStack {
                    Text("\(coordinator.shelf.items.count) \(coordinator.shelf.items.count == 1 ? "item" : "items")")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.45))
                    Spacer()
                    Button("Clear") {
                        coordinator.shelf.clear()
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func shelfItemChip(_ item: ShelfItem) -> some View {
        VStack(spacing: 5) {
            ZStack(alignment: .topTrailing) {
                Image(nsImage: coordinator.shelf.icon(for: item))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 30, height: 30)
                    .padding(.top, 4)

                Button {
                    coordinator.shelf.remove(id: item.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.7), Color.black.opacity(0.8))
                }
                .buttonStyle(.plain)
                .offset(x: 6, y: -2)
            }

            Text(item.fileName)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.82))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 62)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.08))
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture {
            coordinator.shelf.revealInFinder(item)
        }
        .onDrag {
            NSItemProvider(object: item.url as NSURL)
        }
        .help("\(item.fileName) — Drag out or click to reveal in Finder")
    }

    @ViewBuilder
    private func expandedPlayerContent(track: NowPlayingTrack, isVisible: Bool, exp: ExpandedPlayerMetrics) -> some View {
        let accent = Color(
            red: coordinator.activeVisualizerColor.r,
            green: coordinator.activeVisualizerColor.g,
            blue: coordinator.activeVisualizerColor.b
        )
        let visPlaceholderWidth = (CGFloat(coordinator.settings.visualizerBarCount) * 5.0 + 2) * exp.visScale

        VStack(spacing: 0) {
            // Top Track Info Row (artwork & visualizer are rendered by heroMediaLayer for seamless morphing)
            HStack(spacing: 12 + exp.extraHeight * 0.08) {
                Button {
                    coordinator.openPlayingApp()
                    coordinator.collapse()
                } label: {
                    Color.clear
                        .frame(width: exp.artSize, height: exp.artSize)
                        .contentShape(RoundedRectangle(cornerRadius: exp.artRadius, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Open Playing App")

                VStack(alignment: .leading, spacing: 2 + exp.extraHeight * 0.04) {
                    Text(track.title)
                        .font(.system(size: exp.titleSize, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if !track.artist.isEmpty {
                        Text(track.artist)
                            .font(.system(size: exp.artistSize, weight: .medium))
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    if !track.album.isEmpty {
                        Text(track.album)
                            .font(.system(size: exp.albumSize))
                            .foregroundStyle(.white.opacity(0.45))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Color.clear
                    .frame(width: visPlaceholderWidth, height: 18 * exp.visScale)
            }

            Spacer(minLength: 6)

            // Progress Scrubber (only ticks every 1s while expanded & playing)
            if track.duration > 1 {
                TimelineView(.periodic(from: .now, by: (isVisible && track.isPlaying && !isDraggingSeek) ? 1.0 : 86400)) { context in
                    let elapsed = isDraggingSeek ? seekDraftTime : track.currentElapsed(at: context.date)
                    let progress = min(max(elapsed / track.duration, 0), 1)

                    HStack(spacing: 8) {
                        Text(NowPlayingTrack.formatTime(elapsed))
                            .font(.system(size: exp.timeFontSize, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(minWidth: 36, alignment: .leading)

                        scrubBar(progress: progress, accent: accent, trackHeight: exp.scrubberTrackHeight) { fraction in
                            let target = fraction * track.duration
                            seekDraftTime = target
                        } onDragStateChanged: { dragging in
                            if dragging && !isDraggingSeek {
                                seekDraftTime = track.currentElapsed()
                            } else if !dragging && isDraggingSeek {
                                coordinator.seek(to: seekDraftTime)
                            }
                            isDraggingSeek = dragging
                            coordinator.isInteractingWithSlider = dragging || isDraggingVolume
                        }
                        .frame(height: exp.scrubberHitHeight)

                        Text(NowPlayingTrack.formatTime(track.duration))
                            .font(.system(size: exp.timeFontSize, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(minWidth: 36, alignment: .trailing)
                    }
                }

                Spacer(minLength: 6)
            }

            // Transport Controls (Shuffle, Previous, Play/Pause, Next, Repeat)
            HStack(spacing: exp.transportSpacing) {
                secondaryTransportButton(
                    systemName: "shuffle",
                    size: exp.secondaryButtonSize,
                    frameSize: exp.transportFrame,
                    isActive: track.shuffleMode.isActive,
                    accent: accent
                ) {
                    coordinator.toggleShuffle()
                }
                .help("Shuffle")

                transportButton(systemName: "backward.fill", size: exp.skipButtonSize, frameSize: exp.transportFrame) {
                    coordinator.previousTrack()
                }
                transportButton(
                    systemName: track.isPlaying ? "pause.fill" : "play.fill",
                    size: exp.playButtonSize,
                    frameSize: exp.transportFrame + 4
                ) {
                    coordinator.togglePlayPause()
                }
                transportButton(systemName: "forward.fill", size: exp.skipButtonSize, frameSize: exp.transportFrame) {
                    coordinator.nextTrack()
                }

                secondaryTransportButton(
                    systemName: track.repeatMode == .one ? "repeat.1" : "repeat",
                    size: exp.secondaryButtonSize,
                    frameSize: exp.transportFrame,
                    isActive: track.repeatMode.isActive,
                    accent: accent
                ) {
                    coordinator.cycleRepeat()
                }
                .help("Repeat")
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var expandedIdleContent: some View {
        VStack(spacing: 10) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "music.note")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                    Text("Nothing Playing")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                }
                Spacer()
            }

            Spacer(minLength: 0)

            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: coordinator.hudMonitor.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(width: 16)
                    scrubBar(
                        progress: isDraggingVolume ? volumeDraft : coordinator.hudMonitor.currentVolume,
                        accent: .white
                    ) { fraction in
                        volumeDraft = fraction
                        coordinator.hudMonitor.setVolume(fraction)
                    } onDragStateChanged: { dragging in
                        isDraggingVolume = dragging
                        coordinator.isInteractingWithSlider = dragging || isDraggingSeek || isDraggingBrightness
                    }
                    .frame(height: 12)
                }

                HStack(spacing: 8) {
                    Image(systemName: "sun.max.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color(red: 1.0, green: 0.84, blue: 0.35))
                        .frame(width: 16)
                    scrubBar(
                        progress: coordinator.hudMonitor.currentBrightness,
                        accent: Color(red: 1.0, green: 0.84, blue: 0.35)
                    ) { fraction in
                        coordinator.hudMonitor.setBrightness(fraction)
                    } onDragStateChanged: { dragging in
                        isDraggingBrightness = dragging
                        coordinator.isInteractingWithSlider = dragging || isDraggingSeek || isDraggingVolume
                    }
                    .frame(height: 12)
                }
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var settingsButton: some View {
        Button {
            coordinator.onOpenSettings?()
        } label: {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.60))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("NOAFANA Settings")
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard coordinator.settings.enableShelf else { return false }
        var handled = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            handled = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                var resolvedURL: URL?
                if let data = item as? Data {
                    resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                } else if let url = item as? URL {
                    resolvedURL = url
                } else if let str = item as? String {
                    resolvedURL = URL(string: str)
                }
                guard let resolvedURL else { return }
                Task { @MainActor in
                    coordinator.shelf.add(urls: [resolvedURL])
                    coordinator.expandedTab = .shelf
                }
            }
        }
        return handled
    }

    @ViewBuilder
    private func transportButton(systemName: String, size: CGFloat, frameSize: CGFloat = 28, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: frameSize, height: frameSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(NotchPressButtonStyle())
    }

    @ViewBuilder
    private func secondaryTransportButton(
        systemName: String,
        size: CGFloat = 12.5,
        frameSize: CGFloat = 28,
        isActive: Bool,
        accent: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: systemName)
                    .font(.system(size: size, weight: .semibold))
                    .foregroundStyle(isActive ? accent : .white.opacity(0.45))
                Circle()
                    .fill(accent)
                    .frame(width: 3, height: 3)
                    .opacity(isActive ? 1 : 0)
            }
            .frame(width: max(frameSize - 2, 26), height: frameSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(NotchPressButtonStyle())
    }

    @ViewBuilder
    private func scrubBar(
        progress: Double,
        accent: Color,
        trackHeight: CGFloat = 4,
        onScrub: @escaping (Double) -> Void,
        onDragStateChanged: @escaping (Bool) -> Void
    ) -> some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let clamped = min(max(progress, 0), 1)
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.16))
                    .frame(height: trackHeight)
                Capsule(style: .continuous)
                    .fill(accent)
                    .frame(width: max(trackHeight, width * CGFloat(clamped)), height: trackHeight)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        onDragStateChanged(true)
                        let fraction = min(max(Double(value.location.x / width), 0), 1)
                        onScrub(fraction)
                    }
                    .onEnded { value in
                        let fraction = min(max(Double(value.location.x / width), 0), 1)
                        onScrub(fraction)
                        onDragStateChanged(false)
                    }
            )
        }
    }

    @ViewBuilder
    private func artworkThumb(size: CGFloat, cornerRadius: CGFloat) -> some View {
        if let artwork = coordinator.currentArtwork {
            Image(nsImage: artwork)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color.white.opacity(0.12))
                .frame(width: size, height: size)
                .overlay(
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.46, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.65))
                )
        }
    }
}

private struct NotchAnimState: Equatable {
    let state: NotchPresentationState
    let geom: NotchGeometryResult
}

private struct NotchPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1.0)
            .opacity(configuration.isPressed ? 0.72 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
