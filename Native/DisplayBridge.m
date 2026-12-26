@import Foundation;
@import IOKit;
@import CoreGraphics;
#include <dlfcn.h>
#include <errno.h>
#include <math.h>
#include "ioregistry.h"
#include "DDCControls.h"
#include "ControlSafety.h"

extern IOReturn IOAVServiceReadI2C(IOAVServiceRef, uint32_t, uint32_t, void *, uint32_t);
extern IOReturn IOAVServiceWriteI2C(IOAVServiceRef, uint32_t, uint32_t, void *, uint32_t);

static void output(id value) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:value options:NSJSONWritingSortedKeys error:nil];
    fwrite(data.bytes, 1, data.length, stdout);
    puts("");
}
static int fail(NSString *message) {
    output(@{@"ok" : @NO, @"error" : message});
    return 1;
}

typedef Boolean (*HDRModeEnabled)(CGDirectDisplayID);
static NSDictionary *identity(DisplayInfos d, HDRModeEnabled hdrModeEnabled) {
    NSMutableDictionary *entry = [NSMutableDictionary dictionaryWithDictionary:@{
        @"id" : @(d.id),
        @"uuid" : d.uuid ?: @"",
        @"location" : d.ioLocation ?: @"",
        @"name" : d.productName ?: @"Display",
        @"builtIn" : @(CGDisplayIsBuiltin(d.id)),
        @"serial" : @(d.serial),
        @"vendor" : @(d.vendor),
        @"model" : @(d.model)
    }];
    // Missing support for querying HDR is distinct from HDR being off.
    if (hdrModeEnabled) entry[@"hdr"] = hdrModeEnabled(d.id) ? @YES : @NO;
    return entry;
}
static bool number(const char *text, unsigned long *out) {
    if (!text || !*text || strspn(text, "0123456789") != strlen(text)) return false;
    errno = 0;
    *out = strtoul(text, NULL, 10);
    return errno != ERANGE;
}

typedef enum { RouteAuto, RouteDDC, RouteNative } BrightnessRoute;
typedef struct {
    unsigned attempts;
    bool extendedDelay;
    bool liveBrightness;
    BrightnessRoute brightnessRoute;
    bool probe[ControlCount];
    uint8_t codes[ControlCount][2];
    unsigned counts[ControlCount];
} DDCOptions;

static NSString *const names[ControlCount] = {@"brightness", @"volume", @"contrast", @"mute", @"input", @"power"};
static DDCControl controlForName(NSString *name) {
    for (DDCControl c = 0; c < ControlCount; c++)
        if ([names[c] isEqual:name]) return c;
    return ControlCount;
}
static bool integerInRange(id value, unsigned low, unsigned high) {
    if (![value isKindOfClass:[NSNumber class]] || CFGetTypeID((CFTypeRef)value) == CFBooleanGetTypeID() ||
        CFNumberIsFloatType((CFNumberRef)value))
        return false;
    return [value longLongValue] >= low && [value unsignedLongLongValue] <= high;
}
static bool booleanOption(id value) {
    return [value isKindOfClass:[NSNumber class]] && CFGetTypeID((CFTypeRef)value) == CFBooleanGetTypeID();
}

