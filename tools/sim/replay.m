// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * replay.m — sixtysim's replay of a tester's results (docs/SIMULATOR.md, "Replay"), in user space, so that no
 * zip, JSON or file is read inside coreaudiod. replay_load:
 *   1. unpacks the zip into the replay's cache (under ~/Library/Caches), refusing a zip with an absolute or
 *      ".." path, a link, more than one folder, or too much in it;
 *   2. checks results.json against tools/kit/results.schema.json (built in: gen-schema.py), and refuses a
 *      zip that fails it, or a replay's own results;
 *   3. refuses a zip that holds an identifier the kit never writes: a serial number other than the mixers'
 *      shared RH.01.00, a Mac's serial number or hardware UUID, a MIDI unique ID;
 *   4. keeps only what the replay needs: the config's keys the kit writes, each only in the form the kit
 *      writes it (anything else becomes "<scrubbed>"), numbers from known records, the reports' bytes and
 *      times, the state dump's bytes, and the clips' samples. Home paths and user or host names anywhere else
 *      in the zip are never carried: they are noted, by file, as found and not kept;
 *   5. writes the summary (replay.plist) to the cache and deletes the unpacked zip.
 * replay_hand_over then gives the driver's simulator numbers, reports and samples, in parts ('sixS').
 */
#import "replay.h"
#include <sys/stat.h>
#include "SixtyModels.h"
#include "simdata.h"
#include "simreplay.h"
#include "SixtyResultsSchema.h"

#define CACHE_ID         @"io.github.ben-xo.sixtysim"
#define ZIP_MAX_BYTES    (512ull << 20)   /* unpacked: the kit's zips are a few MB */
#define ZIP_MAX_FILES    2000
#define CHUNK_BYTES      (256 * 1024)     /* one 'sixS' write's reports or samples */
#define SCRUBBED         @"<scrubbed>"

NSString *replay_cache_dir(void) {
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    if (!caches.length) caches = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches"];
    return [[caches stringByAppendingPathComponent:CACHE_ID] stringByAppendingPathComponent:@"replay"];
}

/* ============================================================================
 * The schema check: the same parts of JSON Schema as tools/kit/kitschema.py
 * ============================================================================ */

static BOOL js_bool(id v) { return [v isKindOfClass:[NSNumber class]] && CFGetTypeID((__bridge CFTypeRef)v) == CFBooleanGetTypeID(); }
static BOOL js_number(id v) { return [v isKindOfClass:[NSNumber class]] && !js_bool(v); }
static BOOL js_integer(id v) {
    if (!js_number(v)) return NO;
    const char *t = [v objCType];
    return strcmp(t, @encode(double)) && strcmp(t, @encode(float));
}
static BOOL js_type(id v, NSString *t) {
    if ([t isEqual:@"object"]) return [v isKindOfClass:[NSDictionary class]];
    if ([t isEqual:@"array"]) return [v isKindOfClass:[NSArray class]];
    if ([t isEqual:@"string"]) return [v isKindOfClass:[NSString class]];
    if ([t isEqual:@"boolean"]) return js_bool(v);
    if ([t isEqual:@"integer"]) return js_integer(v);
    if ([t isEqual:@"number"]) return js_number(v);
    if ([t isEqual:@"null"]) return v == [NSNull null];
    return NO;
}
static BOOL js_match(NSString *s, NSString *pattern) {
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
    return re && [re firstMatchInString:s options:0 range:NSMakeRange(0, s.length)] != nil;
}

/* The problems with v against schema, added to errors (as kitschema.validate lists them). */
static void js_validate(id v, NSDictionary *schema, NSString *path, NSMutableArray *errors) {
    id type = schema[@"type"];
    if (type) {
        NSArray *types = [type isKindOfClass:[NSArray class]] ? type : @[ type ];
        BOOL ok = NO;
        for (NSString *t in types) ok = ok || js_type(v, t);
        if (!ok) { [errors addObject:[NSString stringWithFormat:@"%@: is not %@", path, [types componentsJoinedByString:@"/"]]]; return; }
    }
    if (schema[@"const"] && !(js_bool(v) == js_bool(schema[@"const"]) && [v isEqual:schema[@"const"]]))
        [errors addObject:[NSString stringWithFormat:@"%@: is not %@", path, schema[@"const"]]];
    if (schema[@"enum"] && ![schema[@"enum"] containsObject:v])
        [errors addObject:[NSString stringWithFormat:@"%@: is not one of the values allowed", path]];
    if (schema[@"pattern"] && [v isKindOfClass:[NSString class]] && !js_match(v, schema[@"pattern"]))
        [errors addObject:[NSString stringWithFormat:@"%@: doesn't match %@", path, schema[@"pattern"]]];
    if (schema[@"minimum"] && js_number(v) && [v doubleValue] < [schema[@"minimum"] doubleValue])
        [errors addObject:[NSString stringWithFormat:@"%@: is below %@", path, schema[@"minimum"]]];
    if ([v isKindOfClass:[NSDictionary class]]) {
        for (NSString *k in schema[@"required"])
            if (!v[k]) [errors addObject:[NSString stringWithFormat:@"%@: no %@", path, k]];
        NSDictionary *props = schema[@"properties"] ?: @{};
        id extra = schema[@"additionalProperties"];
        NSDictionary *names = schema[@"propertyNames"];
        for (NSString *k in v) {
            NSString *at = [NSString stringWithFormat:@"%@.%@", path, k];
            if (names) js_validate(k, names, [at stringByAppendingString:@" (name)"], errors);
            if (props[k]) js_validate(v[k], props[k], at, errors);
            else if (js_bool(extra) && ![extra boolValue]) [errors addObject:[NSString stringWithFormat:@"%@: %@ isn't allowed", path, k]];
            else if ([extra isKindOfClass:[NSDictionary class]]) js_validate(v[k], extra, at, errors);
        }
    }
    if ([v isKindOfClass:[NSArray class]] && schema[@"items"]) {
        NSUInteger i = 0;
        for (id x in v) js_validate(x, schema[@"items"], [NSString stringWithFormat:@"%@[%lu]", path, (unsigned long)i++], errors);
    }
}

