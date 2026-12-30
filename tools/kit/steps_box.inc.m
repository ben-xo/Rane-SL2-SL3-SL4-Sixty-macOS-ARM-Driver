// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * steps_box.inc.m — the steps a box's rows run when its table gives their facts (the SL 2's, SL 3's and SL 4's:
 * tools/kit/boxes/sl2.json and its neighbours), included by steps.m before the tables; their diagnostic is steps.m's.
 * Each reads its row's own facts (kit_step_args: the questions it answers are the row's ids), and reaches the box only
 * through its command-line panel,
 * read only (KitRun's panel:, which allows status, stream, watch and --version alone), the USB registry, the driver's
 * log and the Mac: it sends the box nothing itself. Each prompt names a control or socket by the text printed on the box
 * (the table's panel; kit_fill).
 *
 * The SL boxes have no record bus: what they play can only be heard, at the DJ mixer they are cabled to, or measured with
 * a loopback cable from an output to an input of the box. A tester has no cable, so their rows listen (the tester says
 * what they hear); with the cable in (an SL driver's tools/validate.sh writes "listening" in the kit's leave-out file,
 * --leave-out), the same rows measure through it instead, and need the capture (their rows' capture: cable).
 */

/* ---- Helpers ---- */

/* The row's ids, as a list. */
static NSArray<NSString *> *row_ids(const KitStep *s) {
    NSMutableArray *a = [NSMutableArray array];
    for (NSString *q in [@(s->ids) componentsSeparatedByString:@","]) if (q.length) [a addObject:q];
    return a;
}
/* One part, of every question the row answers. */
static void row_part(KitRun *k, const KitStep *s, NSString *name, NSString *status, id value, NSArray *evidence, NSString *notes) {
    for (NSString *q in row_ids(s)) [k part:q name:name status:status value:value evidence:evidence notes:notes];
}
/* A question of the row's args, {"en", "es"}, in the tester's words: each {id} a control as printed (kit_fill). */
static NSString *row_ask(KitRun *k, NSString *key, NSDictionary *t, KitAskKind kind) {
    return [k ask:key en:kit_fill(k.model, 0, 1, t[@"en"] ?: @"", NO) es:kit_fill(k.model, 0, 1, t[@"es"] ?: t[@"en"] ?: @"", YES) kind:kind];
}
/* The running step's row (kit_run_all sets it). */
static const KitStep *box_step(KitRun *k) { return k.step; }
/* A field of the box's status, as its panel prints it ("Firmware Ver"), or nil. */
static NSString *box_field(KitRun *k, NSString *field) {
    NSString *v = [k boxStatus][field];
    return v.length ? v : nil;
}
/* A version a.b.c is v or later. */
static BOOL version_at_least(NSString *a, NSString *v) {
    NSArray *x = [a componentsSeparatedByString:@"."], *y = [v componentsSeparatedByString:@"."];
    for (NSUInteger i = 0; i < 3; i++) {
        int p = i < x.count ? [x[i] intValue] : 0, q = i < y.count ? [y[i] intValue] : 0;
        if (p != q) return p > q;
    }
    return YES;
}
/* The driver and panel are new enough for the panel's stream and watch (auto.driver's needs). */
static BOOL box_new(KitRun *k) { return [k.scratch[@"box_new"] boolValue]; }
/* The driver's log lines since t that match a pattern, each without its prefix up to the driver's tag. */
static NSArray<NSString *> *log_lines(KitRun *k, double t, NSString *pattern) {
    NSString *log = [k.be driverLogSince:t];
    NSMutableArray *out = [NSMutableArray array];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
    for (NSString *line in [log componentsSeparatedByString:@"\n"]) {
        if (![re firstMatchInString:line options:0 range:NSMakeRange(0, line.length)]) continue;
        NSRange tag = [line rangeOfString:@"] " options:NSBackwardsSearch];
        [out addObject:[k scrub:tag.location != NSNotFound ? [line substringFromIndex:tag.location + 2] : line]];
    }
    return out;
}
/* The answer to a question of y or n, as the results give it. */
static NSString *yes_no(NSString *a) { return [a isEqual:@"y"] ? @"yes" : [a isEqual:@"n"] ? @"no" : nil; }
/* What each deck of Serato showed, from a typed answer: its words that are a deck mode, in lower case. */
static NSString *deck_modes(NSString *a) {
    NSMutableArray *w = [NSMutableArray array];
    for (NSString *x in [a.lowercaseString componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]])
        if ([@[ @"rel", @"abs", @"int", @"thru" ] containsObject:x]) [w addObject:x];
    return w.count ? [w componentsJoinedByString:@" "] : nil;
}

/* ---- The start: what the run is on ---- */

/* The config every results file has (docs/KIT-RESULTS.md), from the USB registry, the panel's status, the Mac and the
   installed driver; and the box here, running its firmware, alone (kit_preflight saw to it). */
static void step_box_start(KitRun *k) {
    NSDictionary *mac = [k.be macInfo], *inst = [k.be installed], *st = [k boxStatus];
    NSArray *usb = [k.be usbDevices];
    NSDictionary *props = usb.count ? usb[0][@"props"] : @{};
    NSString *fw = st[@"Firmware Ver"] ?: @"not known", *port = st[@"USB Port"];
    int bcd = [props[@"bcdDevice"] intValue];
    [k.config addEntriesFromDictionary:@{
        @"model": @(k.model->title), @"model_key": @(k.model->key), @"product_id": [NSString stringWithFormat:@"0x%04x", [props[@"idProduct"] intValue]],
        @"firmware": fw, @"firmware_mode": k.box->firmwareByName ? @"running firmware (its USB product name shows)"
                                                                 : [NSString stringWithFormat:@"running firmware (bcdDevice 0x%04x)", bcd],
        @"macos": mac[@"macos"] ?: @"", @"arch": mac[@"arch"] ?: @"", @"process_arch": mac[@"process_arch"] ?: @"", @"mac_model": mac[@"mac_model"] ?: @"",
        @"usb_port": [port isEqual:@"A"] || [port isEqual:@"B"] ? port : @"not known",
        @"hub_depth": @([st[@"USB Hubs"] intValue]), @"usb_link": st[@"USB Link"] ?: @"not known",
        @"driver_version": inst[@"driver_version"] ?: @"not installed", @"driver_build": [st[@"Driver Build"] isEqual:@"DEBUG"] ? @"debug" : @"release",
        @"kit_version": @(SIXTY_VERSION), @"tester_language": g_kit_es ? @"es" : @"en",
        @"serato_version": inst[@"serato_version"] ?: @"not installed", @"test_level_dbfs": num(-30.0),
        @"loopback_cable": @(kit_leave_out(@"listening")),
    }];
    NSDictionary *host = [k.be driverHost];
    k.config[@"driver_host"] = host[@"case"];
    k.config[@"driver_host_name"] = host[@"name"];
    [k check:KIT_CHECK_MIXER(k) result:@"pass" detail:[NSString stringWithFormat:@"%s, firmware %@", k.model->title, fw]];
}

/* ---- Automatic ---- */

/* The Mac: macOS, its processor and model (auto.mac). */
static void step_box_mac(KitRun *k) {
    NSDictionary *mac = [k.be macInfo];
    row_part(k, box_step(k), @"mac", ANS, @{ @"macos": mac[@"macos"] ?: @"", @"arch": mac[@"arch"] ?: @"", @"mac_model": mac[@"mac_model"] ?: @"" }, nil, nil);
    [k resultLine:@"DONE" text:[NSString stringWithFormat:@"macOS %@, %@, %@", mac[@"macos"], mac[@"arch"], mac[@"mac_model"]]];
}

/* The driver and the panel installed, and new enough for the panel's stream and watch (args: needs). With no driver,
   every step that needs it is skipped, as with no driver device. */
static void step_box_driver(KitRun *k) {
    NSDictionary *inst = [k.be installed], *a = kit_step_args(box_step(k));
    NSString *drv = inst[@"driver_version"], *panel = inst[@"panel_version"];
    if (!drv.length || [drv isEqual:@"not installed"] || !panel.length) {
        [k check:@"the driver and its panel are installed" result:@"fail" detail:@"not installed: install it first (Install.command), then run the kit again"];
        k.noDriver = @"not run: the driver isn't installed";
        return;
    }
    BOOL ok = version_at_least(drv, a[@"needs"]) && version_at_least(panel, a[@"needs"]);
    k.scratch[@"box_new"] = @(ok);
    [k check:@"the driver and its panel are installed" result:@"pass"
      detail:[NSString stringWithFormat:@"driver %@, panel %@, kit %s%@", drv, panel, SIXTY_VERSION,
              ok ? @"" : [NSString stringWithFormat:@"; older than %@: the stream steps need this download's driver", a[@"needs"]]]];
}

/* The process the driver runs in (auto.host). */
static void step_box_host(KitRun *k) {
    NSDictionary *h = [k.be driverHost];
    BOOL none = [h[@"case"] isEqual:@"none"];
    row_part(k, box_step(k), @"host", none ? FLD : ANS, @{ @"host": h[@"case"], @"name": h[@"name"] }, nil, nil);
    [k resultLine:none ? @"FAIL" : @"DONE" text:none ? [NSString stringWithFormat:@"the driver is installed, but macOS isn't running it: no \"%@\" process", h[@"name"]]
                                                     : @"the driver is loaded, in its own process"];
}

/* The box's USB identity, from the registry, and its link, from the panel (auto.usb). The serial is recorded only as the
   one every box gives, or "other". */
static void step_box_usb(KitRun *k) {
    NSArray *usb = [k.be usbDevices];
    NSDictionary *p = usb.count ? usb[0][@"props"] : @{};
    NSString *serial = [p[@"kUSBSerialNumberString"] isEqual:@(k.box->serialAll)] ? @(k.box->serialAll) : @"other";
    NSString *link = box_field(k, @"USB Link") ?: @"not known";
    NSDictionary *v = @{ @"product_id": [NSString stringWithFormat:@"0x%04x", [p[@"idProduct"] intValue]],
                         @"bcdDevice": [NSString stringWithFormat:@"0x%04x", [p[@"bcdDevice"] intValue]], @"product": p[@"kUSBProductString"] ?: @"",
                         @"serial": serial, @"registry_speed": p[@"Device Speed"] ?: [NSNull null], @"link": link };
    row_part(k, box_step(k), @"identity", usb.count ? ANS : FLD, v, nil, usb.count ? nil : @"not found in the registry");
    [k resultLine:usb.count ? @"DONE" : @"FAIL" text:[NSString stringWithFormat:@"product ID %@, bcdDevice %@, product %@, serial %@; the box's link: %@",
                                                       v[@"product_id"], v[@"bcdDevice"], v[@"product"], serial, link]];
}

/* The box's status (auto.status): the fields its row names (args: fields, each [panel field, results name]), and where
   its row says so, a note in the box's state dump, from the panel's watch (args: watch_note, {note, as}). */
static void step_box_status(KitRun *k) {
    NSDictionary *a = kit_step_args(box_step(k)), *st = [k boxStatus];
    NSMutableDictionary *v = [NSMutableDictionary dictionary];
    NSMutableArray *said = [NSMutableArray array];
    for (NSArray *f in a[@"fields"]) {
        NSString *val = st[f[0]];
        /* A field an older panel names otherwise (args: fields' third, its older name and how its values read). */
        if (!val.length && f.count > 2) {
            NSString *old = st[f[2][0]];
            val = old.length ? (f[2][1][old] ?: old) : nil;
        }
        v[f[1]] = val ?: @"not known";
        [said addObject:[NSString stringWithFormat:@"%@ %@", f[0], v[f[1]]]];
    }
    NSDictionary *note = a[@"watch_note"];
    if (note) {
        NSString *state = @"not known (needs a newer panel)";
        if (box_new(k)) {
            NSString *w = [k panel:@[ @"watch", @"2" ]];
            NSString *found = nil;
            NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:[NSString stringWithFormat:@"note %@ (on|off)", note[@"note"]] options:0 error:nil];
            for (NSTextCheckingResult *m in [re matchesInString:w ?: @"" options:0 range:NSMakeRange(0, w.length)]) found = [w substringWithRange:[m rangeAtIndex:1]];
            state = found ?: @"not reported";
        }
        v[note[@"as"]] = state;
        [said addObject:[NSString stringWithFormat:@"%@ %@", note[@"as"], state]];
    }
    row_part(k, box_step(k), @"status", st.count ? ANS : FLD, v, nil, st.count ? nil : @"the panel's status couldn't be read");
    [k resultLine:st.count ? @"DONE" : @"FAIL" text:[said componentsJoinedByString:@", "]];
}

/* Input peaks from the panel's stream: each "<n> s  inputs (dBFS):  <pair> <dBFS|silent|NaN> ..." line, the loudest
   each pair reached, in dBFS (-inf for silent), by the pair's printed name. */
static NSDictionary<NSString *, NSNumber *> *stream_peaks(NSString *out, NSArray<NSString *> *pairs) {
    NSMutableDictionary *pk = [NSMutableDictionary dictionary];
    for (NSString *line in [out componentsSeparatedByString:@"\n"]) {
        NSRange r = [line rangeOfString:@"inputs (dBFS):"];
        if (r.location == NSNotFound) continue;
        NSString *rest = [line substringFromIndex:NSMaxRange(r)];
        for (NSString *pair in pairs) {
            NSRange q = [rest rangeOfString:[NSString stringWithFormat:@" %@ ", pair]];
            if (q.location == NSNotFound) continue;
            NSString *val = [[[rest substringFromIndex:NSMaxRange(q)] componentsSeparatedByString:@" "] firstObject];
            double d = [val isEqual:@"silent"] ? -INFINITY : [val isEqual:@"NaN"] ? NAN : val.doubleValue;
            NSNumber *was = pk[pair];
            if (!was || isnan(d) || d > was.doubleValue) pk[pair] = @(d);
        }
    }
    return pk;
}
static id dbfs_value(NSNumber *n) { return !n ? [NSNull null] : isinf(n.doubleValue) ? @"silent" : isnan(n.doubleValue) ? @"NaN" : num(n.doubleValue); }

/* A stream of silence through the driver for the row's seconds, the panel printing each input's peak (auto.stream); the
   driver's log from its start is what auto.padbyte reads. */
static void step_box_stream(KitRun *k) {
    NSDictionary *a = kit_step_args(box_step(k));
    if (!box_new(k)) { row_part(k, box_step(k), @"stream", SKP, nil, nil, @"not run: the installed driver is older than the stream steps need"); return; }
    k.scratch[@"stream_t0"] = @([k.be now]);
    NSString *secs = [a[@"seconds"] description];
    NSString *out = [k panel:@[ @"stream", secs ]];
    k.scratch[@"stream_ran"] = @(out != nil);
    NSString *file = [k writeText:out ?: @"" name:@"captures/stream-silence.txt"];
    NSString *last = [[[out ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsSeparatedByString:@"\n"] lastObject];
    NSDictionary *pk = stream_peaks(out, a[@"pairs"]);
    NSMutableDictionary *inputs = [NSMutableDictionary dictionary];
    for (NSString *p in pk) inputs[p] = dbfs_value(pk[p]);
    /* The inputs' peaks are the panel's capture, which macOS turns to silence when it refuses the microphone: the reason
       goes in their place. The stream itself runs either way, and the driver's own counts (auto.padbyte) are its own. */
    NSString *refused = kit_mic_refused(k);
    row_part(k, box_step(k), @"stream", out ? ANS : FLD, @{ @"seconds": a[@"seconds"], @"input_peaks_dbfs": refused ?: (id)inputs, @"last_line": last ?: @"" }, @[ file ],
             out ? [NSString stringWithFormat:@"%@ s of silence through the driver", secs] : @"the stream didn't run");
    [k check:[NSString stringWithFormat:@"a %@ s stream through the driver", secs] result:out ? @"pass" : @"fail" detail:last ?: @""];
}

/* A line the driver logs, or doesn't, since the step the row names started (args: pattern, since, none) (auto.padbyte:
   a capture sample whose pad byte wasn't 0, logged at a stream's stop). */
static void step_box_log(KitRun *k) {
    NSDictionary *a = kit_step_args(box_step(k));
    NSNumber *t0 = k.scratch[[a[@"since"] stringByAppendingString:@"_t0"]] ?: k.scratch[@"stream_t0"];
    if (!t0) { row_part(k, box_step(k), @"log", SKP, nil, nil, [NSString stringWithFormat:@"not run: %@ didn't run", a[@"since"]]); return; }
    /* With no stream there was nothing for the driver to log. */
    if ([k.scratch[@"stream_ran"] isEqual:@NO]) { row_part(k, box_step(k), @"log", SKP, nil, nil, @"the stream didn't run"); return; }
    [k.be sleep:2.0];
    NSArray *lines = log_lines(k, t0.doubleValue, a[@"pattern"]);
    row_part(k, box_step(k), @"log", ANS, @{ @"lines": lines }, nil, lines.count ? lines.lastObject : a[@"none"]);
    [k resultLine:@"DONE" text:lines.count ? lines.lastObject : a[@"none"]];
}

/* ---- At the Mac: Serato DJ Pro 2.5.5 ---- */

/* The row's further questions with Serato still open (args: more): each a deck question, {key, en, es, as}, or, for a
   box with a rate switch, the switch moved while a track plays ({rate_flip: ...}). Their answers go into the record. */
static NSString *serato_rate_flip(KitRun *k, NSDictionary *f) {
    NSString *r0 = box_field(k, @"Box Rate");
    if (!r0) return @"SAMPLE RATE: the box's rate isn't known";
    __weak KitRun *w = k;
    NSString *(^rate)(void) = ^NSString *{ return box_field(w, @"Box Rate"); };
    double t0 = [k.be now];
    if (![k waitFor:@"guided.serato.flip" en:kit_fill(k.model, 0, 1, f[@"flip"][@"en"], NO) es:kit_fill(k.model, 0, 1, f[@"flip"][@"es"], YES)
              until:^BOOL { NSString *r = rate(); return r && ![r isEqual:r0]; } timeout:KIT_WAIT_PERSON])
        return [NSString stringWithFormat:@"SAMPLE RATE: the switch didn't move within %.0f s", KIT_WAIT_PERSON];
    BOOL back = [k waitFor:@"guided.serato.back" en:kit_fill(k.model, 0, 1, f[@"back"][@"en"], NO) es:kit_fill(k.model, 0, 1, f[@"back"][@"es"], YES)
                     until:^BOOL { return [rate() isEqual:r0]; } timeout:KIT_WAIT_PERSON];
    NSString *seen = yes_no(row_ask(k, @"guided.serato.seen", kit_leave_out(@"listening") ? f[@"seen_cable"] : f[@"seen"], KitAskYesNo));
    NSUInteger held = log_lines(k, t0, @"Stream start held").count;
    return seen ? [NSString stringWithFormat:@"SAMPLE RATE from %@ and %@: Serato followed each time: %@; the driver held the restart %lu times", r0,
                   back ? @"moved back" : @"not moved back", seen, (unsigned long)held]
                : [NSString stringWithFormat:@"SAMPLE RATE: no answer (switch %@; the driver held the restart %lu times)", back ? @"moved back" : @"not moved back",
                   (unsigned long)held];
}

/* A question about a pair of Serato's decks (row_ask's, with pair: 1 or 3, the first of the two), its {pair} the pair's
   place among the channels by the deck numbering (kit_serato_pair). */
static NSString *serato_deck_ask(KitRun *k, NSString *key, NSDictionary *t, BOOL ofMixer) {
    int first = [t[@"pair"] intValue];
    NSString *place = first ? kit_serato_pair(k, first, ofMixer, NO, NO) : nil;
    if (!place) return row_ask(k, key, t, KitAskText);
    NSString *en = kit_subst(t[@"en"], @{ @"pair": place }), *es = kit_subst(t[@"es"], @{ @"pair": kit_serato_pair(k, first, ofMixer, YES, NO) });
    return [k ask:key en:kit_fill(k.model, 0, 1, en, NO) es:kit_fill(k.model, 0, 1, es, YES) kind:KitAskText];
}
/* Where that question's decks are, as the results say it; nil for a question of no pair. */
static NSString *serato_decks_on(KitRun *k, NSDictionary *t, BOOL ofMixer) {
    return t[@"pair"] ? kit_serato_pair(k, [t[@"pair"] intValue], ofMixer, NO, YES) : nil;
}

/* Serato DJ Pro 2.5.5 with the box (guided.serato): its copy, by bundle ID, opened by the kit (a copy already running
   quits first, so the launch is seen); Serato's deck numbering (args: numbering); what each deck shows as it opens (args:
   decks); a track for about a minute, heard, or with the loopback cable in, watched on screen; the capture gaps the
   driver logged meanwhile; then the row's further questions (args: more). */
static void step_box_serato(KitRun *k) {
    const KitStep *s = box_step(k);
    NSDictionary *a = kit_step_args(s);
    if (kit_leave_out(@"serato")) { row_part(k, s, @"serato", SKP, nil, nil, @"not run: left out of this run"); return; }
    NSArray *copies = [k.be seratoCopies];
    NSDictionary *c = kit_serato_pick(copies, @"2.5.5");
    if (!c) {
        row_part(k, s, @"serato", SKP, nil, nil, [NSString stringWithFormat:@"not run: no copy of Serato DJ Pro 2.5.5 on this Mac%@",
                                                   copies.count ? [NSString stringWithFormat:@" (found: %@)", kit_serato_versions(copies)] : @""]);
        return;
    }
    if ([k.be seratoRunning]) ask_serato_quit(k, @"guided.serato.quit", @"Quit Serato DJ Pro, so the kit sees it open. Press Return.",
                                              @"Cierra Serato DJ Pro, para que el kit lo vea abrirse. Pulsa Retorno.");
    if ([k.be seratoRunning]) { row_part(k, s, @"serato", SKP, nil, nil, @"not run: Serato wasn't quit"); return; }
    double t0 = [k.be now];
    NSString *name = [c[@"path"] lastPathComponent].stringByDeletingPathExtension;
    if (!open_serato(k, c)) {
        __weak KitRun *w = k;
        if (![k waitFor:@"guided.serato.open" en:[NSString stringWithFormat:@"Open %@ %@.", name, kit_serato_from(c[@"path"], NO)]
                     es:[NSString stringWithFormat:@"Abre %@ %@.", name, kit_serato_from(c[@"path"], YES)]
                  until:^BOOL { return [w.be seratoRunning]; } timeout:KIT_WAIT_PERSON]) {
            row_part(k, s, @"serato", SKP, nil, nil, @"not run: Serato wasn't opened");
            return;
        }
    }
    NSDictionary *run = [k.be seratoRunningCopy];
    if (![run[@"version"] isEqual:@"2.5.5"]) {
        row_part(k, s, @"serato", SKP, nil, nil, [NSString stringWithFormat:@"not run: Serato DJ Pro %@ was opened, not 2.5.5",
                                                   [run[@"version"] length] ? run[@"version"] : @"(version not known)"]);
        return;
    }
    /* Serato's deck numbering, before any prompt that names its decks (args: numbering, {decks, of, fixed}). */
    NSDictionary *numbering = a[@"numbering"];
    BOOL ofMixer = [numbering[@"of"] isEqual:@"mixer"];
    if (numbering) kit_serato_numbering(k, @"guided.serato.numbering", [numbering[@"decks"] intValue], ofMixer, numbering[@"fixed"]);
    NSString *decks = deck_modes(serato_deck_ask(k, @"guided.serato", a[@"decks"], ofMixer));
    [k.be sleep:1.0];
    NSArray *seen = log_lines(k, t0, @"Streaming started|Streaming stopped|thru restored|Decks routed");
    double t1 = [k.be now];
    NSString *played = yes_no(row_ask(k, @"guided.serato.play", kit_leave_out(@"listening") ? a[@"play_cable"] : a[@"play"], KitAskYesNo));
    NSArray *gaps = log_lines(k, t1, @"ms not captured");
    NSMutableDictionary *v = [@{ @"decks_at_launch": decks ?: [NSNull null], @"driver": [seen subarrayWithRange:NSMakeRange(0, MIN(seen.count, 4u))],
                                 @"track_seconds": num([k.be now] - t1), @"track_clean": played ?: [NSNull null],
                                 @"capture_gaps": [gaps subarrayWithRange:NSMakeRange(0, MIN(gaps.count, 3u))],
                                 @"heard": @(!kit_leave_out(@"listening")) } mutableCopy];
    NSString *on = serato_decks_on(k, a[@"decks"], ofMixer);
    if (on) v[@"decks_1_2_on"] = on;
    NSMutableArray *more = [NSMutableArray array];
    for (NSDictionary *m in a[@"more"]) {
        if (m[@"rate_flip"]) {
            NSString *on = yes_no(row_ask(k, @"guided.serato.rate", kit_leave_out(@"listening") ? m[@"rate_flip"][@"playing_cable"] : m[@"rate_flip"][@"playing"], KitAskYesNo));
            if ([on isEqual:@"yes"]) [more addObject:serato_rate_flip(k, m[@"rate_flip"])];
            else if (on) [more addObject:@"SAMPLE RATE: no track playing"];
            /* With no answer to any question so far, none is recorded here either, so the step is skipped. */
            else if (decks || played || more.count) [more addObject:@"SAMPLE RATE: no answer"];
            continue;
        }
        NSString *d = deck_modes(serato_deck_ask(k, m[@"key"], m, ofMixer));
        NSString *where = serato_decks_on(k, m, ofMixer);
        if (d) [more addObject:[NSString stringWithFormat:@"%@%@: %@", m[@"as"], where ? [NSString stringWithFormat:@" (%@)", where] : @"", d]];
    }
    if (more.count) v[@"more"] = more;
    BOOL any = decks || played || more.count;
    NSString *why;
    NSString *counts = serato_counts(k, t0, &why);
    row_part(k, s, @"serato", any ? counts : SKP, v, nil, any ? [NSString stringWithFormat:@"%@Serato DJ Pro 2.5.5 at %@", why ? [why stringByAppendingString:@"; "] : @"",
                                                                 kit_tilde(run[@"path"])]
                                                        : [NSString stringWithFormat:@"no answer (driver: %@)", seen.count ? [seen componentsJoinedByString:@"; "] : @"nothing logged"]);
}

/* ---- At the mixer ---- */

/* The tone (guided.tone): the panel plays a quiet tone on the row's output pair (args: pair). With no loopback cable, the
   tester listens at the DJ mixer the box is cabled to and says whether they hear it (args: listen); with it in, the kit
   reads the tone's level on the cable's input (args: cable_in) instead, and needs the capture. */
static void tone_step(KitRun *k, NSString *key, NSDictionary *a) {
    const KitStep *s = box_step(k);
    if (!box_new(k)) { row_part(k, s, @"tone", SKP, nil, nil, @"not run: the installed driver is older than the stream steps need"); return; }
    if (kit_leave_out(@"listening")) {
        NSString *out = [k panel:@[ @"stream", @"3", a[@"pair"] ]];
        NSString *file = [k writeText:out ?: @"" name:[NSString stringWithFormat:@"captures/%@.txt", key]];
        NSNumber *pk = stream_peaks(out, @[ a[@"cable_in"] ])[a[@"cable_in"]];
        BOOL found = pk && !isnan(pk.doubleValue) && pk.doubleValue > -40.0;
        row_part(k, s, key, out ? (found ? ANS : FLD) : FLD, @{ @"measured_on": a[@"cable_in"], @"peak_dbfs": dbfs_value(pk) }, @[ file ],
                 @"with the loopback cable in: the tone (-30 dBFS) should come back above -40 dBFS");
        [k check:@"the tone comes back through the loopback cable" result:found ? @"pass" : @"fail" detail:[NSString stringWithFormat:@"%@: %@", a[@"cable_in"], dbfs_value(pk)]];
        return;
    }
    if (![k panelStart:@[ @"stream", [NSString stringWithFormat:@"%.0f", KIT_WAIT_PERSON], a[@"pair"] ]]) {
        row_part(k, s, key, FLD, nil, nil, @"the tone's stream didn't start");
        return;
    }
    NSString *heard = yes_no(row_ask(k, key, a[@"listen"], KitAskYesNo));
    int rc = 0;
    NSString *out = [k panelStop:&rc];
    NSString *file = [k writeText:out ?: @"" name:[NSString stringWithFormat:@"captures/%@.txt", key]];
    if (rc != 0 && rc != 130) { row_part(k, s, key, FLD, nil, @[ file ], @"the tone's stream stopped early"); return; }
    row_part(k, s, key, heard ? ANS : SKP, @{ @"heard": heard ?: [NSNull null] }, @[ file ], heard ? nil : @"no answer");
}
static void step_box_tone(KitRun *k) { tone_step(k, @"guided.tone", kit_step_args(box_step(k))); }

/* A question the tester answers at the box (args: key, ask {en, es}, kind yesno or choice, choices, field: the status
   field the answer is set beside), as guided.power and guided.socket ask. */
static void step_box_ask(KitRun *k) {
    const KitStep *s = box_step(k);
    NSDictionary *a = kit_step_args(s);
    if (kit_leave_out(@"listening") && [a[@"not_with_cable"] boolValue]) {
        row_part(k, s, @"answer", SKP, nil, nil, @"not run: left out with the loopback cable in (validate asks it itself)");
        return;
    }
    BOOL choice = [a[@"kind"] isEqual:@"choice"];
    NSString *ans = row_ask(k, a[@"key"], a[@"ask"], choice ? KitAskText : KitAskYesNo);
    NSString *v = choice ? ([a[@"choices"] containsObject:ans.uppercaseString] ? ans.uppercaseString : nil) : yes_no(ans);
    NSString *field = a[@"field"] ? (box_field(k, a[@"field"]) ?: @"not known") : nil;
    NSMutableDictionary *value = [@{ @"tester": v ?: [NSNull null] } mutableCopy];
    if (field) value[[NSString stringWithFormat:@"the box's %@", a[@"field"]]] = field;
    row_part(k, s, @"answer", v ? ANS : SKP, value, nil, v ? nil : @"no answer");
}

/* A switch flipped and back while the driver logs what the box sends that it doesn't know (args: ask, pattern)
   (guided.phonocd). */
static void step_box_flip(KitRun *k) {
    const KitStep *s = box_step(k);
    NSDictionary *a = kit_step_args(s);
    if (kit_leave_out(@"listening")) { row_part(k, s, @"flip", SKP, nil, nil, @"not run: left out with the loopback cable in (hwtest has its own step for it)"); return; }
    if (!box_new(k)) { row_part(k, s, @"flip", SKP, nil, nil, @"not run: the installed driver logs no unknown reports: it needs a newer one"); return; }
    double t0 = [k.be now];
    if (!row_ask(k, a[@"key"], a[@"ask"], KitAskDo)) { row_part(k, s, @"flip", SKP, nil, nil, @"not flipped"); return; }
    [k.be sleep:1.0];
    NSArray *lines = log_lines(k, t0, a[@"pattern"]);
    row_part(k, s, @"flip", ANS, @{ @"unknown_to_the_driver": lines }, nil, lines.count ? nil : @"the box sent nothing the driver doesn't know");
}

/* ---- Optional: special setups ---- */

/* On an Intel Mac, the row's question (args: ask), or the whole run answering it (args: whole_run); elsewhere skipped. */
static void step_box_intel(KitRun *k) {
    const KitStep *s = box_step(k);
    NSDictionary *a = kit_step_args(s);
    if (![[k.be macInfo][@"arch"] isEqual:@"Intel"]) { row_part(k, s, @"intel", SKP, nil, nil, @"not run: not an Intel Mac"); return; }
    if ([a[@"whole_run"] boolValue]) { row_part(k, s, @"intel", ANS, @{ @"intel": @YES }, nil, @"this run is on an Intel Mac: the steps above answer it"); return; }
    NSString *ans = yes_no(row_ask(k, a[@"key"], a[@"ask"], KitAskYesNo));
    row_part(k, s, @"intel", ans ? ANS : SKP, @{ @"tester": ans ?: [NSNull null] }, nil, ans ? nil : @"no answer");
}

/* The cable moved to the other USB socket, where the box is on its second one, and the tone again there (args: socket,
   the socket to move to; move {en, es}; tone, the tone row's args) (special.usb_a). */
static void step_box_socket(KitRun *k) {
    const KitStep *s = box_step(k);
    NSDictionary *a = kit_step_args(s);
    NSString *port = box_field(k, @"USB Port");
    if (kit_leave_out(@"listening")) { row_part(k, s, @"socket", SKP, nil, nil, @"not run: the loopback cable is in, so its tone can't be heard"); return; }
    if ([port isEqual:a[@"socket"]]) { row_part(k, s, @"socket", ANS, @{ @"port": port }, nil, @"already on that socket (see guided.socket and guided.tone)"); return; }
    if (!port || !box_new(k)) { row_part(k, s, @"socket", SKP, nil, nil, @"not run: the box's port isn't known, or the driver is older than the stream steps need"); return; }
    __weak KitRun *w = k;
    if (![k waitFor:a[@"key"] en:kit_fill(k.model, 0, 1, a[@"move"][@"en"], NO) es:kit_fill(k.model, 0, 1, a[@"move"][@"es"], YES)
              until:^BOOL { return [box_field(w, @"USB Port") isEqual:a[@"socket"]]; } timeout:KIT_WAIT_PERSON]) {
        row_part(k, s, @"socket", SKP, nil, nil, @"not moved");
        return;
    }
    k.config[@"usb_port"] = a[@"socket"];
    row_part(k, s, @"socket", ANS, @{ @"port": a[@"socket"] }, nil, nil);
    tone_step(k, [a[@"key"] stringByAppendingString:@".tone"], a[@"tone"]);
}

/* A DJ changeover with a second Mac on the box's other USB socket, in Serato DJ Pro 2.5.5 on both (args: ready, steps,
   back): each question y or n, x skipping the rest; a no to a question the rest needs ends the step as skipped, its
   needs_yes saying why; the driver's log meanwhile into the results (special.changeover). */
static void step_box_changeover(KitRun *k) {
    const KitStep *s = box_step(k);
    NSDictionary *a = kit_step_args(s);
    if (kit_leave_out(@"listening")) { row_part(k, s, @"changeover", SKP, nil, nil, @"not run: it needs the box on a mixer, and a second Mac"); return; }
    NSString *port = box_field(k, @"USB Port");
    NSDictionary *sock = a[@"sockets"][port ?: @""] ?: a[@"sockets"][@"?"];
    if (![row_ask(k, @"special.changeover.ready", a[@"ready"], KitAskYesNo) isEqual:@"y"]) {
        row_part(k, s, @"changeover", SKP, nil, nil, @"not ready, or skipped");
        return;
    }
    double t0 = [k.be now];
    NSMutableDictionary *said = [NSMutableDictionary dictionary];
    NSMutableArray *order = [NSMutableArray array];
    NSString *stop = nil, *no = nil;   /* the question it stopped at, and what a no there means */
    for (NSDictionary *q in a[@"steps"]) {
        /* A question that depends on an earlier answer (its when: {key: answer}). */
        NSDictionary *when = q[@"when"];
        if (when && ![said[when.allKeys.firstObject] isEqual:when.allValues.firstObject]) continue;
        NSString *key = [@"special.changeover." stringByAppendingString:q[@"id"]];
        NSString *en = kit_subst(q[@"en"], @{ @"other": sock[@"other_en"] ?: @"", @"this": sock[@"this_en"] ?: @"" });
        NSString *es = kit_subst(q[@"es"], @{ @"other": sock[@"other_es"] ?: @"", @"this": sock[@"this_es"] ?: @"" });
        NSString *ans = yes_no([k ask:key en:kit_fill(k.model, 0, 1, en, NO) es:kit_fill(k.model, 0, 1, es, YES) kind:KitAskYesNo]);
        if (!ans) { stop = q[@"id"]; break; }
        said[q[@"id"]] = ans;
        [order addObject:[NSString stringWithFormat:@"%@: %@", q[@"id"], ans]];
        if (q[@"needs_yes"] && [ans isEqual:@"no"]) { stop = q[@"id"]; no = q[@"needs_yes"]; break; }
    }
    NSString *back = nil;
    if (!stop) {
        __weak KitRun *w = k;
        NSString *en = kit_subst(a[@"back"][@"en"], @{ @"this": sock[@"this_en"] ?: @"" }), *es = kit_subst(a[@"back"][@"es"], @{ @"this": sock[@"this_es"] ?: @"" });
        if (![k waitFor:@"special.changeover.back" en:kit_fill(k.model, 0, 1, en, NO) es:kit_fill(k.model, 0, 1, es, YES)
                  until:^BOOL { return [w usbProblem] == nil; } timeout:KIT_WAIT_PERSON])
            back = [NSString stringWithFormat:@"this Mac wasn't back on the box within %.0f s", KIT_WAIT_PERSON];
    }
    NSString *log = [k writeText:[k scrub:[k.be driverLogSince:t0]] name:@"captures/changeover-log.txt"];
    row_part(k, s, @"changeover", stop && (no || !order.count) ? SKP : ANS, @{ @"answers": said, @"order": order, @"stopped_at": stop ?: [NSNull null],
                                                                      @"back": stop ? @"not asked" : back ?: @"back on the box" }, @[ log ],
             no ?: stop ? [NSString stringWithFormat:@"skipped at %@", stop] : nil);
}