// Legacy callers pass no options. Validate the entire trailing object before
// accessing a device, including fields not selected by this particular probe.
static bool parseOptions(const char *json, DDCOptions *options) {
    *options = (DDCOptions){.attempts = 1};
    for (DDCControl c = 0; c < ControlCount; c++) {
        options->counts[c] = 1;
        options->codes[c][0] = defaultCode(c);
    }
    options->probe[ControlBrightness] = options->probe[ControlInput] = options->probe[ControlPower] = true;
    if (!json) return true;
    if (strlen(json) > 2048) return false;
    NSData *bytes = [NSData dataWithBytes:json length:strlen(json)];
    NSDictionary *spec = [NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil];
    if (![spec isKindOfClass:[NSDictionary class]]) return false;
    for (NSString *field in spec) {
        id value = spec[field];
        if ([field isEqual:@"attempts"]) {
            if (!integerInRange(value, 1, 5)) return false;
            options->attempts = [value unsignedIntValue];
        } else if ([field isEqual:@"extendedDelay"]) {
            if (!booleanOption(value)) return false;
            options->extendedDelay = [value boolValue];
        } else if ([field isEqual:@"liveBrightness"]) {
            if (!booleanOption(value)) return false;
            options->liveBrightness = [value boolValue];
        } else if ([field isEqual:@"nativeBrightness"]) {
            if (!booleanOption(value)) return false;
            options->brightnessRoute = [value boolValue] ? RouteNative : RouteDDC;
        } else if ([field isEqual:@"features"]) {
            if (![value isKindOfClass:[NSArray class]] || [value count] > ControlCount) return false;
            memset(options->probe, 0, sizeof(options->probe));
            for (NSString *feature in value) {
                DDCControl c = controlForName(feature);
                if (c == ControlCount || options->probe[c]) return false;
                options->probe[c] = true;
            }
        } else {
            DDCControl c;
            if ([field isEqual:@"brightnessCodes"])
                c = ControlBrightness;
            else if ([field isEqual:@"contrastCodes"])
                c = ControlContrast;
            else if ([field isEqual:@"volumeCodes"])
                c = ControlVolume;
            else
                return false;
            if (![value isKindOfClass:[NSArray class]] || [value count] == 0 || [value count] > 2) return false;
            unsigned count = 0;
            for (NSNumber *entry in value) {
                if (!integerInRange(entry, 1, 255)) return false;
                uint8_t code = [entry unsignedCharValue];
                if (!codeAllowed(c, code) || (count > 0 && options->codes[c][0] == code)) return false;
                options->codes[c][count++] = code;
            }
            options->counts[c] = count;
        }
    }
    return true;
}

static NSDictionary *readError(uint8_t code, NSString *reason) {
    return @{@"ok" : @NO, @"code" : @(code), @"error" : reason};
}
static NSDictionary *readVCP(DDCTransport t, DDCControl control, uint8_t code, const DDCOptions *options) {
    // The IOAV data address is transmitted as the source byte. Include it
    // in the Get VCP checksum even though it is not part of the payload.
    uint8_t request[] = {0x82, 0x01, code, (uint8_t)(0x6e ^ 0x51 ^ 0x82 ^ 0x01 ^ code)};
    IOReturn lastError = kIOReturnSuccess;
    for (unsigned attempt = 0; attempt < options->attempts; attempt++) {
        if (attempt) usleep(40000);
        usleep(10000);
        IOReturn e = IOAVServiceWriteI2C(t.service, t.chipAddress, 0x51, request, sizeof(request));
        lastError = e;
        if (e) continue;
        usleep(options->extendedDelay ? 120000 : 60000);
        uint8_t reply[11] = {0};
        e = IOAVServiceReadI2C(t.service, t.chipAddress, 0, reply, sizeof(reply));
        lastError = e;
        if (getenv("SCREENPILOT_DDC_TRACE")) {
            fprintf(stderr, "chip=%02x code=%02x result=%08x bytes=", t.chipAddress, code, e);
            for (int i = 0; i < 11; i++) fprintf(stderr, "%02x ", reply[i]);
            fprintf(stderr, "\n");
        }
        if (e) continue;
        if (reportsUnsupported(reply, code)) return readError(code, @"显示器不支持该功能");
        if (!validVCPReply(reply, sizeof(reply), code)) continue;
        uint16_t current = (reply[8] << 8) | reply[9], maximum = (reply[6] << 8) | reply[7];
        if (!normalizedReading(control, &current, &maximum)) return readError(code, @"读回值或范围无效");
        return @{@"ok" : @YES, @"code" : @(code), @"current" : @(current), @"maximum" : @(maximum)};
    }
    if (lastError != kIOReturnSuccess)
        return readError(code, [NSString stringWithFormat:@"接口未响应（0x%08x），请检查 DDC/CI 与线缆", lastError]);
    return readError(code, @"没有有效 DDC 回执（可能不支持或 DDC/CI 未开启）");
}