/* ============================================================================
 * The zip
 * ============================================================================ */

/* Run a tool; its exit status (-1 if it couldn't start), and what it printed. */
static int run(NSString *tool, NSArray *args, NSString **out) {
    NSTask *t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:tool];
    t.arguments = args;
    NSPipe *p = [NSPipe pipe];
    t.standardOutput = p;
    t.standardError = [NSFileHandle fileHandleWithNullDevice];
    if (![t launchAndReturnError:nil]) return -1;
    NSData *d = [p.fileHandleForReading readDataToEndOfFile];
    [t waitUntilExit];
    if (out) *out = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: @"";
    return t.terminationStatus;
}

/* Unpack zip into dir: one folder, its name returned; nil with *why if the zip is refused. */
static NSString *unpack(NSString *zip, NSString *dir, NSString **why) {
    /* Its list, before anything is written: one folder, no absolute or ".." path, not too much. */
    NSString *list = nil, *totals = nil;
    if (run(@"/usr/bin/unzip", @[ @"-Z1", zip ], &list) != 0 || run(@"/usr/bin/unzip", @[ @"-Zt", zip ], &totals) != 0) {
        *why = @"it isn't a zip that unzip can read";
        return nil;
    }
    NSArray *names = [list componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    names = [names filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
    NSString *top = [names.firstObject componentsSeparatedByString:@"/"].firstObject;
    unsigned long long bytes = 0;
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"([0-9]+) bytes uncompressed" options:0 error:nil];
    NSTextCheckingResult *m = [re firstMatchInString:totals options:0 range:NSMakeRange(0, totals.length)];
    if (m) bytes = strtoull([totals substringWithRange:[m rangeAtIndex:1]].UTF8String, NULL, 10);
    if (!names.count || names.count > ZIP_MAX_FILES || !m || bytes > ZIP_MAX_BYTES) {
        *why = [NSString stringWithFormat:@"it holds %lu files, %llu bytes: not a test kit results zip", (unsigned long)names.count, bytes];
        return nil;
    }
    for (NSString *n in names)
        if ([n hasPrefix:@"/"] || [n containsString:@"\\"] || [[n componentsSeparatedByString:@"/"] containsObject:@".."] ||
            !top.length || [top isEqual:@".."] || ![[n componentsSeparatedByString:@"/"].firstObject isEqual:top]) {
            *why = @"its paths aren't all inside one folder (an absolute or \"..\" path, or more than one folder)";
            return nil;
        }
    /* No link or special file in it, from its long list, before anything is written: unzip would make a link
       as it unpacks, and a later entry could be written through it. */
    NSString *longlist = nil;
    NSRegularExpression *special = [NSRegularExpression regularExpressionWithPattern:@"^[lcbps][-rwxsStT]{9} "
                                                                             options:NSRegularExpressionAnchorsMatchLines error:nil];
    if (run(@"/usr/bin/unzip", @[ @"-Z", zip ], &longlist) != 0 ||
        [special firstMatchInString:longlist options:0 range:NSMakeRange(0, longlist.length)]) {
        *why = @"it holds a link or a special file, which the kit never writes";
        return nil;
    }
    /* Unpacked; then, again, nothing in it may be a link or anything but a file or a folder. */
    if (run(@"/usr/bin/unzip", @[ @"-qq", @"-o", zip, @"-d", dir ], NULL) != 0) {
        *why = @"unzip couldn't unpack it";
        return nil;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *f in [fm enumeratorAtPath:dir]) {
        NSString *type = [fm attributesOfItemAtPath:[dir stringByAppendingPathComponent:f] error:nil][NSFileType];
        if (![type isEqual:NSFileTypeRegular] && ![type isEqual:NSFileTypeDirectory]) {
            *why = @"it holds a link or a special file, which the kit never writes";
            return nil;
        }
    }
    return top;
}

/* ============================================================================
 * Personal data: refused, or never carried
 * ============================================================================ */

/* A file's name as notes may give it: the kit's own names only. */
static NSString *safe_name(NSString *rel) {
    return js_match(rel, @"^[A-Za-z0-9._/-]{1,80}$") && ![rel hasPrefix:@"/"] ? rel : @"a file";
}

/* What a results zip may never hold: an identifier. Each pattern is matched case-blind. */
static NSString *identifier_in(NSString *text) {
    static const struct { NSString *pattern, *what; } kRefuse[] = {
        { @"IOPlatformSerialNumber|IOPlatformUUID|kIOPlatformSerialNumberKey", @"a Mac's serial number or hardware UUID" },
        { @"\\bUUID\"?\\s*[:=]\\s*\"?[0-9A-F]{8}-[0-9A-F]{4}-", @"a hardware UUID" },
        { @"unique[ _]?id\"?\\s*[:=]\\s*\"?-?[0-9]+", @"a MIDI unique ID" },
    };
    for (size_t i = 0; i < sizeof kRefuse / sizeof kRefuse[0]; i++) {
        NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:kRefuse[i].pattern options:NSRegularExpressionCaseInsensitive error:nil];
        if ([re firstMatchInString:text options:0 range:NSMakeRange(0, text.length)]) return kRefuse[i].what;
    }
    /* A serial number: only the mixers' shared one, or the kit's "other". */
    NSRegularExpression *serial = [NSRegularExpression regularExpressionWithPattern:
        @"\"?(?:kUSBSerialNumberString|USB Serial Number|serial(?:[ _]?number)?)\"?\\s*[:=]\\s*\"?([^\"\\s,}]*)"
                                                                           options:NSRegularExpressionCaseInsensitive error:nil];
    for (NSTextCheckingResult *m in [serial matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
        NSString *v = [text substringWithRange:[m rangeAtIndex:1]];
        if (![@[ @SIMDATA_SERIAL, @"other", @"<private>", @"null", @"" ] containsObject:v]) return @"a serial number other than the mixers' shared " SIMDATA_SERIAL;
    }
    return nil;
}

/* What the kit scrubs, if it is found anyway: noted, never carried (the replay keeps no free text). */
static NSArray *personal_in(NSString *text) {
    static const struct { NSString *pattern, *what; } kNotKept[] = {
        { @"/Users/(?!Shared(?:/|\\b))[^/\\s\"'<>]+", @"a home path" },
        { @"\\b[A-Za-z0-9][A-Za-z0-9-]*\\.local\\b", @"a host name" },
        { @"\\b[A-Za-z][\\w-]*['\u2019]s (?:MacBook|iMac|Mac)", @"a computer's name" },
    };
    NSMutableArray *found = [NSMutableArray array];
    for (size_t i = 0; i < sizeof kNotKept / sizeof kNotKept[0]; i++) {
        NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:kNotKept[i].pattern options:0 error:nil];
        if ([re firstMatchInString:text options:0 range:NSMakeRange(0, text.length)]) [found addObject:kNotKept[i].what];
    }
    return found;
}

