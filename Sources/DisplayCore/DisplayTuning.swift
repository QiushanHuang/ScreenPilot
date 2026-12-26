import Foundation

/// Continuous adjustments only. Input, power and mute have separate commands.
public enum ControlChannel: String, CaseIterable, Codable, Sendable {
    case brightness, volume, contrast

    public var defaultCode: Int {
        switch self {
        case .brightness: 0x10
        case .volume: 0x62
        case .contrast: 0x12
        }
    }

    public var allowedCodes: [Int] {
        self == .brightness ? [defaultCode, 0x6B] : [defaultCode]
    }

    /// Accept hexadecimal VCP codes in preference order. Empty means the default
    /// code only. Never probe alternative backlight controls without a selection.
    public func parseCodes(_ text: String) -> [Int]? {
        guard text.utf8.count <= 128 else { return nil }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return [] }
        var codes = [Int]()
        let allowed = allowedCodes
        for field in value.components(separatedBy: CharacterSet(charactersIn: ",，、")) {
            let tokens = field.split(whereSeparator: \.isWhitespace)
            guard !tokens.isEmpty else { return nil }
            for token in tokens {
                let digits = token.hasPrefix("0x") || token.hasPrefix("0X") ? token.dropFirst(2) : token
                guard digits.utf8.count == 2, let code = Int(digits, radix: 16),
                      allowed.contains(code), !codes.contains(code) else { return nil }
                codes.append(code)
            }
        }
        return codes
    }
}

public struct ChannelTuning: Codable, Equatable, Sendable {
    public static let curveRange = 0.25...4.0
    public var enabled: Bool
    public var minimum: Int?
    public var maximum: Int?
    public var curve: Double
    public var inverted: Bool
    public var codes: [Int]