static NSDictionary *readControl(DDCTransport t, DDCControl c, const DDCOptions *options) {
    NSDictionary *result = nil;
    for (unsigned i = 0; i < options->counts[c]; i++) {
        if (i) usleep(80000);
        result = readVCP(t, c, options->codes[c][i], options);
        if ([result[@"ok"] boolValue]) break;
    }
    return result;
}
static bool writeVCP(DDCTransport t, uint8_t code, uint16_t value) {
    uint8_t b[] = {0x84, 0x03, code, (uint8_t)(value >> 8), (uint8_t)value, 0};
    b[5] = 0x6e ^ 0x51 ^ b[0] ^ b[1] ^ b[2] ^ b[3] ^ b[4];
    return IOAVServiceWriteI2C(t.service, t.chipAddress, 0x51, b, sizeof(b)) == kIOReturnSuccess;
}

// The live preflight already verified the exact target. Avoid a duplicate
// write, its settling delay and a second read on coarse display scales.
static int unchanged(NSDictionary *reading, bool native) {
    NSMutableDictionary *result = [NSMutableDictionary dictionaryWithDictionary:reading];
    result[@"native"] = native ? @YES : @NO;
    result[@"verified"] = @YES;
    result[@"unchanged"] = @YES;
    output(result);
    return 0;
}

// The caller coalesces intermediate brightness updates and verifies the final
// value with a separate get. A successful send provides no new current value.
static int submittedBrightness(NSDictionary *before, bool native) {
    NSMutableDictionary *result = [NSMutableDictionary dictionaryWithDictionary:@{
        @"ok" : @YES, @"submitted" : @YES, @"verified" : @NO,
        @"native" : native ? @YES : @NO, @"maximum" : before[@"maximum"]
    }];
    if (!native) result[@"code"] = before[@"code"];
    output(result);
    return 0;
}

static int writeControl(DDCTransport t, DDCControl c, uint16_t raw, const DDCOptions *options) {
    // Writing the next candidate after a timeout could adjust two different
    // controls. Only the single code selected by a prior probe may be used.
    if (options->counts[c] != 1) return fail(@"请先检测并确定唯一的 VCP 代码");
    uint8_t code = options->codes[c][0];
    if (!supportedTarget(c, code, raw)) return fail(@"不支持的控制值");
    bool verify = c != ControlInput && c != ControlPower;
    NSDictionary *before = nil;
    if (verify) {
        before = readVCP(t, c, code, options);
        if (![before[@"ok"] boolValue] || raw > [before[@"maximum"] unsignedIntValue])
            return fail(@"无法验证显示器控制范围，请重新检测");
        if ([before[@"current"] unsignedIntValue] == raw) return unchanged(before, false);
    }
    if (!writeVCP(t, code, raw)) return fail(@"DDC 写入失败");
    if (c == ControlBrightness && options->liveBrightness) return submittedBrightness(before, false);
    if (!verify) {
        output(@{@"ok" : @YES, @"verified" : @NO, @"message" : @"命令已发送，请观察屏幕确认"});
        return 0;
    }
    usleep(120000);
    NSDictionary *after = readVCP(t, c, code, options);
    if (![after[@"ok"] boolValue]) return fail(@"命令已发送，但无法读回结果，请重新检测");
    NSMutableDictionary *result = [NSMutableDictionary dictionaryWithDictionary:after];
    result[@"native"] = @NO;
    result[@"verified"] =
        ([after[@"current"] unsignedIntValue] == raw && [before[@"maximum"] isEqual:after[@"maximum"]]) ? @YES : @NO;
    output(result);
    return 0;
}

typedef int (*GetBrightness)(CGDirectDisplayID, float *);
typedef int (*SetBrightness)(CGDirectDisplayID, float);
typedef struct {
    GetBrightness get;
    SetBrightness set;
} NativeBrightness;