/* The config's keys the kit writes, each in the form it writes it (a whole match). Any other key isn't kept;
   a value in another form becomes "<scrubbed>". */
static NSDictionary *scrub_config(NSDictionary *cfg, NSMutableArray *notes) {
    static NSDictionary *forms;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        forms = @{
            @"model": @"Sixty-(One|Two|Two Z|Four|Eight)", @"model_key": @"sixty-(one|two|two-z|four|eight)",
            @"product_id": @"0x[0-9a-f]{4}", @"firmware": @"[0-9]{1,3}\\.[0-9]{1,3}|not known",
            @"firmware_build_stamp": @"[0-9a-f]{8}|",
            @"firmware_mode": @"running firmware \\(bcdDevice 0x0100\\)|firmware updater \\(bcdDevice 0x9900\\)|bcdDevice 0x[0-9a-f]{4}",
            @"firmware_rane_last": @"[0-9]{1,3}\\.[0-9]{2}|not known", @"macos": @"[0-9]{1,3}(\\.[0-9]{1,3}){0,2}|",
            @"arch": @"Apple silicon|Intel|", @"process_arch": @"arm64e?|x86_64|", @"mac_model": @"[A-Za-z]{2,16}[0-9]{1,3},[0-9]{1,3}|",
            @"usb_port": @"A|B|not known", @"hub_depth": @"#integer", @"usb_link": @"high speed|full speed|not known",
            @"driver_version": @"[0-9]+\\.[0-9]+\\.[0-9]+|not installed", @"driver_build": @"release|debug",
            @"driver_host": @"own|coreaudiod|none", @"driver_host_name": @"Core Audio Driver \\(SixtyDevice\\.driver\\)|coreaudiod",
            @"kit_version": @"[0-9]+\\.[0-9]+\\.[0-9]+", @"tester_language": @"en|es",
            @"serato_version": @"[0-9]{1,3}(\\.[0-9]{1,4}){0,3}|not installed",
            @"serato_deck_numbering": @"[ab]: decks 1-2 [a-z]+ pair, 3-4 [a-z]+ pair|don't know|two channels",
            @"microphone": @"allowed|refused|restricted|undecided", @"microphone_question": @"#question",
            @"test_level_dbfs": @"#number", @"simulator": @"SIMULATED[A-Z ]*: [A-Za-z0-9 ,;:'()./-]{1,300}",
        };
    });
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *k in [cfg.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *form = forms[k];
        id v = cfg[k];
        if (!form) {
            [notes addObject:[NSString stringWithFormat:@"config: %@: not a key the kit writes; not kept", js_match(k, @"^[a-z_]{1,32}$") ? k : @"a key"]];
            continue;
        }
        /* macOS's question about the microphone: whether it was answered, and after how long. */
        BOOL ok = [form isEqual:@"#question"] ? [v isKindOfClass:[NSDictionary class]] && [v count] == 2 && js_bool(v[@"answered"]) && js_number(v[@"seconds"])
                : [form isEqual:@"#integer"] ? js_integer(v) : [form isEqual:@"#number"] ? (js_number(v) || v == [NSNull null])
                : [v isKindOfClass:[NSString class]] && js_match(v, [NSString stringWithFormat:@"^(%@)$", form]) && ![v containsString:@"/Users"];
        if (ok) out[k] = v;
        else {
            out[k] = SCRUBBED;
            [notes addObject:[NSString stringWithFormat:@"config: %@: not in the form the kit writes it; scrubbed", k]];
        }
    }
    return out;
}

/* ============================================================================
 * What the replay takes
 * ============================================================================ */

/* The value at a path of keys in nested dictionaries, or nil. */
static id dig(id v, NSArray *keys) {
    for (NSString *k in keys) v = [v isKindOfClass:[NSDictionary class]] ? v[k] : nil;
    return v == [NSNull null] ? nil : v;
}

/* A capture's file: captures/<name>, or the kit's SIMULATED- stamped name. */
static NSString *capture(NSString *root, NSString *name) {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *n in @[ name, [@"SIMULATED-" stringByAppendingString:name] ]) {
        NSString *p = [[root stringByAppendingPathComponent:@"captures"] stringByAppendingPathComponent:n];
        if ([fm fileExistsAtPath:p]) return p;
    }
    return nil;
}

static BOOL hex_bytes(NSString *s, NSMutableData *out) {
    for (NSString *h in [s componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]) {
        if (!h.length) continue;
        if (h.length != 2 || !js_match(h, @"^[0-9a-fA-F]{2}$")) return NO;
        uint8_t b = (uint8_t)strtoul(h.UTF8String, NULL, 16);
        [out appendBytes:&b length:1];
    }
    return YES;
}

