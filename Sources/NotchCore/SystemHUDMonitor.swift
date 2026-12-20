import AppKit
import ApplicationServices
import AudioToolbox
import CoreAudio
import CoreGraphics
import Foundation

public enum HUDKind: Equatable, Sendable {
    case volume
    case brightness
}

public struct HUDState: Equatable, Sendable {
    public let kind: HUDKind
    public let value: Double // 0...1
    public let isMuted: Bool

    public init(kind: HUDKind, value: Double, isMuted: Bool = false) {
        self.kind = kind
        self.value = min(max(value, 0), 1)
        self.isMuted = isMuted
    }
}

@MainActor
public protocol SystemHUDMonitoring: AnyObject {
    var currentVolume: Double { get }
    var isMuted: Bool { get }
    var currentBrightness: Double { get }
    var isMediaKeyTapActive: Bool { get }
    var mediaKeyTapMode: String? { get }
    var onHUDChange: ((HUDState) -> Void)? { get set }

    func start()
    func stop()
    func setVolume(_ value: Double)
    func toggleMute()
    func setBrightness(_ value: Double)
    func setMediaKeyInterception(enabled: Bool, volumeEnabled: Bool, brightnessEnabled: Bool)
}

@MainActor
public final class SystemHUDMonitor: SystemHUDMonitoring {
    public private(set) var currentVolume: Double = 0.5
    public private(set) var isMuted: Bool = false
    public private(set) var currentBrightness: Double = 0.5
    public var onHUDChange: ((HUDState) -> Void)?