static NativeBrightness nativeAPI(void) {
    void *lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY);
    if (!lib) return (NativeBrightness){0};
    return (NativeBrightness){.get = (GetBrightness)dlsym(lib, "DisplayServicesGetBrightness"),
                              .set = (SetBrightness)dlsym(lib, "DisplayServicesSetBrightness")};
}
static NSDictionary *readNative(NativeBrightness api, CGDirectDisplayID display) {
    float level = 0;
    if (!api.get || !api.set || api.get(display, &level) || !isfinite(level) || level < 0 || level > 1) return nil;
    return @{@"ok" : @YES, @"current" : @(lroundf(level * 1000)), @"maximum" : @1000};
}
static int writeNative(NativeBrightness api, CGDirectDisplayID display, uint16_t raw, NSDictionary *before, bool live) {
    if (raw > [before[@"maximum"] unsignedIntValue]) return fail(@"原生亮度超出范围");
    if (api.set(display, (float)raw / 1000)) return fail(@"原生亮度设置失败");
    if (live) return submittedBrightness(before, true);
    usleep(80000);
    NSDictionary *reading = readNative(api, display);
    if (!reading) return fail(@"命令已发送，但无法读回亮度");
    NSMutableDictionary *result = [NSMutableDictionary dictionaryWithDictionary:reading];
    result[@"verified"] = abs([reading[@"current"] intValue] - (int)raw) <= 10 ? @YES : @NO;
    result[@"native"] = @YES;
    output(result);
    return 0;
}
static int getResult(DDCControl c, NSDictionary *reading, bool native) {
    if (![reading[@"ok"] boolValue]) return fail(reading[@"error"] ?: @"读取失败");
    NSMutableDictionary *result = [NSMutableDictionary dictionaryWithDictionary:reading];
    result[names[c]] = reading;
    result[@"native"] = native ? @YES : @NO;
    output(result);
    return 0;
}