/* One report as the driver takes it: its time in µs, little-endian, and the 64 bytes. */
static void add_event(NSMutableData *ev, uint64_t t_us, const uint8_t *r) {
    uint8_t t[8];
    for (int i = 0; i < 8; i++) t[i] = (uint8_t)(t_us >> (8 * i));
    [ev appendBytes:t length:8];
    [ev appendBytes:r length:64];
}

static BOOL report_kind_ok(const uint8_t *r) {
    if (r[0] == 0x40) return r[5] >= 1 && r[5] <= 58;
    return r[0] == 0x43 || r[0] == 0x46 || r[0] == 0x49;
}

/* The reports: captures/hid-reports.txt, every 0x40, 0x43, 0x46 and 0x49 report with its time; the kit's
   sessions one after another, SIMREPLAY_SESSION_GAP_MS apart; times from the first report. Or, with no
   such file, the MIDI of captures/coremidi-in.txt as Hidi reports. */
static NSMutableData *events_from(NSString *root, uint8_t pid_low, NSMutableDictionary *sum, NSMutableArray *notes) {
    NSMutableData *ev = [NSMutableData data];
    NSString *path = capture(root, @"hid-reports.txt");
    BOOL midi = !path;
    if (midi) path = capture(root, @"coremidi-in.txt");
    NSString *text = path ? [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] : nil;
    if (!text) { sum[@"events_from"] = @"none"; return ev; }
    sum[@"events_from"] = midi ? @"captures/coremidi-in.txt (no hid-reports.txt): its MIDI as Hidi reports" : @"captures/hid-reports.txt";
    double base = 0, last = 0;
    BOOL fresh = YES, any = NO;
    unsigned skipped = 0, sessions = 0, n = 0, truncated = 0;
    for (NSString *line in [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        if ([line hasPrefix:@"# session"]) { fresh = YES; continue; }
        if (![line hasPrefix:@"t="]) continue;
        NSRange sp = [line rangeOfString:@" "];
        if (sp.location == NSNotFound) { skipped++; continue; }
        double t = [[line substringWithRange:NSMakeRange(2, sp.location - 2)] doubleValue];
        NSMutableData *b = [NSMutableData data];
        if (!hex_bytes([line substringFromIndex:sp.location + 1], b) || !(t >= 0)) { skipped++; continue; }
        /* The report, or the MIDI as one. */
        uint8_t r[64] = { 0 };
        if (midi) {
            if (b.length < 1 || b.length > 58) { skipped++; continue; }
            r[0] = 0x40; r[1] = 0x1C; r[2] = 0xC5; r[3] = 0x00; r[4] = pid_low; r[5] = (uint8_t)b.length;
            memcpy(r + 6, b.bytes, b.length);
        } else {
            if (b.length != 64) { skipped++; continue; }
            memcpy(r, b.bytes, 64);
        }
        if (!report_kind_ok(r)) { skipped++; continue; }
        /* Its time on the replay's one clock. */
        if (fresh) {
            base = any ? last + SIMREPLAY_SESSION_GAP_MS / 1000.0 - t : -t;
            fresh = NO;
            sessions++;
        }
        double at = t + base;
        if (at < last) at = last;
        last = at;
        any = YES;
        if (n == SIMREPLAY_EVENTS_MAX) { truncated++; continue; }
        add_event(ev, (uint64_t)llround(at * 1e6), r);
        n++;
    }
    sum[@"sessions"] = @(sessions);
    sum[@"events_skipped"] = @(skipped);
    if (skipped) [notes addObject:[NSString stringWithFormat:@"reports: %u lines that aren't a report the mixer sends: skipped", skipped]];
    if (truncated) [notes addObject:[NSString stringWithFormat:@"reports: %u after the first %d: not replayed", truncated, SIMREPLAY_EVENTS_MAX]];
    return ev;
}

/* The state dump: captures/state-dump.txt's Hidi messages, with their times after the request. A report with only
   real-time bytes (the beat clock a Sixty-Four sends all the time) isn't the dump's. */
static NSArray *dump_from(NSString *root) {
    NSString *path = capture(root, @"state-dump.txt");
    NSString *text = path ? [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] : nil;
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"^\\s*\\+\\s*([0-9.]+) ms\\s+40 hidi: ([0-9a-fA-F ]+)$" options:0 error:nil];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *line in [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        if ([line hasPrefix:@"=="] && out.count) break;
        NSTextCheckingResult *m = [re firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
        NSMutableData *b = [NSMutableData data];
        if (!m || !hex_bytes([line substringWithRange:[m rangeAtIndex:2]], b) || b.length < 1 || b.length > 58) continue;
        bool message = false;
        for (NSUInteger i = 0; i < b.length; i++) message |= ((const uint8_t *)b.bytes)[i] < 0xF8;
        if (!message) continue;
        double ms = [[line substringWithRange:[m rangeAtIndex:1]] doubleValue];
        if (!(ms >= 0 && ms < 10000) || out.count == SIMREPLAY_DUMP_MAX) continue;
        [out addObject:@{ @"t_us": @((uint32_t)llround(ms * 1000)), @"bytes": b }];
    }
    return out;
}

/* A WAV clip's samples, if they are what the simulator's capture takes: 32-bit float, 48 kHz, nch channels;
   else nil, with *why. */
static NSData *wav_frames(NSData *d, uint32_t nch, NSString **why) {
    const uint8_t *b = d.bytes;
    size_t len = d.length, off = 12;
    if (len < 12 || memcmp(b, "RIFF", 4) || memcmp(b + 8, "WAVE", 4)) { *why = @"not a WAV file"; return nil; }
    uint16_t tag = 0, ch = 0, bits = 0;
    uint32_t rate = 0;
    const uint8_t *data = NULL;
    size_t dlen = 0;
    while (off + 8 <= len) {
        uint32_t size = (uint32_t)b[off + 4] | (uint32_t)b[off + 5] << 8 | (uint32_t)b[off + 6] << 16 | (uint32_t)b[off + 7] << 24;
        const uint8_t *body = b + off + 8;
        if (size > len - off - 8) size = (uint32_t)(len - off - 8);
        if (!memcmp(b + off, "fmt ", 4) && size >= 16) {
            tag = body[0] | body[1] << 8;
            ch = body[2] | body[3] << 8;
            rate = (uint32_t)body[4] | (uint32_t)body[5] << 8 | (uint32_t)body[6] << 16 | (uint32_t)body[7] << 24;
            bits = body[14] | body[15] << 8;
            if (tag == 0xFFFE && size >= 26) tag = body[24] | body[25] << 8;   /* WAVE_FORMAT_EXTENSIBLE: its sub-format */
        } else if (!memcmp(b + off, "data", 4)) {
            data = body;
            dlen = size;
        }
        off += 8 + (size_t)size + (size & 1);
    }
    if (tag != 3 || bits != 32) { *why = @"not 32-bit float samples"; return nil; }
    if (rate != 48000) { *why = [NSString stringWithFormat:@"%u Hz, not 48 kHz", rate]; return nil; }
    if (ch != nch) { *why = [NSString stringWithFormat:@"%u channels, not the model's %u", ch, nch]; return nil; }
    if (!data || dlen < (size_t)nch * 4) { *why = @"no samples"; return nil; }
    return [NSData dataWithBytes:data length:dlen - dlen % ((size_t)nch * 4)];
}

/* The capture: the chosen clips (the .wav files in captures), one after another, up to SIMREPLAY_AUDIO_MAX frames. */
static NSData *audio_from(NSString *root, NSString *choice, uint32_t nch, NSMutableDictionary *sum, NSMutableArray *notes) {
    NSMutableArray *clips = [NSMutableArray array], *used = [NSMutableArray array];
    NSString *dir = [root stringByAppendingPathComponent:@"captures"];
    for (NSString *f in [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil] sortedArrayUsingSelector:@selector(compare:)])
        if ([f.pathExtension isEqual:@"wav"]) [clips addObject:f];
    NSMutableData *out = [NSMutableData data];
    BOOL found = NO;
    for (NSString *f in clips) {
        NSString *name = [f.stringByDeletingPathExtension hasPrefix:@"SIMULATED-"] ? [f.stringByDeletingPathExtension substringFromIndex:10]
                                                                                : f.stringByDeletingPathExtension;
        if ([choice isEqual:@"none"] || (![choice isEqual:@"all"] && ![choice isEqual:name])) continue;
        found = YES;
        NSString *why = nil;
        NSData *x = wav_frames([NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:f]], nch, &why);
        if (!x) { [notes addObject:[NSString stringWithFormat:@"audio: %@ can't be used: %@", safe_name(name), why]]; continue; }
        size_t room = (size_t)SIMREPLAY_AUDIO_MAX * nch * 4 - out.length;
        if (!room) { [notes addObject:[NSString stringWithFormat:@"audio: %@ not used: the replay holds %d s", safe_name(name), SIMREPLAY_AUDIO_MAX / 48000]]; continue; }
        [out appendBytes:x.bytes length:MIN(room, x.length)];
        [used addObject:[NSString stringWithFormat:@"%@ (%.2f s)", safe_name(name), MIN(room, x.length) / (nch * 4.0) / 48000]];
    }
    if (![choice isEqual:@"none"] && ![choice isEqual:@"all"] && !found)
        [notes addObject:[NSString stringWithFormat:@"audio: the results have no clip %@", safe_name(choice)]];
    sum[@"audio_clips"] = used;
    return out;
}