    private var isStarted = false
    private var defaultDeviceID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)

    private var defaultDeviceListenerBlock: AudioObjectPropertyListenerBlock?
    private var volumeListenerBlock: AudioObjectPropertyListenerBlock?
    private var muteListenerBlock: AudioObjectPropertyListenerBlock?

    private var displayServicesHandle: UnsafeMutableRawPointer?
    private typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias CanChangeBrightnessFn = @convention(c) (CGDirectDisplayID) -> Bool
    private typealias RegisterBrightnessFn = @convention(c) (
        CGDirectDisplayID,
        UnsafeMutableRawPointer?,
        @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void
    ) -> Int32
    private typealias UnregisterBrightnessFn = @convention(c) (
        CGDirectDisplayID,
        UnsafeMutableRawPointer?
    ) -> Int32

    private var getBrightnessFn: GetBrightnessFn?
    private var setBrightnessFn: SetBrightnessFn?
    private var canChangeBrightnessFn: CanChangeBrightnessFn?
    private var registerBrightnessFn: RegisterBrightnessFn?
    private var unregisterBrightnessFn: UnregisterBrightnessFn?

    private var registeredBrightnessDisplayIDs: [CGDirectDisplayID] = []
    private var lastBrightnessEventTime: Date = .distantPast
    private var suppressVolumeUntil: Date = .distantPast
    private var suppressBrightnessUntil: Date = .distantPast

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var interceptVolumeKeys = false
    private var interceptBrightnessKeys = false
    public private(set) var mediaKeyTapMode: String?

    public var isMediaKeyTapActive: Bool {
        eventTap != nil
    }

    public static var isAccessibilityGranted: Bool {
        AXIsProcessTrusted()
    }

    public static var isInputMonitoringGranted: Bool {
        CGPreflightListenEventAccess()
    }

    public static func requestAccessibilityPermission() -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    public static func requestInputMonitoringPermission() -> Bool {
        CGRequestListenEventAccess()
    }

    public static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    public static func openInputMonitoringSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    public init() {
        loadDisplayServices()
    }

    public func start() {
        guard !isStarted else { return }
        isStarted = true

        setupAudioListeners()
        setupBrightnessListener()
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false

        removeDeviceListeners()
        if let block = defaultDeviceListenerBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &addr,
                DispatchQueue.main,
                block
            )
            defaultDeviceListenerBlock = nil
        }

        if let unregisterBrightnessFn {
            let selfPtr = Unmanaged.passUnretained(self).toOpaque()
            for id in registeredBrightnessDisplayIDs {
                _ = unregisterBrightnessFn(id, selfPtr)
            }
            registeredBrightnessDisplayIDs.removeAll()
        }

        stopMediaKeyTap()
    }

    public func setMediaKeyInterception(enabled: Bool, volumeEnabled: Bool, brightnessEnabled: Bool) {
        interceptVolumeKeys = enabled && volumeEnabled
        interceptBrightnessKeys = enabled && brightnessEnabled

        if enabled && (volumeEnabled || brightnessEnabled) {
            if eventTap == nil {
                startMediaKeyTap()
            }
        } else {
            stopMediaKeyTap()
        }
    }

    private func startMediaKeyTap() {
        guard eventTap == nil, AXIsProcessTrusted() else { return }
        let mask = CGEventMask(1 << 14) // NX_SYSDEFINED
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        var mode: String?
        var createdTap: CFMachPort?

        // Prefer .cghidEventTap so media keys are intercepted before Control Center / Bezel HUD handles them.
        if let hidTap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: Self.mediaKeyTapCallback,
            userInfo: selfPtr
        ) {
            createdTap = hidTap
            mode = "HID"
        } else if let sessionTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: Self.mediaKeyTapCallback,
            userInfo: selfPtr
        ) {
            createdTap = sessionTap
            mode = "Session"
        }

        guard let tap = createdTap else {
            mediaKeyTapMode = nil
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        eventTap = tap
        runLoopSource = source
        mediaKeyTapMode = mode
    }

    private func stopMediaKeyTap() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
        mediaKeyTapMode = nil
    }

    private static let mediaKeyTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else { return Unmanaged.passUnretained(event) }
        let monitor = Unmanaged<SystemHUDMonitor>.fromOpaque(userInfo).takeUnretainedValue()

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            MainActor.assumeIsolated {
                if let tap = monitor.eventTap {
                    CGEvent.tapEnable(tap: tap, enable: true)
                }
            }
            return Unmanaged.passUnretained(event)
        }

        guard type.rawValue == 14, let nsEvent = NSEvent(cgEvent: event) else {
            return Unmanaged.passUnretained(event)
        }
        guard nsEvent.subtype.rawValue == 8 else {
            return Unmanaged.passUnretained(event)
        }

        let data1 = nsEvent.data1
        let keyCode = (data1 & 0xFFFF0000) >> 16
        let keyFlags = data1 & 0x0000FFFF
        let keyState = (keyFlags & 0xFF00) >> 8
        let isKeyDown = (keyState == 0x0A)
        let isFine = nsEvent.modifierFlags.contains([.shift, .option])
        let step: Double = isFine ? (1.0 / 64.0) : (1.0 / 16.0)

        let handled = MainActor.assumeIsolated { () -> Bool in
            switch keyCode {
            case 0 where monitor.interceptVolumeKeys: // Sound Up
                if isKeyDown {
                    if monitor.defaultDeviceID != AudioObjectID(kAudioObjectUnknown) {
                        monitor.currentVolume = monitor.readVolume(for: monitor.defaultDeviceID)
                    }
                    let next = min(max(monitor.currentVolume + step, 0), 1)
                    monitor.setVolume(next)
                    monitor.onHUDChange?(HUDState(kind: .volume, value: next, isMuted: false))
                }
                return true
            case 1 where monitor.interceptVolumeKeys: // Sound Down
                if isKeyDown {
                    if monitor.defaultDeviceID != AudioObjectID(kAudioObjectUnknown) {
                        monitor.currentVolume = monitor.readVolume(for: monitor.defaultDeviceID)
                    }
                    let next = min(max(monitor.currentVolume - step, 0), 1)
                    monitor.setVolume(next)
                    monitor.onHUDChange?(HUDState(kind: .volume, value: next, isMuted: monitor.isMuted))
                }
                return true
            case 7 where monitor.interceptVolumeKeys: // Mute
                if isKeyDown {
                    if monitor.defaultDeviceID != AudioObjectID(kAudioObjectUnknown) {
                        monitor.isMuted = monitor.readMute(for: monitor.defaultDeviceID)
                        monitor.currentVolume = monitor.readVolume(for: monitor.defaultDeviceID)
                    }
                    monitor.toggleMute()
                    monitor.onHUDChange?(HUDState(kind: .volume, value: monitor.currentVolume, isMuted: monitor.isMuted))
                }
                return true
            case 2 where monitor.interceptBrightnessKeys: // Brightness Up
                if isKeyDown {
                    monitor.currentBrightness = monitor.readBrightness()
                    let next = min(max(monitor.currentBrightness + step, 0), 1)
                    monitor.setBrightness(next)
                    monitor.onHUDChange?(HUDState(kind: .brightness, value: next, isMuted: false))
                }
                return true
            case 3 where monitor.interceptBrightnessKeys: // Brightness Down
                if isKeyDown {
                    monitor.currentBrightness = monitor.readBrightness()
                    let next = min(max(monitor.currentBrightness - step, 0), 1)
                    monitor.setBrightness(next)
                    monitor.onHUDChange?(HUDState(kind: .brightness, value: next, isMuted: false))
                }
                return true
            default:
                return false
            }
        }

        return handled ? nil : Unmanaged.passUnretained(event)
    }

    public func setVolume(_ value: Double) {
        let clamped = Float32(min(max(value, 0), 1))
        guard defaultDeviceID != AudioObjectID(kAudioObjectUnknown) else { return }

        var addr = volumePropertyAddress(for: defaultDeviceID)
        var mutable = clamped
        let size = UInt32(MemoryLayout<Float32>.size)
        suppressVolumeUntil = Date().addingTimeInterval(0.18)
        let status = AudioObjectSetPropertyData(defaultDeviceID, &addr, 0, nil, size, &mutable)
        if status == noErr {
            currentVolume = Double(clamped)
            if clamped > 0.005, isMuted {
                setMute(false)
            }
        }
    }

    public func toggleMute() {
        setMute(!isMuted)
    }

    private func setMute(_ muted: Bool) {
        guard defaultDeviceID != AudioObjectID(kAudioObjectUnknown) else { return }
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(defaultDeviceID, &addr) else { return }
        var val: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        suppressVolumeUntil = Date().addingTimeInterval(0.18)
        let status = AudioObjectSetPropertyData(defaultDeviceID, &addr, 0, nil, size, &val)
        if status == noErr {
            isMuted = muted
        }
    }

    public func setBrightness(_ value: Double) {
        let clamped = Float(min(max(value, 0), 1))
        guard let setBrightnessFn else { return }
        let targetID = primaryBrightnessDisplayID()
        suppressBrightnessUntil = Date().addingTimeInterval(0.18)
        _ = setBrightnessFn(targetID, clamped)
        currentBrightness = Double(clamped)
    }

    // MARK: - CoreAudio Listeners

    private func setupAudioListeners() {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.bindDefaultOutputDevice(emitHUD: false)
            }
        }
        defaultDeviceListenerBlock = block
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            DispatchQueue.main,
            block
        )

        bindDefaultOutputDevice(emitHUD: false)
    }

    private func bindDefaultOutputDevice(emitHUD: Bool) {
        removeDeviceListeners()

        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID)
        guard status == noErr, deviceID != AudioObjectID(kAudioObjectUnknown) else {
            defaultDeviceID = AudioObjectID(kAudioObjectUnknown)
            return
        }

        defaultDeviceID = deviceID
        currentVolume = readVolume(for: deviceID)
        isMuted = readMute(for: deviceID)

        if emitHUD {
            onHUDChange?(HUDState(kind: .volume, value: currentVolume, isMuted: isMuted))
        }

        var vAddr = volumePropertyAddress(for: deviceID)
        let vBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.handleVolumeChanged()
            }
        }
        volumeListenerBlock = vBlock
        AudioObjectAddPropertyListenerBlock(deviceID, &vAddr, DispatchQueue.main, vBlock)

        var mAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &mAddr) {
            let mBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                MainActor.assumeIsolated {
                    self?.handleVolumeChanged()
                }
            }
            muteListenerBlock = mBlock
            AudioObjectAddPropertyListenerBlock(deviceID, &mAddr, DispatchQueue.main, mBlock)
        }
    }

    private func removeDeviceListeners() {
        guard defaultDeviceID != AudioObjectID(kAudioObjectUnknown) else { return }
        if let vBlock = volumeListenerBlock {
            var vAddr = volumePropertyAddress(for: defaultDeviceID)
            AudioObjectRemovePropertyListenerBlock(defaultDeviceID, &vAddr, DispatchQueue.main, vBlock)
            volumeListenerBlock = nil
        }
        if let mBlock = muteListenerBlock {
            var mAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(defaultDeviceID, &mAddr, DispatchQueue.main, mBlock)
            muteListenerBlock = nil
        }
    }

    private func handleVolumeChanged() {
        guard defaultDeviceID != AudioObjectID(kAudioObjectUnknown) else { return }
        let newVol = readVolume(for: defaultDeviceID)
        let newMute = readMute(for: defaultDeviceID)

        if Date() < suppressVolumeUntil {
            currentVolume = newVol
            isMuted = newMute
            return
        }

        let volChanged = abs(newVol - currentVolume) > 0.004
        let muteChanged = newMute != isMuted
        currentVolume = newVol
        isMuted = newMute

        if volChanged || muteChanged {
            onHUDChange?(HUDState(kind: .volume, value: newVol, isMuted: newMute))
        }
    }

    private func volumePropertyAddress(for deviceID: AudioObjectID) -> AudioObjectPropertyAddress {
        var virtualAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &virtualAddr) {
            return virtualAddr
        }
        return AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: 1
        )
    }

    private func readVolume(for deviceID: AudioObjectID) -> Double {
        var addr = volumePropertyAddress(for: deviceID)
        var vol: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &vol)
        return status == noErr ? min(max(Double(vol), 0), 1) : currentVolume
    }

    private func readMute(for deviceID: AudioObjectID) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &addr) else { return false }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &muted)
        return status == noErr ? (muted != 0) : false
    }

    // MARK: - DisplayServices Brightness Listener

    private func loadDisplayServices() {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let handle = dlopen(path, RTLD_LAZY) else { return }
        displayServicesHandle = handle

        if let p = dlsym(handle, "DisplayServicesGetBrightness") {
            getBrightnessFn = unsafeBitCast(p, to: GetBrightnessFn.self)
        }
        if let p = dlsym(handle, "DisplayServicesSetBrightness") {
            setBrightnessFn = unsafeBitCast(p, to: SetBrightnessFn.self)
        }
        if let p = dlsym(handle, "DisplayServicesCanChangeBrightness") {
            canChangeBrightnessFn = unsafeBitCast(p, to: CanChangeBrightnessFn.self)
        }
        if let p = dlsym(handle, "DisplayServicesRegisterForBrightnessChangeNotifications") {
            registerBrightnessFn = unsafeBitCast(p, to: RegisterBrightnessFn.self)
        }
        if let p = dlsym(handle, "DisplayServicesUnregisterForBrightnessChangeNotifications") {
            unregisterBrightnessFn = unsafeBitCast(p, to: UnregisterBrightnessFn.self)
        }
    }

    private func primaryBrightnessDisplayID() -> CGDirectDisplayID {
        if let first = registeredBrightnessDisplayIDs.first {
            return first
        }
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        if CGGetOnlineDisplayList(8, &ids, &count) == .success {
            let active = Array(ids.prefix(Int(count)))
            if let builtIn = active.first(where: { CGDisplayIsBuiltin($0) != 0 }) {
                return builtIn
            }
            if let controllable = active.first(where: { canChangeBrightnessFn?($0) == true }) {
                return controllable
            }
        }
        return CGMainDisplayID()
    }

    private func controllableDisplayIDs() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        guard CGGetOnlineDisplayList(8, &ids, &count) == .success else {
            return [CGMainDisplayID()]
        }
        let online = Array(ids.prefix(Int(count)))
        let filtered = online.filter { id in
            if let canChangeBrightnessFn {
                return canChangeBrightnessFn(id)
            }
            return CGDisplayIsBuiltin(id) != 0
        }
        return filtered.isEmpty ? [CGMainDisplayID()] : filtered
    }

    private static let brightnessCallback: @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void = { _, observerPtr in
        guard let observerPtr else { return }
        let monitor = Unmanaged<SystemHUDMonitor>.fromOpaque(observerPtr).takeUnretainedValue()
        Task { @MainActor in
            monitor.handleBrightnessChanged()
        }
    }

    private func setupBrightnessListener() {
        let targetIDs = controllableDisplayIDs()
        registeredBrightnessDisplayIDs = targetIDs
        currentBrightness = readBrightness(for: primaryBrightnessDisplayID())
        guard let registerBrightnessFn else { return }

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        for id in targetIDs {
            // DisplayServices invokes callback(infoOrNil, observerPtr) — observer is the 2nd parameter.
            _ = registerBrightnessFn(id, selfPtr, Self.brightnessCallback)
        }
    }

    private func handleBrightnessChanged() {
        let displayID = primaryBrightnessDisplayID()
        let newBrightness = readBrightness(for: displayID)

        if Date() < suppressBrightnessUntil {
            currentBrightness = newBrightness
            return
        }

        let delta = abs(newBrightness - currentBrightness)
        let now = Date()
        let recentlyActive = now.timeIntervalSince(lastBrightnessEventTime) < 1.5
        let atExtreme = (newBrightness <= 0.001 || newBrightness >= 0.999) && delta > 0.0005

        // Ignore tiny ambient auto-brightness sensor drift when idle, but catch all user adjustments.
        guard delta > 0.006 || (recentlyActive && delta > 0.001) || atExtreme else {
            currentBrightness = newBrightness
            return
        }

        currentBrightness = newBrightness
        lastBrightnessEventTime = now
        onHUDChange?(HUDState(kind: .brightness, value: newBrightness, isMuted: false))
    }

    private func readBrightness(for displayID: CGDirectDisplayID? = nil) -> Double {
        guard let getBrightnessFn else { return currentBrightness }
        let id = displayID ?? primaryBrightnessDisplayID()
        var val: Float = 0
        let status = getBrightnessFn(id, &val)
        return status == 0 ? min(max(Double(val), 0), 1) : currentBrightness
    }
}
