import AppKit
import QuartzCore
import SwiftUI

public struct VisualizerView: NSViewRepresentable {
    public let isPlaying: Bool
    public let isActive: Bool
    public let barCount: Int
    public let style: VisualizerStyle
    public let color: RGBAColor
    public let maxHeight: CGFloat
    public let isReactive: Bool
    public let reactivity: Double
    public let audioSpectrum: AudioSpectrumMonitor?

    public init(
        isPlaying: Bool,
        isActive: Bool,
        barCount: Int,
        style: VisualizerStyle,
        color: RGBAColor,
        maxHeight: CGFloat = 14,
        isReactive: Bool = false,
        reactivity: Double = 1.0,
        audioSpectrum: AudioSpectrumMonitor? = nil
    ) {
        self.isPlaying = isPlaying
        self.isActive = isActive
        self.barCount = barCount
        self.style = style
        self.color = color
        self.maxHeight = maxHeight
        self.isReactive = isReactive
        self.reactivity = reactivity
        self.audioSpectrum = audioSpectrum
    }

    public func makeNSView(context: Context) -> VisualizerCALayerView {
        VisualizerCALayerView()
    }

    public func updateNSView(_ nsView: VisualizerCALayerView, context: Context) {
        nsView.configure(
            isPlaying: isPlaying,
            isActive: isActive,
            barCount: barCount,
            style: style,
            color: color,
            maxHeight: maxHeight,
            isReactive: isReactive,
            reactivity: reactivity,
            audioSpectrum: audioSpectrum
        )
    }
}

@MainActor
public final class VisualizerCALayerView: NSView {
    private var barLayers: [CALayer] = []
    nonisolated(unsafe) private var timer: Timer?
    private var currentTimerInterval: TimeInterval = 0

