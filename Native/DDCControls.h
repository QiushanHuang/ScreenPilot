#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
#include "DDCProtocol.h"

// VESA MCCS 2.2a, tables 8-4 and 8-15. A user-supplied candidate list
// never grants access to unrelated registers (reset, input, power, etc.).
typedef enum {
    ControlBrightness,
    ControlVolume,
    ControlContrast,
    ControlMute,
    ControlInput,
    ControlPower,
    ControlCount
} DDCControl;

static inline uint8_t defaultCode(DDCControl control) {
    switch (control) {
        case ControlBrightness:
            return 0x10;
        case ControlVolume:
            return 0x62;
        case ControlContrast:
            return 0x12;
        case ControlMute:
            return 0x8d;
        case ControlInput:
            return 0x60;
        case ControlPower:
            return 0xd6;
        default:
            return 0;
    }
}
static inline bool codeAllowed(DDCControl control, uint8_t code) {
    return (code != 0 && code == defaultCode(control)) || (control == ControlBrightness && code == 0x6b);
}

// A valid "unsupported" response cannot be repaired by repeatedly reading it.
// A corrupt response (including a corrupt result byte) is still retriable.
static inline bool reportsUnsupported(const uint8_t reply[11], uint8_t code) {
    if (reply[3] != 1 || reply[0] != 0x6e || reply[1] != 0x88 || reply[2] != 2 || reply[4] != code) return false;
    uint8_t checksum = 0x50;
    for (size_t i = 0; i < 11; ++i) checksum ^= reply[i];
    return checksum == 0;
}

static inline bool normalizedReading(DDCControl control, uint16_t *current, uint16_t *maximum) {
    switch (control) {
        case ControlMute:
            // SH and MH describe screen blanking, not audio. Only SL/ML
            // belong to the mute switch. Never copy SH back into a write.
            *current &= 0xff;
            *maximum &= 0xff;
            return *maximum == 2 && (*current == 1 || *current == 2);
        case ControlVolume:
            // FFh is reserved for mute. Do not offer it as the loudest step.
            if (*maximum == 255) *maximum = 254;
            return *maximum > 0 && *maximum <= 254 && *current <= *maximum;
        case ControlBrightness:
        case ControlContrast:
            return *maximum > 0 && *current <= *maximum;
        case ControlPower:
        case ControlInput:
            return true;
        default:
            return false;
    }
}

static inline bool supportedTarget(DDCControl control, uint8_t code, uint16_t raw) {
    if (!codeAllowed(control, code)) return false;
    switch (control) {
        case ControlInput:
            return raw == 15 || raw == 16 || raw == 17 || raw == 18 || raw == 27;
        case ControlPower:
            return raw == 1 || raw == 4;
        case ControlMute:
            return raw == 1 || raw == 2;
        case ControlVolume:
            return raw <= 254;
        case ControlBrightness:
            return code != 0x6b || raw != 0;
        case ControlContrast:
            return true;
        default:
            return false;
    }
}
