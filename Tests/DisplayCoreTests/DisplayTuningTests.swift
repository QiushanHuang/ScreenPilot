import DisplayCore
import XCTest

final class DisplayTuningTests: XCTestCase {
    func testDefaultsPreserveLinearMappingAndOldProfilesGainMissingKeys() throws {
        let initial = DisplayTuning()
        XCTAssertEqual(initial.readAttempts, 1)
        XCTAssertTrue(initial.avoidGamma)
        XCTAssertFalse(initial.allowMute)
        for channel in ControlChannel.allCases {
            let tuning = initial[channel]
            XCTAssertEqual(tuning.resolvedCodes(for: channel), [channel.defaultCode])
            for maximum in [1, 16, 100, 254, 255, 1000, 65535] {
                for value in [0.0, 5, 6.25, 10, 12.5, 50, 99.8, 100] {
                    XCTAssertEqual(tuning.raw(percent: value, deviceMaximum: maximum),
                                   ControlPolicy.rawBrightness(percent: value, maximum: maximum))
                }
            }
        }

        let json = #"{"hideVolumeOSD":true,"brightness":{"minimum":5,"curve":2},"future":10}"#
        var saved = try JSONDecoder().decode(DisplayTuning.self, from: Data(json.utf8))
        XCTAssertTrue(saved.hideVolumeOSD)
        XCTAssertEqual(saved[.brightness], ChannelTuning(minimum: 5, curve: 2))
        XCTAssertEqual(saved[.volume], ChannelTuning())
        saved[.volume].enabled = false
        saved[.contrast].inverted = true
        saved[.brightness].codes = [0x6b, 0x10]
        saved.audioDeviceName = "外接音频"
        saved.readAttempts = 0
        saved.extendedDelay = true
        saved.crossover = 30
        XCTAssertEqual(try JSONDecoder().decode(DisplayTuning.self, from: JSONEncoder().encode(saved)), saved)
        XCTAssertEqual(try PropertyListDecoder().decode(DisplayTuning.self, from: PropertyListEncoder().encode(saved)), saved)
    }

    func testBoundsAreStrictForWritesAndClampKnownHardwareOutsideCalibrationForDisplay() {
        let tuning = ChannelTuning(minimum: 20, maximum: 90)
        XCTAssertEqual(tuning.raw(percent: 0, deviceMaximum: 100), 20)
        XCTAssertEqual(tuning.raw(percent: 100, deviceMaximum: 100), 90)
        XCTAssertEqual(tuning.percent(raw: 15, deviceMaximum: 100), 0)
        XCTAssertEqual(tuning.percent(raw: 99, deviceMaximum: 100), 100)
        for value in [Double.nan, .infinity, -.infinity, -1, 101] {
            XCTAssertNil(tuning.raw(percent: value, deviceMaximum: 100))
        }
        for max in [Int.min, 0, 89, 65536, Int.max] {
            XCTAssertNil(tuning.raw(percent: 50, deviceMaximum: max))
            XCTAssertNil(tuning.percent(raw: 50, deviceMaximum: max))
        }
        for raw in [Int.min, -1, 101, Int.max] {
            XCTAssertNil(tuning.percent(raw: raw, deviceMaximum: 100))
        }
        for invalid in [ChannelTuning(minimum: -1), ChannelTuning(maximum: 0),
                        ChannelTuning(minimum: 50, maximum: 50), ChannelTuning(minimum: 70, maximum: 60),
                        ChannelTuning(curve: .infinity), ChannelTuning(curve: .nan), ChannelTuning(curve: 0)] {
            XCTAssertNil(invalid.raw(percent: 50, deviceMaximum: 100))
            XCTAssertNil(invalid.percent(raw: 50, deviceMaximum: 100))
        }
        XCTAssertNil(ChannelTuning(enabled: false).raw(percent: 50, deviceMaximum: 100))
    }