    private var isPlaying = false
    private var isActive = false
    private var barCount = 4
    private var style: VisualizerStyle = .bars
    private var lastColor: RGBAColor = .defaultAccent
    private var barColor: NSColor = .white
    private var maxBarHeight: CGFloat = 14
    private var isReactive = false
    private var reactivity: Double = 1.0
    private weak var audioSpectrum: AudioSpectrumMonitor?
    private var latestLevels: [Float] = []
    private var phase: Double = 0
    private var hasConfigured = false

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        timer?.invalidate()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopTimer()
        } else if isPlaying && isActive && style != .off {
            startTimerIfNeeded()
        }
    }

    public override func layout() {
        super.layout()
        layoutBars(animated: false)
    }

    public func configure(
        isPlaying: Bool,
        isActive: Bool,
        barCount: Int,
        style: VisualizerStyle,
        color: RGBAColor,
        maxHeight: CGFloat,
        isReactive: Bool,
        reactivity: Double,
        audioSpectrum: AudioSpectrumMonitor?
    ) {
        let clampedCount = min(max(barCount, 3), 7)
        let clampedHeight = max(8, maxHeight)
        let clampedReactivity = min(max(reactivity, 0.25), 2.5)

        if hasConfigured,
           self.isPlaying == isPlaying,
           self.isActive == isActive,
           self.barCount == clampedCount,
           self.style == style,
           self.lastColor == color,
           abs(self.maxBarHeight - clampedHeight) < 0.5,
           self.isReactive == isReactive,
           abs(self.reactivity - clampedReactivity) < 0.01,
           self.audioSpectrum === audioSpectrum {
            return
        }
        hasConfigured = true

        let nsColor = NSColor(
            srgbRed: CGFloat(color.r),
            green: CGFloat(color.g),
            blue: CGFloat(color.b),
            alpha: 1.0
        )

        let needsRebuild = clampedCount != barLayers.count || style != self.style
        self.isPlaying = isPlaying
        self.isActive = isActive
        self.barCount = clampedCount
        self.style = style
        self.lastColor = color
        self.barColor = nsColor
        self.maxBarHeight = clampedHeight
        self.isReactive = isReactive
        self.reactivity = clampedReactivity
        self.audioSpectrum = audioSpectrum

        if needsRebuild {
            rebuildLayers()
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (idx, layer) in barLayers.enumerated() {
                layer.backgroundColor = barColorForIndex(idx).cgColor
            }
            CATransaction.commit()
        }

        if style == .off {
            stopTimer()
            isHidden = true
            return
        }

        isHidden = false
        if isPlaying && isActive {
            startTimerIfNeeded()
        } else {
            stopTimer()
            latestLevels.removeAll(keepingCapacity: true)
            layoutBars(animated: true)
        }
    }

    private func rebuildLayers() {
        barLayers.forEach { $0.removeFromSuperlayer() }
        barLayers.removeAll()

        guard style != .off else { return }

        for i in 0..<barCount {
            let bar = CALayer()
            bar.backgroundColor = barColorForIndex(i).cgColor
            bar.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            layer?.addSublayer(bar)
            barLayers.append(bar)
        }
        layoutBars(animated: false)
    }

    private func barColorForIndex(_ index: Int) -> NSColor {
        let middle = Double(max(barCount - 1, 1)) / 2.0
        let dist = abs(Double(index) - middle) / max(middle, 1.0)
        let alpha = CGFloat(1.0 - dist * 0.22)
        return barColor.withAlphaComponent(alpha)
    }

    private var desiredTimerInterval: TimeInterval {
        (isReactive && audioSpectrum?.isRunning == true) ? (1.0 / 20.0) : (1.0 / 5.5)
    }

    private func startTimerIfNeeded() {
        let desired = desiredTimerInterval
        if timer != nil && abs(currentTimerInterval - desired) < 0.005 {
            return
        }
        stopTimer()
        currentTimerInterval = desired
        let t = Timer(timeInterval: desired, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick()
            }
        }
        t.tolerance = desired * 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
        currentTimerInterval = 0
    }

    private func tick() {
        guard isPlaying, isActive, style != .off else {
            stopTimer()
            return
        }

        if isReactive, let spectrum = audioSpectrum, spectrum.isRunning {
            spectrum.sampleBands(into: &latestLevels, bandCount: barCount, reactivity: reactivity)
            if abs(currentTimerInterval - (1.0 / 20.0)) > 0.005 {
                startTimerIfNeeded()
                return
            }
        } else {
            phase += 0.42
            latestLevels.removeAll(keepingCapacity: true)
            if abs(currentTimerInterval - (1.0 / 5.5)) > 0.005 {
                startTimerIfNeeded()
                return
            }
        }

        layoutBars(animated: true)
    }

    private func layoutBars(animated: Bool) {
        guard !barLayers.isEmpty, bounds.width > 0, bounds.height > 0 else { return }

        let count = barLayers.count
        let barWidth: CGFloat = style == .dots ? 3.2 : 2.6
        let spacing: CGFloat = style == .dots ? 3.2 : 2.4
        let totalWidth = CGFloat(count) * barWidth + CGFloat(max(count - 1, 0)) * spacing
        let startX = (bounds.width - totalWidth) / 2.0
        let midY = bounds.height / 2.0
        let maxH = min(maxBarHeight, bounds.height)

        let usingReactive = isReactive && audioSpectrum?.isRunning == true && latestLevels.count == count

        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(usingReactive ? 0.075 : 0.24)
            CATransaction.setAnimationTimingFunction(
                CAMediaTimingFunction(name: usingReactive ? .easeOut : .easeInEaseOut)
            )
        } else {
            CATransaction.setDisableActions(true)
        }

        for (index, bar) in barLayers.enumerated() {
            let h = usingReactive
                ? reactiveHeight(for: index, maxH: maxH, barWidth: barWidth)
                : targetHeight(for: index, count: count, maxH: maxH, barWidth: barWidth)
            let x = startX + CGFloat(index) * (barWidth + spacing) + barWidth / 2.0
            bar.bounds = CGRect(x: 0, y: 0, width: barWidth, height: h)
            bar.position = CGPoint(x: x, y: midY)
            bar.cornerRadius = barWidth / 2.0
        }

        CATransaction.commit()
    }

    private func reactiveHeight(for index: Int, maxH: CGFloat, barWidth: CGFloat) -> CGFloat {
        let level = CGFloat(min(max(latestLevels[index], 0), 1))
        switch style {
        case .off:
            return barWidth
        case .dots:
            return barWidth + level * 4.5
        case .mirror:
            let mirroredIdx = abs(index - (barCount - 1) / 2)
            let symLevel = CGFloat(min(max(latestLevels[min(mirroredIdx, barCount - 1)], 0), 1))
            return max(3.2, barWidth + symLevel * (maxH - barWidth))
        case .bars:
            return max(3.2, barWidth + level * (maxH - barWidth))
        }
    }

    private func targetHeight(for index: Int, count: Int, maxH: CGFloat, barWidth: CGFloat) -> CGFloat {
        if !isPlaying {
            return barWidth + 0.6
        }

        switch style {
        case .off:
            return barWidth
        case .dots:
            let wave = 0.5 + 0.5 * sin(phase * 1.15 + Double(index) * 1.0)
            return barWidth + CGFloat(wave) * 2.8
        case .mirror:
            let center = Double(count - 1) / 2.0
            let dist = abs(Double(index) - center) / max(center, 1.0)
            let envelope = 1.0 - dist * 0.40
            let pulse = 0.40 + 0.60 * abs(sin(phase * 0.95 - dist * 1.15 + Double.random(in: -0.14...0.14)))
            return max(3.5, maxH * CGFloat(envelope * pulse))
        case .bars:
            let primary = 0.5 + 0.5 * sin(phase * 1.05 + Double(index) * 1.25)
            let secondary = 0.5 + 0.5 * cos(phase * 0.65 - Double(index) * 0.9)
            let jitter = Double.random(in: 0.82...1.05)
            let norm = min(max((primary * 0.62 + secondary * 0.38) * jitter, 0.24), 1.0)
            return max(3.5, maxH * CGFloat(norm))
        }
    }
}