    public init(enabled: Bool = true, minimum: Int? = nil, maximum: Int? = nil,
                curve: Double = 1, inverted: Bool = false, codes: [Int] = []) {
        self.enabled = enabled
        self.minimum = minimum
        self.maximum = maximum
        self.curve = curve
        self.inverted = inverted
        self.codes = codes
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            enabled: values.decodeIfPresent(Bool.self, forKey: .enabled) ?? true,
            minimum: values.decodeIfPresent(Int.self, forKey: .minimum),
            maximum: values.decodeIfPresent(Int.self, forKey: .maximum),
            curve: values.decodeIfPresent(Double.self, forKey: .curve) ?? 1,
            inverted: values.decodeIfPresent(Bool.self, forKey: .inverted) ?? false,
            codes: values.decodeIfPresent([Int].self, forKey: .codes) ?? []
        )
    }

    public var codesText: String {
        codes.map { "0x" + String($0, radix: 16, uppercase: true) }.joined(separator: ", ")
    }

    /// Recheck decoded preferences too. The native helper enforces the same policy.
    public func resolvedCodes(for channel: ControlChannel) -> [Int]? {
        if codes.isEmpty { return [channel.defaultCode] }
        let allowed = channel.allowedCodes
        guard codes.count <= allowed.count, codes.allSatisfy(allowed.contains),
              Set(codes).count == codes.count else { return nil }
        return codes
    }

    /// Pin a successful probe; a later write must not try another feature on error.
    public func calibrated(for channel: ControlChannel, code: Int) -> Self? {
        guard resolvedCodes(for: channel)?.contains(code) == true else { return nil }
        var result = self
        result.codes = [code]
        if code == 0x6B && (minimum ?? 0) == 0 { result.minimum = 1 }
        return result
    }

    public func rawRange(deviceMaximum: Int) -> ClosedRange<Int>? {
        guard (1...65535).contains(deviceMaximum) else { return nil }
        // MCCS 2.2a, tables 8-4 and 8-15: avoid a black panel at white backlight
        // zero, and keep the audio mute sentinel outside the volume scale.
        let floor = codes == [0x6B] ? 1 : 0
        let ceiling = codes == [0x62] ? min(deviceMaximum, 254) : deviceMaximum
        let low = minimum ?? floor, high = maximum ?? ceiling
        guard low >= floor, low < high, high <= ceiling else { return nil }
        return low...high
    }

    /// The exponent applies to the logical fraction before hardware reversal.
    public func raw(percent: Double, deviceMaximum: Int) -> Int? {
        guard enabled, (0...100).contains(percent), Self.curveRange.contains(curve),
              let range = rawRange(deviceMaximum: deviceMaximum) else { return nil }
        let length = range.upperBound - range.lowerBound
        let level = curve == 1 ? percent * Double(length) / 100 : pow(percent / 100, curve) * Double(length)
        let step = Int(level.rounded())
        return inverted ? range.upperBound - step : range.lowerBound + step
    }

    /// A hardware key may put the reading outside a user calibration. Present the
    /// closest end of the scale but never accept an invalid device reading.
    public func percent(raw: Int, deviceMaximum: Int) -> Double? {
        guard raw >= 0, raw <= deviceMaximum, codes != [0x62] || raw <= 254,
              Self.curveRange.contains(curve), let range = rawRange(deviceMaximum: deviceMaximum) else { return nil }
        let level = min(range.upperBound, max(range.lowerBound, raw))
        let step = inverted ? range.upperBound - level : level - range.lowerBound
        let fraction = Double(step) / Double(range.upperBound - range.lowerBound)
        return 100 * (curve == 1 ? fraction : pow(fraction, 1 / curve))
    }

    /// Keep a key press effective even when the nominal increment rounds back to
    /// the same physical step. Within the software segment the shade can still
    /// change, so retain normal keyboard precision there.
    public func steppedPercent(from current: Double, increasing: Bool, fine: Bool, deviceMaximum: Int,
                               minimum: Double = 0, crossover: Double = 0) -> Double? {
        guard (0...100).contains(current), (0...100).contains(minimum),
              DisplayTuning.crossoverRange.contains(crossover), enabled, Self.curveRange.contains(curve),
              let range = rawRange(deviceMaximum: deviceMaximum) else { return nil }
        let next = SliderSteps.adjusted(current, increasing: increasing, fine: fine, minimum: minimum)
        guard next != current, current >= crossover, next >= crossover else { return next }

        let profile = DisplayTuning(crossover: crossover)
        let previousLevel = profile.brightnessLevels(for: current)
        let requestedLevel = profile.brightnessLevels(for: next)
        guard let before = raw(percent: previousLevel.hardware, deviceMaximum: deviceMaximum),
              let target = raw(percent: requestedLevel.hardware, deviceMaximum: deviceMaximum) else { return nil }
        guard before == target else { return next }
        let adjacent = before + (increasing != inverted ? 1 : -1)
        guard range.contains(adjacent), let level = percent(raw: adjacent, deviceMaximum: deviceMaximum) else {
            return next
        }
        return max(minimum, profile.brightnessPercent(hardware: level, software: 100))
    }
}

public struct DisplayTuning: Codable, Equatable, Sendable {
    public static let crossoverRange = 0.0...90.0
    public static let attemptsRange = 0...5
    public var keyboardEnabled: Bool
    public var ddcEnabled: Bool
    public var hideVolumeOSD: Bool
    public var avoidGamma: Bool
    public var crossover: Double { didSet { crossover = Self.clampedCrossover(crossover) } }
    public var audioDeviceName: String
    public var allowMute: Bool
    public var readAttempts: Int { didSet { readAttempts = Self.clampedAttempts(readAttempts) } }
    public var extendedDelay: Bool
    public var brightness: ChannelTuning
    public var volume: ChannelTuning
    public var contrast: ChannelTuning

