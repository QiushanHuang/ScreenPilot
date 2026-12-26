import AudioToolbox
import Combine
import CoreAudio
import Foundation

/// A missing or changing audio route must leave the volume keys to macOS.
struct OutputAudioState: Equatable, Sendable {
    let name: String
    let hasNativeVolume: Bool
    static let unknown = OutputAudioState(name: "", hasNativeVolume: true)
}

protocol OutputAudioSource: AnyObject, Sendable {
    typealias Receiver = @MainActor @Sendable (OutputAudioState) -> Void
    func start(_ receive: @escaping Receiver)
    func stop()
}

@MainActor final class AudioOutput: ObservableObject {
    @Published private(set) var name = ""
    @Published private(set) var hasNativeVolume = true
    private let source: any OutputAudioSource
    private var session: UUID?

    init(source: any OutputAudioSource = CoreAudioOutputSource()) { self.source = source }

    func start() {
        guard session == nil else { return }
        let id = UUID()
        session = id
        source.start { [weak self] state in
            guard let self, self.session == id else { return }
            self.apply(state)
        }
    }

    private func apply(_ state: OutputAudioState) {
        let value = state.name.isEmpty ? OutputAudioState.unknown : state
        if value.hasNativeVolume != hasNativeVolume { hasNativeVolume = value.hasNativeVolume }
        if value.name != name { name = value.name }
    }

    func stop() {
        guard session != nil else { return }
        session = nil
        source.stop()
        apply(.unknown)
    }

    deinit { if session != nil { source.stop() } }
}

/// Only the serial worker touches HAL or owns property listener registrations.
/// We observe routing and capabilities, never the audio stream or level changes.
private final class CoreAudioOutputSource: OutputAudioSource, @unchecked Sendable {
    private struct Listener {
        let object: AudioObjectID
        var address: AudioObjectPropertyAddress
        let callback: AudioObjectPropertyListenerBlock
    }

    private let queue = DispatchQueue(label: "studio.qiushan.ScreenPilot.default-audio", qos: .utility)
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var receiver: Receiver?
    private var subscriptions: [Listener] = []
    private var device = AudioDeviceID(kAudioObjectUnknown)
    private var last: OutputAudioState?

    func start(_ receive: @escaping Receiver) {
        queue.async { [self] in
            receiver = receive
            registerSystem()
        }
    }

    func stop() {
        queue.async { [self] in
            receiver = nil
            removeListeners()
            device = AudioDeviceID(kAudioObjectUnknown)
            last = nil
        }
    }

    private func registerSystem() {
        removeListeners()
        device = AudioDeviceID(kAudioObjectUnknown)
        addListener(system, kAudioHardwarePropertyServiceRestarted, reset: true)
        guard addListener(system, kAudioHardwarePropertyDefaultOutputDevice) else {
            publish(.unknown)
            return
        }
        refresh()
    }

    private func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    @discardableResult
    private func addListener(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, reset: Bool = false) -> Bool {
        var property = address(selector)
        let callback: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self, self.receiver != nil else { return }
            if reset { self.registerSystem() } else { self.refresh() }
        }
        guard AudioObjectAddPropertyListenerBlock(object, &property, queue, callback) == noErr else { return false }
        subscriptions.append(Listener(object: object, address: property, callback: callback))
        return true
    }

    private func removeListeners(filter: (AudioObjectID) -> Bool = { _ in true }) {
        subscriptions.removeAll { entry in
            guard filter(entry.object) else { return false }
            var property = entry.address
            AudioObjectRemovePropertyListenerBlock(entry.object, &property, queue, entry.callback)
            return true
        }
    }

    private func refresh() {
        var property = address(kAudioHardwarePropertyDefaultOutputDevice)
        var output = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        if AudioObjectGetPropertyData(system, &property, 0, nil, &size, &output) != noErr {
            output = AudioDeviceID(kAudioObjectUnknown)
        }
        if device != output {
            removeListeners { $0 != system }
            device = output
            if device != kAudioObjectUnknown {
                addListener(device, kAudioObjectPropertyName)
                addListener(device, kAudioObjectPropertyControlList)
                addListener(device, kAudioDevicePropertyDeviceIsAlive)
            }
        }
        guard device != kAudioObjectUnknown, isAlive(), let name = deviceName(), !name.isEmpty else {
            publish(.unknown)
            return
        }
        publish(OutputAudioState(name: name, hasNativeVolume: hasNativeControl()))
    }

    private func publish(_ state: OutputAudioState) {
        guard let receiver, last != state else { return }
        last = state
        DispatchQueue.main.async { receiver(state) }
    }

    private func isAlive() -> Bool {
        var property = address(kAudioDevicePropertyDeviceIsAlive)
        var alive: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: alive))
        return AudioObjectGetPropertyData(device, &property, 0, nil, &size, &alive) == noErr && alive != 0
    }

    private func deviceName() -> String? {
        var property = address(kAudioObjectPropertyName)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(device, &property, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private func hasNativeControl() -> Bool {
        func writable(_ selector: AudioObjectPropertySelector, _ channel: AudioObjectPropertyElement) -> Bool {
            var property = address(selector, scope: kAudioObjectPropertyScopeOutput, element: channel)
            guard AudioObjectHasProperty(device, &property) else { return false }
            var canSet: DarwinBoolean = false
            // If the device disappeared during this query, err on the side of passing the key through.
            guard AudioObjectIsPropertySettable(device, &property, &canSet) == noErr else { return true }
            return canSet.boolValue
        }
        if writable(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyElementMain)
            || writable(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyElementMain) {
            return true
        }
        var stereo = (UInt32(1), UInt32(2))
        var size = UInt32(MemoryLayout.size(ofValue: stereo))
        var property = address(kAudioDevicePropertyPreferredChannelsForStereo, scope: kAudioObjectPropertyScopeOutput)
        if AudioObjectGetPropertyData(device, &property, 0, nil, &size, &stereo) != noErr {
            stereo = (1, 2)
        }
        return writable(kAudioDevicePropertyVolumeScalar, stereo.0) || writable(kAudioDevicePropertyVolumeScalar, stereo.1)
    }
}