/* ============================================================================
 * replay_load
 * ============================================================================ */

static NSString *hex(const uint8_t *b, size_t n) {
    NSMutableString *s = [NSMutableString string];
    for (size_t i = 0; i < n; i++) [s appendFormat:@"%02x", b[i]];
    return s;
}

/* A fact as the summary lists it: from the tester's results, or the facts file's. */
static void fact(NSMutableArray *facts, NSString *name, BOOL tester, NSString *value, NSString *where) {
    [facts addObject:@{ @"fact": name, @"from": tester ? @"results" : @"simdata", @"value": value, @"where": where }];
}

static NSDictionary *load(NSString *zip, NSString *cache, NSString *audio, NSString *unpacked, NSString **why) {
    NSFileManager *fm = [NSFileManager defaultManager];
    /* 1. The zip, unpacked: one folder, nothing but files. */
    NSString *top = unpack(zip, unpacked, why);
    if (!top) return nil;
    NSString *root = [unpacked stringByAppendingPathComponent:top];
    NSData *rj = [NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:@"results.json"]];
    NSDictionary *res = rj ? [NSJSONSerialization JSONObjectWithData:rj options:0 error:nil] : nil;
    if (![res isKindOfClass:[NSDictionary class]]) { *why = @"it has no results.json, or that isn't JSON: not a test kit results zip"; return nil; }
    /* 2. The schema, and never a replay's own results. */
    NSDictionary *schema = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:kResultsSchemaJSON length:strlen(kResultsSchemaJSON)] options:0 error:nil];
    NSMutableArray *errors = [NSMutableArray array];
    js_validate(res, schema, @"$", errors);
    if (errors.count) {
        *why = [NSString stringWithFormat:@"results.json doesn't match the results schema (tools/kit/results.schema.json):\n  %@",
                [[errors subarrayWithRange:NSMakeRange(0, MIN(errors.count, (NSUInteger)10))] componentsJoinedByString:@"\n  "]];
        return nil;
    }
    NSDictionary *cfg = res[@"config"];
    if ([dig(cfg, @[ @"simulator" ]) isKindOfClass:[NSString class]] && [cfg[@"simulator"] containsString:@"REPLAY"]) {
        *why = @"these are a replay's results: they hold no tester's mixer";
        return nil;
    }
    /* 3. No identifier anywhere; 4. what the kit scrubs, noted where found. */
    NSMutableArray *notKept = [NSMutableArray array], *scrubbed = [NSMutableArray array];
    for (NSString *f in [[fm enumeratorAtPath:root].allObjects sortedArrayUsingSelector:@selector(compare:)]) {
        if (![@[ @"txt", @"json" ] containsObject:f.pathExtension.lowercaseString]) continue;
        NSData *d = [NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:f]];
        NSString *text = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding];
        NSString *id_ = identifier_in(text ?: @"");
        if (id_) {
            *why = [NSString stringWithFormat:@"%@ holds %@, which the kit never writes: refused, and nothing of it kept", safe_name(f), id_];
            return nil;
        }
        for (NSString *what in personal_in(text ?: @""))
            [notKept addObject:[NSString stringWithFormat:@"%@: %@: not kept", safe_name(f), what]];
    }
    /* The model, and its product ID agreeing. */
    NSString *key = cfg[@"model_key"];
    BOOL z = [key isEqual:@"sixty-two-z"];
    const RaneModel *m = NULL;
    for (size_t i = 0; i < RANE_NMODELS; i++)
        if ([key isEqual:@(kRaneModels[i].uid)] || (z && kRaneModels[i].pid == 0x0009)) m = &kRaneModels[i];
    if (!m || ![cfg[@"product_id"] isEqual:[NSString stringWithFormat:@"0x%04x", m->pid]]) {
        *why = @"its config's model and product ID don't agree";
        return nil;
    }
    NSDictionary *config = scrub_config(cfg, scrubbed);
    NSDictionary *recs = res[@"records"];
    NSMutableDictionary *sum = [NSMutableDictionary dictionary], *facts = [NSMutableDictionary dictionary];
    NSMutableArray *prov = [NSMutableArray array];
    NSString *date = nil;
    NSRegularExpression *dre = [NSRegularExpression regularExpressionWithPattern:@"[0-9]{4}-[0-9]{2}-[0-9]{2}(-[0-9]+)?$" options:0 error:nil];
    NSTextCheckingResult *dm = [dre firstMatchInString:top options:0 range:NSMakeRange(0, top.length)];
    if (dm) date = [top substringWithRange:dm.range];
    NSString *label = [NSString stringWithFormat:@"%@%@%@", key, date ? @" " : @"", date ?: @""];

    /* The facts: each the results give, or the facts file's. */
    fact(prov, @"model", YES, [NSString stringWithFormat:@"%@ (product ID 0x%04x)", cfg[@"model"], m->pid], @"config.model");
    unsigned maj, min;
    NSString *fw = config[@"firmware"];
    if ([fw isKindOfClass:[NSString class]] && sscanf(fw.UTF8String, "%u.%u", &maj, &min) == 2 && maj < 256 && min < 256) {
        facts[@"fw_maj"] = @(maj); facts[@"fw_min"] = @(min);
        fact(prov, @"firmware (0x01)", YES, fw, @"config.firmware");
    } else fact(prov, @"firmware (0x01)", NO, [NSString stringWithFormat:@"%u.%02u", m->fw_maj, m->fw_min], @"Rane's last for the model (plugin/SixtyModels.h)");
    NSString *st = config[@"firmware_build_stamp"];
    if ([st isKindOfClass:[NSString class]] && st.length == 8 && js_match(st, @"^[0-9a-f]{8}$")) {
        uint8_t b[4];
        for (int i = 0; i < 4; i++) b[i] = (uint8_t)strtoul([st substringWithRange:NSMakeRange(2 * i, 2)].UTF8String, NULL, 16);
        facts[@"stamp"] = [NSData dataWithBytes:b length:4];
        fact(prov, @"build stamp (0x01)", YES, st, @"config.firmware_build_stamp");
    } else fact(prov, @"build stamp (0x01)", NO, hex(kSimdataBuildStamp, 4), @"simdata build_stamp");
    int port = 0;
    if ([config[@"usb_port"] isEqual:@"A"] || ([config[@"usb_port"] isEqual:@"B"] && m->usb_ports > 1)) {
        port = [config[@"usb_port"] isEqual:@"B"];
        facts[@"usb_port"] = @YES;
        fact(prov, @"USB port (0x45)", YES, config[@"usb_port"], @"config.usb_port");
    } else fact(prov, @"USB port (0x45)", NO, @"A", @"the simulator's default");
    NSNumber *other = dig(recs, @[ @"PORT-01", @"value", @"start_port", @"other_port_byte" ]);
    if (js_number(other) && m->usb_ports > 1) {
        facts[@"other"] = @([other intValue] != 0);
        fact(prov, @"a computer on the other port (0x45)", YES, [other intValue] ? @"yes" : @"no", @"PORT-01 start_port");
    } else fact(prov, @"a computer on the other port (0x45)", NO, @"no", @"the simulator's default");
    NSString *link = config[@"usb_link"];
    NSNumber *state = dig(recs, @[ @"USB-05", @"value", @"0x0a", @"usb_state" ]);
    if ([link isEqual:@"high speed"] || [link isEqual:@"full speed"]) {
        facts[@"port_speed"] = @([link isEqual:@"high speed"] ? 2 : 1);
        fact(prov, @"port speed (0x0a)", YES, link, @"config.usb_link");
    } else if (js_integer(state) && [state intValue] >= 0 && [state intValue] < 256) {
        facts[@"port_speed"] = state;
        fact(prov, @"port speed (0x0a)", YES, [state stringValue], @"USB-05 0x0a");
    } else fact(prov, @"port speed (0x0a)", NO, @(SIMDATA_PORT_SPEED).stringValue, @"simdata port_speed");
    NSNumber *boot = dig(recs, @[ @"FW-02", @"value", @"boot_device", @"byte5" ]);
    if (js_integer(boot) && [boot intValue] >= 0 && [boot intValue] < 256) {
        facts[@"boot_device"] = boot;
        fact(prov, @"boot device (0x13)", YES, [boot stringValue], @"FW-02 boot_device");
    } else fact(prov, @"boot device (0x13)", NO, @(SIMDATA_BOOT_DEVICE).stringValue, @"simdata boot_device");
    NSNumber *hub = config[@"hub_depth"];
    if (js_integer(hub) && [hub intValue] >= 0 && [hub intValue] <= 15) {
        facts[@"hub_depth"] = hub;
        fact(prov, @"hub depth (status)", YES, [hub stringValue], @"config.hub_depth");
    } else fact(prov, @"hub depth (status)", NO, @"0", @"the simulator's default");
    NSNumber *rt = dig(recs, @[ @"HID-02", @"value", @"round_trip", @"queries", @"0x01", @"median_ms" ]);
    if (js_number(rt) && [rt doubleValue] >= 0) {
        double ms = MIN([rt doubleValue], (double)SIMREPLAY_REPLY_MAX_MS);
        facts[@"reply_ms"] = @(ms);
        fact(prov, @"time to answer a command", YES, [NSString stringWithFormat:@"%.1f ms%@", ms, ms < [rt doubleValue] ? @" (the longest a replay sets)" : @""],
             @"HID-02: the median round trip of 0x01 through 'sixh', so it includes the driver's own path");
    } else fact(prov, @"time to answer a command", NO, [NSString stringWithFormat:@"%d ms", SIMDATA_REPLY_MS], @"simdata reply_ms");
    NSArray *dump = dump_from(root);
    if (dump.count) {
        facts[@"dump"] = dump;
        fact(prov, @"state dump (F0 17 04 F7)", YES, [NSString stringWithFormat:@"%lu messages, as captured (the tester's controls then, not where the replayed moves leave them)", (unsigned long)dump.count], @"captures/state-dump.txt");
    } else fact(prov, @"state dump (F0 17 04 F7)", NO, @"every control's value, from the control map", @"simdata controls");

    /* The reports, and the audio. */
    NSMutableData *ev = events_from(root, (uint8_t)(m->pid & 0xFF), sum, scrubbed);
    uint32_t nev = (uint32_t)(ev.length / SIMREPLAY_EVENT_BYTES);
    double len_s = 0;
    if (nev) {
        const uint8_t *e = (const uint8_t *)ev.bytes + (size_t)(nev - 1) * SIMREPLAY_EVENT_BYTES;
        uint64_t t = 0;
        for (int k = 7; k >= 0; k--) t = t << 8 | e[k];
        len_s = t / 1e6;
        fact(prov, @"the mixer's reports", YES, [NSString stringWithFormat:@"%u over %.1f s, %@ session%@", nev, len_s, sum[@"sessions"],
                                                 [sum[@"sessions"] intValue] == 1 ? @"" : @"s"], sum[@"events_from"]);
    } else fact(prov, @"the mixer's reports", NO, @"none replayed: only what sixtysim sends", @"the results have no reports");
    NSData *frames = audio_from(root, audio ?: @"all", m->nch_in, sum, scrubbed);
    uint32_t nframes = (uint32_t)(frames.length / (m->nch_in * 4));
    if (nframes) fact(prov, @"capture audio", YES, [NSString stringWithFormat:@"%.2f s of %@: every channel, in place of the tones and the loopback",
                                                    nframes / 48000.0, [sum[@"audio_clips"] componentsJoinedByString:@", "]], @"captures/*.wav");
    else fact(prov, @"capture audio", NO, [audio isEqual:@"none"] ? @"the tones and the loopback (--audio none)" : @"the tones and the loopback (no usable clip)", @"simdata tones");
    fact(prov, @"USB serial", NO, @SIMDATA_SERIAL, @"simdata serial: a tester's serial is never taken");
    fact(prov, @"0x37 and the Sixty-Four handshake", NO, @"the facts file's fake answers", @"simdata: a replay never answers as a mixer would");
    fact(prov, @"the control map", NO, @"names, numbers and start values", @"simdata controls");

    /* 5. The summary, the only thing left in the cache. */
    [sum addEntriesFromDictionary:@{
        @"label": label, @"model": @(m->name), @"z": @(z), @"simulated_run": res[@"simulated"], @"config": config,
        @"facts": prov, @"scrubbed": scrubbed, @"not_kept": notKept, @"events": @(nev), @"events_seconds": @(len_s),
        @"audio_frames": @(nframes), @"loaded": [[NSISO8601DateFormatter new] stringFromDate:[NSDate date]],
    }];
    NSData *plist = [NSPropertyListSerialization dataWithPropertyList:sum format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
    NSString *sp = [cache stringByAppendingPathComponent:@"replay.plist"];
    if (!plist || ![plist writeToFile:sp atomically:YES]) { *why = @"the replay's summary couldn't be written to its cache"; return nil; }
    chmod(sp.fileSystemRepresentation, 0600);
    return @{
        @"pid": @(m->pid), @"z": @(z), @"port": @(port), @"label": label, @"facts": facts,
        @"events": ev, @"audio": frames, @"audio_channels": @(nframes ? m->nch_in : 0), @"summary": sum,
    };
}

