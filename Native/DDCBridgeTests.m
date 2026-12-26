// Exercise the production argument parser, packet paths and response validation.
// All device I/O, discovery and DisplayServices calls are replaced at compile time.
@import Foundation;
@import IOKit;
@import CoreGraphics;
#include <assert.h>
#include <dlfcn.h>
#include "ioregistry.h"

// Keep the assertions enabled in Release builds without generating a crash report.
#undef assert
#define assert(test)                                                                                                 \
    do {                                                                                                             \
        if (!(test)) {                                                                                               \
            fprintf(stderr, "DDCBridgeTests:%d: %s\n", __LINE__, #test);                                             \
            exit(1);                                                                                                 \
        }                                                                                                            \
    } while (0)

static unsigned reads[256], writes[256], delayed, corruptReads, nativeWrites, transportLookups;
static unsigned nativeReads, settled;
static uint16_t levels[256], maxima[256];
static bool fakeBuiltIn, duplicate, ignoreWrite, nativeFailed, transportMissing, lostReadback;
static bool failWrite, hdrMissing;
static uint32_t vendor, model;
static float nativeLevel;
static NSDictionary *answer;

static CGDisplayCount mockDisplays(DisplayInfos *displays) {
    displays[0] = (DisplayInfos){.id = 41, .uuid = @"mock", .ioLocation = @"port", .vendor = vendor, .model = model};
    if (duplicate) {
        displays[1] = (DisplayInfos){.id = 42, .uuid = @"mock", .ioLocation = @"other"};
        return 2;
    }
    return 1;
}
static DDCTransport mockTransport(DisplayInfos *d) {
    assert(d->id == 41);
    transportLookups++;
    return (DDCTransport){.service = transportMissing ? NULL : kCFBooleanTrue, .chipAddress = 0x37};
}
static int mockGet(CGDirectDisplayID display, float *level) {
    assert(display == 41);
    nativeReads++;
    *level = nativeLevel;
    return nativeFailed ? 1 : 0;
}
static int mockSet(CGDirectDisplayID display, float level) {
    assert(display == 41);
    nativeWrites++;
    if (failWrite) return 1;
    if (!ignoreWrite) nativeLevel = level;
    if (lostReadback) nativeFailed = true;
    return 0;
}
static Boolean mockHDR(CGDirectDisplayID display) {
    return display == 42;
}
static void *mockSymbol(const char *symbol) {
    if (!strcmp(symbol, "CoreDisplay_Display_IsHDRModeEnabled") && !hdrMissing) return (void *)mockHDR;
    if (!strcmp(symbol, "DisplayServicesGetBrightness")) return (void *)mockGet;
    if (!strcmp(symbol, "DisplayServicesSetBrightness")) return (void *)mockSet;
    return NULL;
}
static void capture(const void *bytes, size_t length) {
    NSData *data = [NSData dataWithBytes:bytes length:length];
    answer = [[NSJSONSerialization JSONObjectWithData:data options:0 error:nil] retain];
}

#define main testBridgeMain
#define CGDisplayIsBuiltin(display) (fakeBuiltIn ? 1 : 0)
#define getOnlineDisplayInfos mockDisplays
#define getDisplayDDCTransport mockTransport
#define IOAVServiceWriteI2C mockWrite
#define IOAVServiceReadI2C mockRead
#define dlopen(path, flags) ((void *)1)
#define dlsym(handle, symbol) mockSymbol(symbol)
#define usleep(delay)                                                                                                \
    do {                                                                                                             \
        if ((delay) == 120000) delayed++;                                                                            \
        if ((delay) == 80000 || (delay) == 120000) settled++;                                                         \
    } while (0)
#define fwrite(bytes, size, count, file) capture((bytes), (size) * (count))
#define puts(message) ((void)0)
#include "DisplayBridge.m"
#undef main
#undef puts
#undef fwrite
#undef usleep

static uint8_t pending;
IOReturn mockWrite(IOAVServiceRef service, uint32_t chip, uint32_t offset, void *bytes, uint32_t length) {
    assert(service == kCFBooleanTrue && chip == 0x37 && offset == 0x51);
    uint8_t *p = bytes, checksum = 0x6e ^ 0x51;
    for (uint32_t i = 0; i < length; i++) checksum ^= p[i];
    assert(checksum == 0);
    if (length == 4) {
        assert(p[0] == 0x82 && p[1] == 1);
        if (p[2] == 0x10) assert(p[3] == 0xac);  // VESA Get VCP 10
        pending = p[2];
    } else {
        assert(length == 6 && p[0] == 0x84 && p[1] == 3);
        writes[p[2]]++;
        if (failWrite) return kIOReturnError;
        if (!ignoreWrite) levels[p[2]] = (p[3] << 8) | p[4];
        if (lostReadback) corruptReads = 10;
    }
    return kIOReturnSuccess;
}
IOReturn mockRead(IOAVServiceRef service, uint32_t chip, uint32_t offset, void *bytes, uint32_t length) {
    assert(service == kCFBooleanTrue && chip == 0x37 && offset == 0 && length == 11);
    uint16_t max = maxima[pending], value = levels[pending];
    uint8_t reply[] = {0x6e, 0x88, 2, max == 0xffff, pending, 0, max >> 8, max, value >> 8, value, 0x50};
    for (int i = 0; i < 10; i++) reply[10] ^= reply[i];
    if (corruptReads) {
        reply[10] ^= 1;
        corruptReads--;
    }
    memcpy(bytes, reply, sizeof(reply));
    reads[pending]++;
    return kIOReturnSuccess;
}
static void reset(void) {
    memset(reads, 0, sizeof(reads));
    memset(writes, 0, sizeof(writes));
    memset(levels, 0, sizeof(levels));
    memset(maxima, 0xff, sizeof(maxima));
    fakeBuiltIn = duplicate = ignoreWrite = nativeFailed = transportMissing = lostReadback = false;
    failWrite = hdrMissing = false;
    nativeReads = settled = 0;
    vendor = 100;
    model = 1;
    nativeLevel = 0.5;
    delayed = corruptReads = nativeWrites = transportLookups = 0;
    maxima[0x10] = maxima[0x12] = maxima[0x62] = 100;
    levels[0x10] = 60;
    levels[0x12] = 50;
    levels[0x62] = 12;
    maxima[0x8d] = 0x0202;
    levels[0x8d] = 0x0202;
}
static unsigned count(const unsigned *items) {
    unsigned total = 0;
    for (int i = 0; i < 256; i++) total += items[i];
    return total;
}
static bool invoke(NSString *command, NSString *feature, NSString *value, NSDictionary *options) {
    [answer release];
    answer = nil;
    const char *args[10] = {"test", command.UTF8String, "41", "mock", "port"};
    int n = [command isEqual:@"list"] ? 2 : 5;
    if (feature) args[n++] = feature.UTF8String;
    if (value) args[n++] = value.UTF8String;
    if (options) {
        NSData *json = [NSJSONSerialization dataWithJSONObject:options options:0 error:nil];
        args[n++] = "--ddc-options";
        args[n++] = [[[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding] autorelease].UTF8String;
    }
    int status = testBridgeMain(n, args);
    assert(answer != nil && ((status == 0) == [answer[@"ok"] boolValue]));
    // Swift Decodable distinguishes true/false from 1/0.
    for (NSString *key in @[ @"ok", @"native", @"verified", @"unchanged", @"submitted" ]) {
        if (answer[key]) assert(CFGetTypeID((CFTypeRef)answer[key]) == CFBooleanGetTypeID());
    }
    return status == 0;
}

static void testHDRDiscovery(void) {
    reset();
    duplicate = true;
    assert(invoke(@"list", nil, nil, nil));
    NSArray *screens = answer[@"displays"];
    assert(screens.count == 2);
    for (NSDictionary *screen in screens) {
        assert(screen[@"hdr"] && CFGetTypeID((CFTypeRef)screen[@"hdr"]) == CFBooleanGetTypeID());
        assert([screen[@"hdr"] boolValue] == ([screen[@"id"] intValue] == 42));
    }
    hdrMissing = true;
    assert(invoke(@"list", nil, nil, nil));
    for (NSDictionary *screen in answer[@"displays"]) assert(!screen[@"hdr"]);
    assert(transportLookups == 0 && nativeReads == 0 && nativeWrites == 0);
}

static void assertSubmitted(bool native, unsigned maximum, unsigned code) {
    assert([answer[@"submitted"] boolValue] && answer[@"verified"] && ![answer[@"verified"] boolValue]);
    assert(answer[@"native"] && [answer[@"native"] boolValue] == native);
    assert(!answer[@"current"] && !answer[@"unchanged"]);
    assert([answer[@"maximum"] unsignedIntValue] == maximum);
    if (native) assert(!answer[@"code"]);
    else assert([answer[@"code"] unsignedIntValue] == code);
}

static void testLiveBrightness(void) {
    NSDictionary *live = @{@"liveBrightness" : @YES, @"nativeBrightness" : @NO};
    NSDictionary *liveNative = @{@"liveBrightness" : @YES, @"nativeBrightness" : @YES};
    NSDictionary *readNative = @{@"liveBrightness" : @NO, @"nativeBrightness" : @YES};
    reset();
    assert(!invoke(@"list", nil, nil, live));
    assert(!invoke(@"probe", nil, nil, live));
    assert(!invoke(@"get", @"brightness", nil, live));
    assert(!invoke(@"set", @"brightness", @"72", @{@"liveBrightness" : @1}));
    for (NSString *channel in @[ @"volume", @"contrast", @"input", @"power", @"mute" ])
        assert(!invoke(@"set", channel, [channel isEqual:@"input"] ? @"18" : @"1", live));
    assert(transportLookups == 0 && nativeReads == 0);
    duplicate = true;
    assert(!invoke(@"set", @"brightness", @"72", live));
    duplicate = false;
    assert(!invoke(@"set", @"brightness", @"101", live));
    assert(!invoke(@"set", @"brightness", @"50", @{@"liveBrightness" : @YES, @"brightnessCodes" : @[ @16, @107 ]}));
    corruptReads = 1;
    assert(!invoke(@"set", @"brightness", @"50", live));
    assert(count(writes) == 0 && nativeWrites == 0);

    reset();
    maxima[0x10] = 200;
    assert(invoke(@"set", @"brightness", @"113", live));
    assertSubmitted(false, 200, 0x10);
    assert(count(reads) == 1 && writes[0x10] == 1 && settled == 0);
    assert(invoke(@"get", @"brightness", nil, @{@"nativeBrightness" : @NO, @"liveBrightness" : @NO}));
    assert([answer[@"current"] intValue] == 113 && [answer[@"maximum"] intValue] == 200);
    assert([answer[@"code"] intValue] == 0x10 && ![answer[@"native"] boolValue]);
    assert(invoke(@"set", @"brightness", @"113", live));
    assert([answer[@"verified"] boolValue] && [answer[@"unchanged"] boolValue] && !answer[@"submitted"]);
    assert(count(reads) == 3 && count(writes) == 1 && settled == 0);
    assert(invoke(@"set", @"brightness", @"120", @{@"liveBrightness" : @NO}));
    assert([answer[@"verified"] boolValue] && count(reads) == 5 && settled == 1);

    reset();
    maxima[0x6b] = 120;
    lostReadback = true;
    assert(invoke(@"set", @"brightness", @"20", @{@"liveBrightness" : @YES, @"brightnessCodes" : @[ @107 ]}));
    assertSubmitted(false, 120, 0x6b);
    assert(!invoke(@"get", @"brightness", nil, @{@"brightnessCodes" : @[ @107 ], @"attempts" : @3}));
    assert(reads[0x6b] == 4 && count(reads) == 4 && count(writes) == 1);
    reset();
    failWrite = true;
    assert(!invoke(@"set", @"brightness", @"72", live) && !answer[@"submitted"]);
    assert(count(reads) == 1 && count(writes) == 1 && settled == 0);

    reset();
    fakeBuiltIn = true;
    assert(!invoke(@"set", @"brightness", @"84", live));
    assert(!invoke(@"set", @"brightness", @"1001", liveNative));
    assert(nativeWrites == 0);
    nativeReads = 0;
    assert(invoke(@"set", @"brightness", @"630", liveNative));
    assertSubmitted(true, 1000, 0);
    assert(nativeReads == 1 && nativeWrites == 1 && settled == 0);
    assert(invoke(@"get", @"brightness", nil, readNative));
    assert([answer[@"native"] boolValue] && !answer[@"code"] && [answer[@"current"] intValue] == 630);
    assert(invoke(@"set", @"brightness", @"630", liveNative));
    assert([answer[@"verified"] boolValue] && [answer[@"unchanged"] boolValue] && !answer[@"submitted"]);
    assert(nativeReads == 3 && nativeWrites == 1 && settled == 0);
    failWrite = true;
    assert(!invoke(@"set", @"brightness", @"640", liveNative) && !answer[@"submitted"]);

    reset();
    vendor = 0x0610;
    lostReadback = true;
    assert(!invoke(@"set", @"brightness", @"610", @{@"liveBrightness" : @YES}));
    assert(invoke(@"set", @"brightness", @"610", liveNative));
    assertSubmitted(true, 1000, 0);
    assert(!invoke(@"get", @"brightness", nil, readNative));
    assert(nativeReads == 2 && nativeWrites == 1 && transportLookups == 0 && settled == 0);

    reset();
    vendor = 0x0610;
    assert(invoke(@"set", @"brightness", @"53", live));
    assertSubmitted(false, 100, 0x10);
    assert(invoke(@"get", @"brightness", nil, @{@"nativeBrightness" : @NO}));
    assert([answer[@"current"] intValue] == 53 && [answer[@"code"] intValue] == 0x10);
    assert(![answer[@"native"] boolValue] && nativeReads == 0 && nativeWrites == 0);
}

static void testProbes(void) {
    reset();
    assert(invoke(@"probe", nil, nil, nil));
    assert(reads[0x10] == 1 && reads[0x60] == 1 && reads[0xd6] == 1 && count(reads) == 3);
    reset();
    assert(invoke(@"probe", nil, nil, @{@"features" : @[ @"volume", @"contrast", @"mute" ]}));
    assert(count(reads) == 3 && reads[0x62] == 1 && reads[0x8d] == 1 && reads[0x12] == 1);
    assert([answer[@"volume"][@"current"] intValue] == 12);
    assert([answer[@"contrast"][@"code"] intValue] == 0x12);
    assert([answer[@"mute"][@"current"] intValue] == 2 && [answer[@"mute"][@"maximum"] intValue] == 2);
    assert(!answer[@"input"] && !answer[@"brightness"] && count(writes) == 0);

    reset();
    assert(invoke(@"probe", nil, nil, @{@"features" : @[]}));
    assert(transportLookups == 0 && count(reads) == 0);
    reset();
    corruptReads = 2;
    assert(invoke(
        @"probe", nil, nil,
        @{@"features" : @[ @"brightness" ],
          @"attempts" : @3,
          @"extendedDelay" : @YES}));
    assert(count(reads) == 3 && delayed >= 3 && [answer[@"brightness"][@"ok"] boolValue]);
    reset();
    corruptReads = 8;
    assert(invoke(@"probe", nil, nil, @{@"features" : @[ @"contrast" ], @"attempts" : @5}));
    assert(count(reads) == 5 && ![answer[@"contrast"][@"ok"] boolValue]);

    reset();
    maxima[0x10] = 0xffff;
    maxima[0x6b] = 120;
    assert(invoke(
        @"probe", nil, nil,
        @{@"features" : @[ @"brightness" ],
          @"brightnessCodes" : @[ @16, @107 ],
          @"attempts" : @5}));
    assert([answer[@"brightness"][@"code"] intValue] == 0x6b && reads[0x10] == 1 && reads[0x6b] == 1);
    assert(!invoke(@"set", @"brightness", @"20", @{@"brightnessCodes" : @[ @16, @107 ]}));
    assert(!invoke(@"set", @"brightness", @"0", @{@"brightnessCodes" : @[ @107 ]}));
    assert(invoke(@"set", @"brightness", @"20", @{@"brightnessCodes" : @[ @107 ]}));
    assert(writes[0x6b] == 1 && count(writes) == 1 && [answer[@"verified"] boolValue]);
}

static void testWrites(void) {
    reset();
    assert(invoke(@"get", @"brightness", nil, nil));
    assert([answer[@"current"] intValue] == 60 && [answer[@"brightness"][@"current"] intValue] == 60);
    assert(invoke(@"set", @"brightness", @"75", nil));
    assert([answer[@"verified"] boolValue] && levels[0x10] == 75);
    assert(invoke(@"set", @"volume", @"0", nil));
    assert([answer[@"verified"] boolValue] && levels[0x62] == 0 && reads[0x62] == 2);
    assert(invoke(@"set", @"mute", @"1", nil));
    assert([answer[@"verified"] boolValue] && levels[0x8d] == 1 && reads[0x8d] == 2);
    assert(!invoke(@"set", @"mute", @"257", nil) && !invoke(@"set", @"mute", @"0", nil));
    assert(writes[0x8d] == 1);
    ignoreWrite = true;
    assert(invoke(@"set", @"contrast", @"85", @{@"attempts" : @5}));
    assert(![answer[@"verified"] boolValue] && [answer[@"current"] intValue] == 50 && writes[0x12] == 1);
    reset();
    assert(!invoke(@"set", @"contrast", @"101", nil));
    maxima[0x62] = 255;
    assert(invoke(@"get", @"volume", nil, nil));
    assert([answer[@"maximum"] intValue] == 254);
    assert(!invoke(@"set", @"volume", @"255", nil));
    levels[0x62] = 255;
    assert(!invoke(@"set", @"volume", @"1", nil));
    maxima[0x8d] = 0x0200;
    assert(!invoke(@"set", @"mute", @"2", nil));
    maxima[0x10] = 0;
    assert(!invoke(@"set", @"brightness", @"0", nil));
    corruptReads = 6;
    assert(!invoke(@"set", @"contrast", @"50", @{@"attempts" : @5}));
    assert(count(writes) == 0);

    reset();
    vendor = 25001;
    model = 10162;
    assert(!invoke(@"set", @"power", @"4", nil));
    assert(!invoke(@"get", @"power", nil, nil));
    assert(invoke(@"probe", nil, nil, @{@"features" : @[ @"power" ]}));
    assert(![answer[@"power"][@"ok"] boolValue] && reads[0xd6] == 0);
    assert(!invoke(@"set", @"input", @"22", nil));
    assert(invoke(@"set", @"input", @"18", nil) && levels[0x60] == 18);
    assert(![answer[@"verified"] boolValue] && count(writes) == 1);

    reset();
    assert(invoke(@"set", @"volume", @"12", nil));
    assert([answer[@"verified"] boolValue] && [answer[@"unchanged"] boolValue]);
    assert(count(writes) == 0 && count(reads) == 1);
    reset();
    lostReadback = true;
    assert(!invoke(@"set", @"volume", @"9", @{@"attempts" : @3}));
    assert(writes[0x62] == 1 && reads[0x62] == 4);
}

static void testInvalidOptions(void) {
    reset();
    duplicate = true;
    assert(!invoke(@"set", @"volume", @"20", nil));
    duplicate = false;
    for (NSDictionary *options in @[
             @{@"brightnessCodes" : @[ @0x60 ]},
             @{@"brightnessCodes" : @[ @0xd6 ]},
             @{@"brightnessCodes" : @[ @4 ]},
             @{@"volumeCodes" : @[ @0x8d ]},
             @{@"contrastCodes" : @[ @16 ]},
             @{@"brightnessCodes" : @[ @272 ]},
             @{@"brightnessCodes" : @[ @16, @16 ]},
             @{@"contrastCodes" : @[]},
             @{@"volumeCodes" : @[ @"98" ]},
             @{@"attempts" : @0},
             @{@"attempts" : @6},
             @{@"attempts" : @YES},
             @{@"attempts" : @2.5},
             @{@"extendedDelay" : @1},
             @{@"features" : @[ @"unknown" ]},
             @{@"features" : @[ @"input", @"input" ]},
             @{@"unknown" : @NO}
         ])
        assert(!invoke(@"probe", nil, nil, options));
    assert(!invoke(@"set", @"volume", @"-1", nil));
    assert(!invoke(@"set", @"volume", @"65536", nil));
    assert(!invoke(@"set", @"volume", @"10.5", nil));
    assert(count(reads) == 0 && count(writes) == 0);
    for (unsigned code = 0; code <= 255; code++) {
        assert(codeAllowed(ControlBrightness, code) == (code == 0x10 || code == 0x6b));
        assert(codeAllowed(ControlContrast, code) == (code == 0x12));
        assert(codeAllowed(ControlVolume, code) == (code == 0x62));
        assert(codeAllowed(ControlMute, code) == (code == 0x8d));
    }
    assert(!parseOptions("{", &(DDCOptions){0}));
    assert(!parseOptions("[]", &(DDCOptions){0}));
    assert(!parseOptions("{\"nativeBrightness\":null}", &(DDCOptions){0}));
}

static void testAppleRouting(void) {
    reset();
    fakeBuiltIn = true;
    assert(invoke(@"probe", nil, nil, nil));
    assert([answer[@"native"] boolValue] && [answer[@"brightness"][@"current"] intValue] == 500);
    assert(invoke(@"set", @"brightness", @"750", nil) && [answer[@"verified"] boolValue]);
    assert(invoke(@"set", @"brightness", @"750", nil) && [answer[@"unchanged"] boolValue]);
    assert(!invoke(@"set", @"contrast", @"4", nil));
    assert(nativeWrites == 1 && transportLookups == 0);

    reset();
    assert(!invoke(@"set", @"brightness", @"50", @{@"nativeBrightness" : @YES}));
    assert(count(writes) == 0 && nativeWrites == 0 && transportLookups == 0);
    reset();
    vendor = 0x0610;
    transportMissing = true;
    assert(invoke(@"get", @"brightness", nil, nil));
    assert([answer[@"native"] boolValue] && [answer[@"current"] intValue] == 500);
    assert(invoke(@"set", @"brightness", @"720", @{@"nativeBrightness" : @YES}));
    assert(nativeWrites == 1 && [answer[@"verified"] boolValue]);
    assert(transportLookups == 0);
    assert(invoke(@"probe", nil, nil, @{@"features" : @[ @"brightness", @"volume" ]}));
    assert([answer[@"brightness"][@"ok"] boolValue] && ![answer[@"volume"][@"ok"] boolValue]);
    assert(count(reads) == 0 && count(writes) == 0);

    reset();
    vendor = 0x0610;
    nativeFailed = true;
    assert(invoke(@"probe", nil, nil, @{@"features" : @[ @"brightness" ]}));
    assert(![answer[@"native"] boolValue] && [answer[@"brightness"][@"current"] intValue] == 60);
    assert(!invoke(@"set", @"brightness", @"40", nil));
    assert(!invoke(@"set", @"brightness", @"40", @{@"nativeBrightness" : @YES}));
    assert(count(writes) == 0);
    nativeFailed = false;
    assert(invoke(@"set", @"brightness", @"50", @{@"nativeBrightness" : @NO}));
    assert(nativeWrites == 0 && writes[0x10] == 1);
}

int main(void) {
    @autoreleasepool {
        testProbes();
        testWrites();
        testInvalidOptions();
        testAppleRouting();
        testHDRDiscovery();
        testLiveBrightness();
        [answer release];
        puts("DDC bridge simulation passed (no hardware access)");
        return 0;
    }
}