static int execute(DisplayInfos *display, DDCOptions options, bool probe, bool set, DDCControl control,
                   uint16_t raw) {
    bool builtin = CGDisplayIsBuiltin(display->id);
    bool needsBrightness = probe ? options.probe[ControlBrightness] : control == ControlBrightness;
    bool apple = display->vendor == 0x0610;
    // Never reinterpret a DDC drag target using the built-in panel's 0...1000 scale.
    if (options.liveBrightness && builtin && options.brightnessRoute == RouteDDC)
        return fail(@"内置屏仅支持原生亮度");
    // Apple external displays can expose both routes with different scales.
    // A write must use the route that produced the calibrated raw value.
    if (apple && !builtin && set && needsBrightness && options.brightnessRoute == RouteAuto)
        return fail(@"请先确认 Apple 外接屏的亮度控制方式");
    bool tryNative =
        builtin ||
        (apple && (options.brightnessRoute == RouteNative || (!set && options.brightnessRoute == RouteAuto)));
    NSMutableDictionary *result = [NSMutableDictionary dictionaryWithObjectsAndKeys:@YES, @"ok", @NO, @"native", nil];
    if (needsBrightness && (tryNative || options.brightnessRoute == RouteNative)) {
        NativeBrightness api = tryNative ? nativeAPI() : (NativeBrightness){0};
        NSDictionary *reading = readNative(api, display->id);
        if (reading) {
            if (set && [reading[@"current"] unsignedIntValue] == raw) return unchanged(reading, true);
            if (set) return writeNative(api, display->id, raw, reading, options.liveBrightness);
            if (!probe) return getResult(ControlBrightness, reading, true);
            result[@"native"] = @YES;
            result[@"brightness"] = reading;
            options.probe[ControlBrightness] = false;
        } else if (builtin || options.brightnessRoute == RouteNative) {
            return fail(@"系统原生亮度接口不可用，请重新检测");
        }
    }
    if (builtin) {
        if (!probe) return fail(@"内置屏仅支持原生亮度");
        output(result);
        return 0;
    }

    const bool blocked = powerControlBlocked(display->vendor, display->model);
    if (!probe && control == ControlPower && blocked) return fail(@"此型号电源控制曾造成雪花屏，已禁用");
    if (probe && blocked && options.probe[ControlPower]) {
        result[@"power"] = readError(0xd6, @"此型号电源控制曾造成雪花屏，已禁用");
        options.probe[ControlPower] = false;
    }
    bool needsDDC = !probe;
    for (DDCControl c = 0; c < ControlCount; c++) needsDDC |= options.probe[c];
    if (!needsDDC) {
        output(result);
        return 0;
    }
    DDCTransport transport = getDisplayDDCTransport(display);
    if (!transport.service && ![result[@"native"] boolValue]) return fail(@"当前连接没有可用 DDC 通道");
    if (set) return writeControl(transport, control, raw, &options);
    if (!probe) return getResult(control, readControl(transport, control, &options), false);

    bool didRead = false;
    for (DDCControl c = 0; c < ControlCount; c++) {
        if (!options.probe[c]) continue;
        if (!transport.service) {
            result[names[c]] = readError(options.codes[c][0], @"当前连接没有可用 DDC 通道");
            continue;
        }
        if (didRead) usleep(80000);
        result[names[c]] = readControl(transport, c, &options);
        didRead = true;
    }
    output(result);
    return 0;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc < 2) return fail(@"Missing command");
        const char *json = NULL;
        if (argc >= 4 && strcmp(argv[argc - 2], "--ddc-options") == 0) {
            json = argv[argc - 1];
            argc -= 2;
        }
        DDCOptions options;
        if (!parseOptions(json, &options)) return fail(@"DDC 选项或控制代码无效");
        if (options.liveBrightness &&
            (argc != 7 || strcmp(argv[1], "set") != 0 || strcmp(argv[5], "brightness") != 0))
            return fail(@"实时调节仅支持设置亮度");

        // One process per operation isolates private API failure and gives the parent a hard timeout.
        DisplayInfos displays[MAX_DISPLAYS] = {0};
        unsigned count = getOnlineDisplayInfos(displays);
        NSString *command = @(argv[1]);
        if ([command isEqual:@"list"]) {
            if (argc != 2) return fail(@"Invalid list arguments");
            // CoreDisplay is already linked by the discovery backend. Resolve
            // its optional query only when listing, never for each drag event.
            HDRModeEnabled hdr = (HDRModeEnabled)dlsym(RTLD_DEFAULT, "CoreDisplay_Display_IsHDRModeEnabled");
            NSMutableArray *list = [NSMutableArray array];
            for (unsigned i = 0; i < count; i++) [list addObject:identity(displays[i], hdr)];
            output(@{@"ok" : @YES, @"displays" : list});
            return 0;
        }
        if (argc < 5) return fail(@"Missing exact device identity");
        unsigned long displayID = 0;
        if (!number(argv[2], &displayID) || displayID > UINT32_MAX) return fail(@"Invalid display ID");
        NSString *uuid = @(argv[3]), *location = @(argv[4]);
        DisplayInfos *selected = NULL;
        int ids = 0, uuids = 0, locations = 0;
        for (unsigned i = 0; i < count; i++) {
            DisplayInfos *d = &displays[i];
            if (d->id == displayID) ids++;
            if ([d->uuid isEqual:uuid]) uuids++;
            if ([d->ioLocation isEqual:location]) locations++;
            if (d->id == displayID && [d->uuid isEqual:uuid] && [d->ioLocation isEqual:location]) selected = d;
        }
        if (!selected || ids != 1 || uuids != 1 || locations != 1 || !uuid.length || !location.length)
            return fail(@"显示器已改变或标识不唯一，请刷新后重试");

        bool probe = [command isEqual:@"probe"], set = [command isEqual:@"set"], get = [command isEqual:@"get"];
        if (!probe && !set && !get) return fail(@"Unknown command");
        DDCControl control = ControlCount;
        if (!probe) {
            if (argc == 5 && get && CGDisplayIsBuiltin(selected->id))
                control = ControlBrightness;
            else if (argc == (set ? 7 : 6))
                control = controlForName(@(argv[5]));
            if (control == ControlCount) return fail(@"Unknown feature");
        } else if (argc != 5)
            return fail(@"Invalid probe arguments");
        unsigned long raw = 0;
        if (set && (!number(argv[6], &raw) || raw > UINT16_MAX)) return fail(@"Invalid value");
        return execute(selected, options, probe, set, control, (uint16_t)raw);
    }
}