NSDictionary *replay_load(NSString *zip, NSString *cache, NSString *audio, NSString **why) {
    __autoreleasing NSString *dummy = nil;
    if (!why) why = &dummy;
    NSFileManager *fm = [NSFileManager defaultManager];
    /* A fresh cache, the user's alone. */
    if (!replay_clean(cache) || ![fm createDirectoryAtPath:cache withIntermediateDirectories:YES
                                                attributes:@{ NSFilePosixPermissions: @0700 } error:nil]) {
        *why = @"its cache couldn't be made";
        return nil;
    }
    chmod(cache.fileSystemRepresentation, 0700);
    NSString *unpacked = [cache stringByAppendingPathComponent:@"unpacked"];
    NSDictionary *r = load(zip, cache, audio, unpacked, why);
    /* The unpacked zip goes, whatever happened; a refused zip leaves nothing at all. */
    [fm removeItemAtPath:unpacked error:nil];
    if (!r) replay_clean(cache);
    return r;
}

OSStatus replay_hand_over(NSDictionary *replay, double speed, BOOL loop, OSStatus (^write)(NSDictionary *cmd)) {
    NSData *ev = replay[@"events"], *audio = replay[@"audio"];
    uint32_t nch = [replay[@"audio_channels"] unsignedIntValue];
    uint32_t nev = (uint32_t)(ev.length / SIMREPLAY_EVENT_BYTES), frames = nch ? (uint32_t)(audio.length / (nch * 4)) : 0;
    /* What it is, its facts; then its reports and samples in parts; then on. */
    OSStatus e = write(@{ @"cmd": @"replay-begin", @"pid": replay[@"pid"], @"z": replay[@"z"], @"port": replay[@"port"],
                          @"label": replay[@"label"], @"facts": replay[@"facts"], @"events": @(nev),
                          @"audio_frames": @(frames), @"audio_channels": @(nch) });
    const uint32_t per_ev = CHUNK_BYTES / SIMREPLAY_EVENT_BYTES;
    for (uint32_t i = 0; !e && i < nev; i += per_ev) {
        NSUInteger n = MIN(per_ev, nev - i);
        e = write(@{ @"cmd": @"replay-events", @"offset": @(i),
                     @"bytes": [ev subdataWithRange:NSMakeRange((NSUInteger)i * SIMREPLAY_EVENT_BYTES, n * SIMREPLAY_EVENT_BYTES)] });
    }
    const uint32_t per_frames = nch ? CHUNK_BYTES / (nch * 4) : 1;
    for (uint32_t i = 0; !e && i < frames; i += per_frames) {
        NSUInteger n = MIN(per_frames, frames - i);
        e = write(@{ @"cmd": @"replay-audio", @"offset": @(i), @"bytes": [audio subdataWithRange:NSMakeRange((NSUInteger)i * nch * 4, n * nch * 4)] });
    }
    if (!e) e = write(@{ @"cmd": @"replay-start", @"speed": @(speed), @"loop": @(loop) });
    return e;
}