    func testCurveAndInversionPreserveEveryRepresentableLevel() throws {
        for inverse in [false, true] {
            for curve in [0.25, 0.5, 1, 2, 4] {
                let tuning = ChannelTuning(minimum: 10, maximum: 230, curve: curve, inverted: inverse)
                var last = inverse ? 100.0 : 0
                for raw in 10...230 {
                    let value = try XCTUnwrap(tuning.percent(raw: raw, deviceMaximum: 255))
                    XCTAssertTrue(inverse ? value <= last : value >= last)
                    XCTAssertEqual(tuning.raw(percent: value, deviceMaximum: 255), raw)
                    last = value
                }
                XCTAssertEqual(last, inverse ? 0 : 100)
            }
        }
        XCTAssertEqual(ChannelTuning(curve: 2).raw(percent: 50, deviceMaximum: 100), 25)
        XCTAssertEqual(ChannelTuning(curve: 2, inverted: true).raw(percent: 50, deviceMaximum: 100), 75)
    }

    func testControlCodesFailClosedAcrossChannelsAndOnCorruptProfiles() throws {
        XCTAssertEqual(ControlChannel.brightness.parseCodes("   "), [])
        XCTAssertEqual(ControlChannel.brightness.parseCodes("0x6b，10"), [0x6b, 0x10])
        XCTAssertEqual(ControlChannel.brightness.parseCodes("10  6b"), [0x10, 0x6b])
        XCTAssertEqual(ControlChannel.contrast.parseCodes("12"), [0x12])
        XCTAssertEqual(ControlChannel.volume.parseCodes("0X62"), [0x62])
        for channel in ControlChannel.allCases {
            let profile = ChannelTuning(codes: channel.allowedCodes)
            XCTAssertEqual(channel.parseCodes(profile.codesText), profile.codes)
            for text in ["60", "D6", "0x8D", "04", "0x00", "10,60", "10,,6b", ",10", "10,",
                         "10,0x10", "0x", "-1", "100", "0x1234", "10x", "FF", "00", "13", "6D"] {
                XCTAssertNil(channel.parseCodes(text), text)
            }
            for code in 0...255 where !channel.allowedCodes.contains(code) {
                XCTAssertNil(ChannelTuning(codes: [code]).resolvedCodes(for: channel))
                XCTAssertNil(profile.calibrated(for: channel, code: code))
            }
            let corrupt = try JSONDecoder().decode(ChannelTuning.self, from: Data(#"{"codes":[214]}"#.utf8))
            XCTAssertNil(corrupt.resolvedCodes(for: channel))
        }
        let selected = ChannelTuning(codes: [0x6b, 0x10])
        let backlight = try XCTUnwrap(selected.calibrated(for: .brightness, code: 0x6b))
        XCTAssertEqual(backlight.raw(percent: 0, deviceMaximum: 100), 1)
        XCTAssertEqual(backlight.resolvedCodes(for: .brightness), [0x6b])
        let normal = try XCTUnwrap(selected.calibrated(for: .brightness, code: 0x10))
        XCTAssertEqual(normal.raw(percent: 0, deviceMaximum: 100), 0)
        XCTAssertNil(ChannelTuning().calibrated(for: .brightness, code: 0x6b))
    }

    func testCrossoverIsContinuousAndReversibleWithAPositiveSoftwareFloor() {
        var profile = DisplayTuning()
        for crossover in [0.0, 1.25, 15, 50, 90] {
            profile.crossover = crossover
            var previous = (hardware: 0.0, software: 0.0)
            for index in 0...1000 {
                let value = Double(index) / 10
                let levels = profile.brightnessLevels(for: value)
                XCTAssertGreaterThanOrEqual(levels.hardware, previous.hardware)
                XCTAssertGreaterThanOrEqual(levels.software, max(5, previous.software))
                XCTAssertEqual(profile.brightnessPercent(hardware: levels.hardware, software: levels.software), value, accuracy: 1e-9)
                if value >= crossover { XCTAssertEqual(levels.software, 100) }
                if value <= crossover { XCTAssertEqual(levels.hardware, 0) }
                previous = levels
            }
            XCTAssertEqual(previous.hardware, 100, accuracy: 1e-9)
            XCTAssertEqual(previous.software, 100)
        }
        profile.crossover = 20
        XCTAssertEqual(profile.brightnessLevels(for: 10).software, 52.5)
        XCTAssertEqual(profile.brightnessLevels(for: 60).hardware, 50)
        profile.crossover = 101
        XCTAssertEqual(profile.crossover, 90)
        profile.crossover = .nan
        XCTAssertEqual(profile.crossover, 0)
        profile.readAttempts = 100
        XCTAssertEqual(profile.readAttempts, 5)
        profile.readAttempts = -1
        XCTAssertEqual(profile.readAttempts, 0)
    }

    func testDragSnappingAndKeyboardSteppingAreIndependent() {
        XCTAssertEqual(SliderSteps.ticks, [0, 25, 50, 75, 100])
        for tick in SliderSteps.ticks {
            XCTAssertEqual(SliderSteps.snap(tick + 1.8), tick)
            XCTAssertEqual(SliderSteps.snap(tick - 1.8), tick)
        }
        XCTAssertEqual(SliderSteps.snap(26.01, tolerance: 1), 26.01)
        XCTAssertEqual(SliderSteps.snap(26, tolerance: 0), 26)
        XCTAssertEqual(SliderSteps.adjusted(50, increasing: true, fine: false), 56.25)
        XCTAssertEqual(SliderSteps.adjusted(50, increasing: false, fine: true), 48.4375)
        XCTAssertEqual(SliderSteps.adjusted(6.25, increasing: false, fine: false, minimum: 5), 5)
        XCTAssertEqual(SliderSteps.adjusted(99.9, increasing: true, fine: true), 100)
        XCTAssertEqual(SliderSteps.adjusted(0.2, increasing: false, fine: true), 0)
        for fine in [false, true] {
            for i in 1...99 {
                let value = Double(i)
                XCTAssertGreaterThan(SliderSteps.adjusted(value, increasing: true, fine: fine), value)
                XCTAssertLessThan(SliderSteps.adjusted(value, increasing: false, fine: fine), value)
            }
        }
    }

    func testKeysProgressOnQuantizedHardwareEvenWithSteepOrReversedCurves() throws {
        for curve in [0.25, 1, 4] {
            for inverted in [false, true] {
                let tuning = ChannelTuning(curve: curve, inverted: inverted)
                for maximum in [2, 17, 100, 255] {
                    for raw in 0...maximum {
                        let actual = try XCTUnwrap(tuning.percent(raw: raw, deviceMaximum: maximum))
                        for crossover in [0.0, 20, 90] {
                            let profile = DisplayTuning(crossover: crossover)
                            let from = profile.brightnessPercent(hardware: actual, software: 100)
                            for increasing in [false, true] {
                                for fine in [false, true] {
                                    let next = try XCTUnwrap(tuning.steppedPercent(
                                        from: from, increasing: increasing, fine: fine, deviceMaximum: maximum,
                                        crossover: crossover))
                                    if from == (increasing ? 100 : 0) {
                                        XCTAssertEqual(next, from)
                                        continue
                                    }
                                    XCTAssertTrue(increasing ? next > from : next < from)
                                    let levels = profile.brightnessLevels(for: next)
                                    let command = try XCTUnwrap(tuning.raw(percent: levels.hardware, deviceMaximum: maximum))
                                    if levels.software == 100 {
                                        XCTAssertTrue(increasing != inverted ? command > raw : command < raw)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    func testKeysPreserveSoftwareRangeAndRejectInvalidCalibration() throws {
        let profile = ChannelTuning(curve: 4)
        let first = try XCTUnwrap(profile.steppedPercent(from: 0, increasing: true, fine: true, deviceMaximum: 100))
        XCTAssertEqual(profile.raw(percent: first, deviceMaximum: 100), 1)
        XCTAssertEqual(profile.steppedPercent(from: 0, increasing: true, fine: true, deviceMaximum: 100, crossover: 20), 1.5625)
        XCTAssertEqual(profile.steppedPercent(from: 5, increasing: false, fine: true, deviceMaximum: 100, minimum: 5), 5)
        XCTAssertNil(profile.steppedPercent(from: 30, increasing: true, fine: false, deviceMaximum: 0))
        XCTAssertNil(profile.steppedPercent(from: .nan, increasing: true, fine: false, deviceMaximum: 100))
        XCTAssertNil(profile.steppedPercent(from: 30, increasing: true, fine: false, deviceMaximum: 100, crossover: 100))
        let volume = try XCTUnwrap(ChannelTuning().calibrated(for: .volume, code: 0x62))
        XCTAssertEqual(volume.raw(percent: 100, deviceMaximum: 255), 254)
        XCTAssertNil(volume.percent(raw: 255, deviceMaximum: 255))
    }
}