    public init(keyboardEnabled: Bool = true, ddcEnabled: Bool = true, hideVolumeOSD: Bool = false,
                avoidGamma: Bool = true, crossover: Double = 0, audioDeviceName: String = "",
                allowMute: Bool = false, readAttempts: Int = 1, extendedDelay: Bool = false,
                brightness: ChannelTuning = .init(), volume: ChannelTuning = .init(), contrast: ChannelTuning = .init()) {
        self.keyboardEnabled = keyboardEnabled
        self.ddcEnabled = ddcEnabled
        self.hideVolumeOSD = hideVolumeOSD
        self.avoidGamma = avoidGamma
        self.crossover = Self.clampedCrossover(crossover)
        self.audioDeviceName = audioDeviceName
        self.allowMute = allowMute
        self.readAttempts = Self.clampedAttempts(readAttempts)
        self.extendedDelay = extendedDelay
        self.brightness = brightness
        self.volume = volume
        self.contrast = contrast
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            keyboardEnabled: values.decodeIfPresent(Bool.self, forKey: .keyboardEnabled) ?? true,
            ddcEnabled: values.decodeIfPresent(Bool.self, forKey: .ddcEnabled) ?? true,
            hideVolumeOSD: values.decodeIfPresent(Bool.self, forKey: .hideVolumeOSD) ?? false,
            avoidGamma: values.decodeIfPresent(Bool.self, forKey: .avoidGamma) ?? true,
            crossover: values.decodeIfPresent(Double.self, forKey: .crossover) ?? 0,
            audioDeviceName: values.decodeIfPresent(String.self, forKey: .audioDeviceName) ?? "",
            allowMute: values.decodeIfPresent(Bool.self, forKey: .allowMute) ?? false,
            readAttempts: values.decodeIfPresent(Int.self, forKey: .readAttempts) ?? 1,
            extendedDelay: values.decodeIfPresent(Bool.self, forKey: .extendedDelay) ?? false,
            brightness: values.decodeIfPresent(ChannelTuning.self, forKey: .brightness) ?? .init(),
            volume: values.decodeIfPresent(ChannelTuning.self, forKey: .volume) ?? .init(),
            contrast: values.decodeIfPresent(ChannelTuning.self, forKey: .contrast) ?? .init()
        )
    }

    private static func clampedCrossover(_ value: Double) -> Double {
        value.isFinite ? min(crossoverRange.upperBound, max(crossoverRange.lowerBound, value)) : 0
    }

    private static func clampedAttempts(_ value: Int) -> Int {
        min(attemptsRange.upperBound, max(attemptsRange.lowerBound, value))
    }

    public subscript(channel: ControlChannel) -> ChannelTuning {
        get {
            switch channel {
            case .brightness: brightness
            case .volume: volume
            case .contrast: contrast
            }
        }
        set {
            switch channel {
            case .brightness: brightness = newValue
            case .volume: volume = newValue
            case .contrast: contrast = newValue
            }
        }
    }

    /// The crossover is a slider percentage. Above it, use the full calibrated
    /// hardware range. Below it, hold the hardware minimum and vary the shade.
    public func brightnessLevels(for percent: Double) -> (hardware: Double, software: Double) {
        let value = percent.isFinite ? min(100, max(0, percent)) : 100
        guard crossover > 0 else { return (value, 100) }
        if value < crossover { return (0, 5 + 95 * (value / crossover)) }
        return (100 * ((value - crossover) / (100 - crossover)), 100)
    }

    public func brightnessPercent(hardware: Double, software: Double) -> Double {
        let value = hardware.isFinite ? min(100, max(0, hardware)) : 100
        guard crossover > 0 else { return value }
        if value == 0, software.isFinite, software < 100 {
            return crossover * ((max(5, software) - 5) / 95)
        }
        return crossover + (100 - crossover) * (value / 100)
    }
}

public enum SliderSteps {
    public static let ticks: [Double] = [0, 25, 50, 75, 100]

    /// Pointer drags only. Keyboard adjustments deliberately bypass snapping.
    public static func snap(_ percent: Double, tolerance: Double = 2) -> Double {
        let value = percent.isFinite ? min(100, max(0, percent)) : 0
        guard tolerance.isFinite, tolerance > 0 else { return value }
        let tick = (value / 25).rounded() * 25
        return abs(value - tick) <= min(12.5, tolerance) ? tick : value
    }

    public static func adjusted(_ percent: Double, increasing: Bool, fine: Bool, minimum: Double = 0) -> Double {
        let floor = minimum.isFinite ? min(100, max(0, minimum)) : 0
        guard percent.isFinite else { return floor }
        let step = 100.0 / (fine ? 64 : 16)
        // Start at the nearest tick to avoid getting stuck when display readback
        // quantizes 6.25%, for example, to 6%.
        let tick = (min(100, max(floor, percent)) / step).rounded()
        return min(100, max(floor, (tick + (increasing ? 1 : -1)) * step))
    }
}