NSDictionary *replay_summary(NSString *cache) {
    NSData *d = [NSData dataWithContentsOfFile:[cache stringByAppendingPathComponent:@"replay.plist"]];
    id p = d ? [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:nil] : nil;
    return [p isKindOfClass:[NSDictionary class]] ? p : nil;
}

void replay_print(NSDictionary *sum, NSDictionary *state) {
    BOOL on = [state[@"replay"] boolValue];
    printf("Replay: %s\n", on ? "ON: the simulated mixer is a tester's, from their results: SIMULATED REPLAY, nothing measured" :
                              sum ? "loaded, not on (sixtysim replay off cleans it up)" : "none");
    if (!sum) return;
    printf("  Source              : %s results, %s\n", [sum[@"simulated_run"] boolValue] ? "SIMULATED (canned, not a tester's mixer)" : "a tester's",
           [sum[@"label"] UTF8String]);
    printf("  Their config (scrubbed):\n");
    NSDictionary *cfg = sum[@"config"];
    for (NSString *k in [cfg.allKeys sortedArrayUsingSelector:@selector(compare:)])
        printf("    %-22s %s\n", k.UTF8String, [[cfg[k] description] UTF8String]);
    printf("  Facts from their results:\n");
    for (NSDictionary *f in sum[@"facts"])
        if ([f[@"from"] isEqual:@"results"]) printf("    %-34s %s  [%s]\n", [f[@"fact"] UTF8String], [f[@"value"] UTF8String], [f[@"where"] UTF8String]);
    printf("  Facts from the facts file (tools/sim/simdata.json) or the simulator, as without a replay:\n");
    for (NSDictionary *f in sum[@"facts"])
        if (![f[@"from"] isEqual:@"results"]) printf("    %-34s %s  [%s]\n", [f[@"fact"] UTF8String], [f[@"value"] UTF8String], [f[@"where"] UTF8String]);
    for (NSString *key in @[ @"scrubbed", @"not_kept" ]) {
        NSArray *a = sum[key];
        if (!a.count) continue;
        printf("  %s:\n", [key isEqual:@"scrubbed"] ? "Scrubbed, skipped or not usable" : "Personal data found in the zip and not kept");
        for (NSString *s in a) printf("    %s\n", s.UTF8String);
    }
    if (!on) return;
    NSArray *driver = state[@"replay_facts"];
    printf("  In the driver       : %s\n", [[driver componentsJoinedByString:@", "] UTF8String]);
    printf("  Reports             : %u of %u sent (%u dropped while the mixer's reports were off), at %.1f of %.1f s, %gx%s%s\n",
           [state[@"replay_sent"] unsignedIntValue], [state[@"replay_events"] unsignedIntValue], [state[@"replay_dropped"] unsignedIntValue],
           [state[@"replay_pos_s"] doubleValue], [state[@"replay_len_s"] doubleValue], [state[@"replay_speed"] doubleValue],
           [state[@"replay_loop"] boolValue] ? [NSString stringWithFormat:@", looped (%u passes done)", [state[@"replay_loops"] unsignedIntValue]].UTF8String : "",
           [state[@"replay_done"] boolValue] ? ", finished" : [state[@"replay_playing"] boolValue] ? ", playing" :
           [state[@"replay_events"] unsignedIntValue] ? ", starts when the driver has finished connecting (2 s)" : "");
    printf("  Capture             : %s\n", [state[@"replay_audio_frames"] unsignedIntValue] ?
           [NSString stringWithFormat:@"%.2f s of their clips, %s", [state[@"replay_audio_frames"] unsignedIntValue] / 48000.0,
            [state[@"replay_loop"] boolValue] ? "looped" : "once from each stream's start, then silence"].UTF8String : "the tones and the loopback");
}

BOOL replay_clean(NSString *cache) {
    /* Only a replay cache: never an empty or a computed root. */
    if (cache.length < 2 || ![cache.lastPathComponent isEqual:@"replay"] || [cache isEqual:@"/"]) return NO;
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:cache]) return YES;
    return [fm removeItemAtPath:cache error:nil];
}
