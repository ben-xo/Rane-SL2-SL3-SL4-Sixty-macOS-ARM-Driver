// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * labels.m — the kit's prompts in the mixer's own words (docs/TEST-DESIGN.md, goal 5: a tester is told every
 * control by the text printed on the mixer). Each prompt is a template; each {placeholder} in it becomes a control as the panel data
 * gives it (tools/sim/simdata.json's panel, read through simdata.h): its printed label, quoted exactly and never
 * translated, with what tells it apart (its channel by place and label, the section it is in, what is printed beside
 * an unlabelled one). So a correction to a label is one edit in the data, and kittest checks every quoted label a
 * prompt shows is in it.
 *
 * Placeholders (ch is the channel the step is about, 1 = the leftmost; chN names channel N):
 *   {ch}                   the channel: its place, and its labels ("the leftmost channel (labelled 'PGM 1' under its fader)")
 *   {ch.<control>}         one of its controls: {ch.fader}, {ch.source}, {ch.level}, {ch.eq_low}, {ch.cue}, ...
 *   {ch.label}             its label alone, quoted: 'DECK 3'
 *   {ch.place}             its place alone: "the leftmost channel"
 *   {ch.source.usb}        the position of its selector that plays its own USB playback pair (pair ch) to this Mac
 *   {ch.source.usb_other}  the position that plays the same pair to the computer on the mixer's other USB port
 *   {ch.source.analogue}   the positions that pick an analogue input: 'PH / CD 1' or 'PH / CD 2'
 *   {ch.source.positions}  every position, as printed
 *   {each.source.usb}      every channel in turn, with {chN.source} on {chN.source.usb}
 *   {unconfirmed}          every control the model's drawings don't show the label of, each "(labelled '...'?)"
 *   {<control>}            a control that isn't a channel's: {xfader}, {main.level}, {phones.level}, {fx.usb_insert}, ...
 *   {q:<control>}          a control's label alone, quoted, where the sentence already says whose it is: {q:ch.eq_low}
 *   {proc.<step>}          what the step asks on this model (the panel's procedures), itself a template
 *   {?<id>|<text>}         text, itself a template, only on a model that has the control or procedure id ({?ch.reverse|...}:
 *                          the step's channel's)
 * "<USB> X" in a label is Rane's printed USB symbol with X: "the button marked with the USB symbol and 'INSERT'".
 * A label no drawing shows ("?") comes as the manual's own name, asked: "... (labelled 'PHONES'?)".
 */
#import "kit.h"
#include "simdata.h"

static const char *uid_of(const KitModelName *m) { return sixty_model_for_pid(m->pid)->uid; }
static int nch_of(const KitModelName *m) { return sixty_model_for_pid(m->pid)->nch_out == 8 ? 2 : 4; }

/* ---- Words ---- */

/* A kind of control, with its article: "the knob", "el mando". */
static NSString *kind_noun(const char *kind, BOOL es) {
    static const struct { const char *kind, *en, *es; } k[] = {
        { "fader", "the fader", "el fader" }, { "crossfader", "the crossfader", "el crossfader" },
        { "knob", "the knob", "el mando" }, { "selector", "the selector", "el selector" },
        { "switch", "the switch", "el interruptor" }, { "button", "the button", "el botón" },
        { "slider", "the slider", "el deslizador" }, { "joystick", "the joystick", "el joystick" },
        { "meter", "the meter", "el medidor" }, { "display", "the display", "la pantalla" },
        { "jack", "the jack", "el conector" }, { "jacks", "the jacks", "los conectores" },
        { "heading", "the heading", "el título" },
    };
    for (size_t i = 0; i < sizeof k / sizeof k[0]; i++) if (!strcmp(k[i].kind, kind)) return @(es ? k[i].es : k[i].en);
    return @(kind);
}
static NSString *rel_word(const char *rel, BOOL es) {
    if (!strcmp(rel, "under")) return es ? @"bajo" : @"under";
    if (!strcmp(rel, "beside")) return es ? @"junto a" : @"beside";
    return es ? @"sobre" : @"above";
}

/* The places, from the left. */
NSString *kit_place(const KitModelName *m, int ch, BOOL es) {
    if (nch_of(m) == 2) return es ? (ch == 1 ? @"el canal de la izquierda" : @"el canal de la derecha")
                                  : (ch == 1 ? @"the left channel" : @"the right channel");
    NSArray *en = @[ @"the leftmost channel", @"the second channel from the left", @"the third channel from the left", @"the rightmost channel" ];
    NSArray *sp = @[ @"el canal de más a la izquierda", @"el segundo canal por la izquierda", @"el tercer canal por la izquierda", @"el canal de más a la derecha" ];
    return (es ? sp : en)[MAX(1, MIN(ch, 4)) - 1];
}

/* A label as printed, quoted: 'DECK 1'; with the USB symbol, "the USB symbol and '1'". */
static NSString *quoted(const char *label, BOOL es) {
    if (!strncmp(label, "<USB> ", 6)) return [NSString stringWithFormat:es ? @"el símbolo USB y '%s'" : @"the USB symbol and '%s'", label + 6];
    return [NSString stringWithFormat:@"'%s'", label];
}
/* A position of a selector or switch: "'PH/CD 3'", "the position marked with the USB symbol and '3A'". */
static NSString *position(const char *pos, BOOL es) {
    if (!strncmp(pos, "<USB> ", 6))
        return [NSString stringWithFormat:es ? @"la posición marcada con el símbolo USB y '%s'" : @"the position marked with the USB symbol and '%s'", pos + 6];
    return [NSString stringWithFormat:@"'%s'", pos];
}
/* A position in a list of them: "'PH/CD 3'", "the USB symbol with '3A'". */
static NSString *position_short(const char *pos, BOOL es) {
    if (!strncmp(pos, "<USB> ", 6)) return [NSString stringWithFormat:es ? @"el símbolo USB con '%s'" : @"the USB symbol with '%s'", pos + 6];
    return [NSString stringWithFormat:@"'%s'", pos];
}
/* "a, b and c" / "a, b y c"; or with "or". */
static NSString *join(NSArray<NSString *> *items, BOOL es, BOOL orList) {
    if (items.count < 2) return items.firstObject ?: @"";
    NSString *last = [NSString stringWithFormat:@" %@ ", orList ? (es ? @"o" : @"or") : (es ? @"y" : @"and")];
    return [[[items subarrayWithRange:NSMakeRange(0, items.count - 1)] componentsJoinedByString:@", "] stringByAppendingFormat:@"%@%@", last, items.lastObject];
}
static NSArray<NSString *> *split(const char *s) {
    return s[0] ? [@(s) componentsSeparatedByString:@"|"] : @[];
}

/* ---- The data ---- */

static const SimdataLabel *label_of(const KitModelName *m, NSString *id) { return panel_label(uid_of(m), id.UTF8String); }

BOOL kit_has_control(const KitModelName *m, NSString *id) {
    const SimdataLabel *l = label_of(m, id);
    return l && l->label;
}

/* The channel: its place and its labels. */
static NSString *channel(const KitModelName *m, int ch, BOOL es) {
    const SimdataLabel *name = label_of(m, [NSString stringWithFormat:@"channel%d.name", ch]);
    const SimdataLabel *fader = label_of(m, [NSString stringWithFormat:@"channel%d.fader", ch]);
    const char *n = name && name->label ? name->label : "", *f = fader && fader->label ? fader->label : "";
    NSString *rel = fader ? rel_word(fader->rel[0] ? fader->rel : "above", es) : @"";
    NSString *what;
    if (f[0] && n[0] && strcmp(f, n))
        what = [NSString stringWithFormat:es ? @"con la etiqueta '%s' %@ su fader y '%s' arriba" : @"labelled '%s' %@ its fader, '%s' at its top", f, rel, n];
    else if (f[0] && !n[0]) what = [NSString stringWithFormat:es ? @"con la etiqueta '%s' %@ su fader" : @"labelled '%s' %@ its fader", f, rel];
    else if (f[0] || n[0]) what = [NSString stringWithFormat:es ? @"con la etiqueta '%s'" : @"labelled '%s'", f[0] ? f : n];
    else return kit_place(m, ch, es);
    return [NSString stringWithFormat:@"%@ (%@)", kit_place(m, ch, es), what];
}
/* The channel's label alone, the one a tester reads first (its fader's, else its heading's), quoted. */
static NSString *channel_label(const KitModelName *m, int ch) {
    const SimdataLabel *fader = label_of(m, [NSString stringWithFormat:@"channel%d.fader", ch]);
    const SimdataLabel *name = label_of(m, [NSString stringWithFormat:@"channel%d.name", ch]);
    const char *l = fader && fader->label && fader->label[0] ? fader->label : name && name->label ? name->label : "";
    return l[0] ? [NSString stringWithFormat:@"'%s'", l] : kit_place(m, ch, NO);
}

/* A label, or what is printed beside it, that already names its channel ("CUE / DECK 1", "PGM 1 SOURCE", the fader
   "DECK 3", REVERSE beside "DECK 1 CONTOUR") needs only its place. */
static BOOL names_channel(const KitModelName *m, int ch, const SimdataLabel *c) {
    for (NSString *part in @[ @"name", @"fader" ]) {
        const SimdataLabel *l = label_of(m, [NSString stringWithFormat:@"channel%d.%@", ch, part]);
        if (l && l->label && strlen(l->label) > 1 && (strstr(c->label, l->label) || strstr(c->by, l->label))) return YES;
    }
    return NO;
}

/* One control, by what is printed for it: "the knob labelled 'LOW' of the leftmost channel (...)", "the fader under
   'CUE / DECK 1'", "the button marked with the USB symbol and 'INSERT' in 'FLEX FX'". nil if the model has none. */
static NSString *control(const KitModelName *m, NSString *id, int ch, BOOL es) {
    const SimdataLabel *l = label_of(m, id);
    if (!l || !l->label) return nil;
    NSString *noun = kind_noun(l->kind, es), *of = nil;
    if (ch) of = [NSString stringWithFormat:es ? @" de %@" : @" of %@", channel(m, ch, es)];
    /* No drawing shows it: the manual's own name, asked. */
    if (!strcmp(l->label, "?"))
        return [NSString stringWithFormat:es ? @"%s (¿con la etiqueta '%s'?)" : @"%s (labelled '%s'?)", es ? l->desc_es : l->desc_en, l->guess];
    NSMutableString *s;
    if (!l->label[0]) {
        /* Nothing printed on it: what is printed beside it, or where it is. */
        if (l->by[0]) s = [NSMutableString stringWithFormat:@"%@ %@ %@", noun, rel_word(l->rel, es), quoted(l->by, es)];
        else if (!strcmp(l->kind, "crossfader")) s = [NSMutableString stringWithFormat:es ? @"%@ (abajo en el centro" : @"%@ (at the bottom, in the centre", noun];
        else if (!strcmp(l->kind, "selector")) s = [NSMutableString stringWithFormat:es ? @"%@ de arriba%@" : @"%@ at the top%@", noun, of ?: @""];
        else s = [NSMutableString stringWithFormat:@"%@%@", noun, of ?: @""];
        if (!strcmp(l->kind, "crossfader")) {
            NSMutableArray *ends = [NSMutableArray array];
            for (NSString *p in split(l->positions)) [ends addObject:position(p.UTF8String, es)];
            if (ends.count) [s appendFormat:es ? @", con los extremos %@" : @", its ends marked %@", join(ends, es, NO)];
            [s appendString:@")"];
        }
        if (l->section[0]) [s appendFormat:es ? @" en %@" : @" in %@", quoted(l->section, es)];
        return s;
    }
    /* Its label, then what tells it apart: the row or section it is in, what is beside it, its channel. */
    if (!strncmp(l->label, "<USB> ", 6)) s = [NSMutableString stringWithFormat:es ? @"%@ marcado con %@" : @"%@ marked with %@", noun, quoted(l->label, es)];
    else s = [NSMutableString stringWithFormat:es ? @"%@ con la etiqueta '%s'" : @"%@ labelled '%s'", noun, l->label];
    if (l->under[0]) [s appendFormat:es ? @" bajo %@" : @" under %@", quoted(l->under, es)];
    if (l->by[0]) [s appendFormat:@" %@ %@", rel_word(l->rel, es), quoted(l->by, es)];
    if (l->section[0]) {
        if (!strncmp(l->section, "<USB> ", 6)) [s appendFormat:es ? @" en la sección con %@" : @" in the section headed by %@", quoted(l->section, es)];
        else [s appendFormat:es ? @" en %@" : @" in %@", quoted(l->section, es)];
    }
    /* Not on the top panel, where a tester looks first. */
    BOOL front = !strcmp(l->at, "front");
    if (front) [s appendString:es ? @" en el frente" : @" on the front"];
    if (ch) {
        if (front || names_channel(m, ch, l)) [s appendFormat:es ? @" (del %@)" : @" (for %@)", [kit_place(m, ch, es) substringFromIndex:es ? 3 : 0]];
        else [s appendString:of];
    }
    return s;
}

/* The position of channel ch's selector that plays USB playback pair `pair` to this Mac (port 1 = A, 2 = B, 0 = not
   known: both, by the jack). */
static NSString *usb_position(const KitModelName *m, int ch, int pair, int port, BOOL es) {
    const SimdataLabel *l = label_of(m, [NSString stringWithFormat:@"channel%d.source", ch]);
    if (!l || !l->label) return nil;
    NSString *any = nil, *a = nil, *b = nil;
    for (NSString *u in split(l->usb)) {
        /* "<position>=<pair>:<port>" */
        NSRange eq = [u rangeOfString:@"=" options:NSBackwardsSearch], colon = [u rangeOfString:@":" options:NSBackwardsSearch];
        if (eq.location == NSNotFound || colon.location == NSNotFound) continue;
        NSString *pos = [u substringToIndex:eq.location];
        int p = [u substringWithRange:NSMakeRange(eq.location + 1, colon.location - eq.location - 1)].intValue;
        NSString *portLetter = [u substringFromIndex:colon.location + 1];
        if (p != pair) continue;
        if (!portLetter.length) any = pos;
        else if ([portLetter isEqual:@"A"]) a = pos;
        else b = pos;
    }
    if (any) return position(any.UTF8String, es);
    if (port == 1 && a) return position(a.UTF8String, es);
    if (port == 2 && b) return position(b.UTF8String, es);
    if (!a || !b) return nil;
    const SimdataLabel *ja = label_of(m, @"rear.usb_a"), *jb = label_of(m, @"rear.usb_b");
    return [NSString stringWithFormat:es ? @"%@ si este Mac está en el conector '%s', o %@ si está en '%s'"
                                         : @"%@ if this Mac is on the jack '%s', or %@ if it is on '%s'",
            position(a.UTF8String, es), ja ? ja->label : "A", position(b.UTF8String, es), jb ? jb->label : "B"];
}

/* ---- Templates ---- */

static NSString *fill(const KitModelName *m, int port, int ch, NSString *t, BOOL es, int depth);

/* One placeholder's text, or nil if the model has no such control. */
static NSString *expand(const KitModelName *m, int port, int ch, NSString *ph, BOOL es, int depth) {
    /* {chN...}: channel N; {ch...}: the step's channel. */
    int c = 0;
    NSString *rest = nil;
    if ([ph hasPrefix:@"ch"] && (ph.length == 2 || [ph characterAtIndex:2] == '.' || isdigit([ph characterAtIndex:2]))) {
        NSScanner *sc = [NSScanner scannerWithString:[ph substringFromIndex:2]];
        int n = 0;
        c = [sc scanInt:&n] ? n : ch;
        rest = [[ph substringFromIndex:2] substringFromIndex:sc.scanLocation];
        if ([rest hasPrefix:@"."]) rest = [rest substringFromIndex:1];
        if (c < 1 || c > nch_of(m)) return nil;
        if (!rest.length) return channel(m, c, es);
        if ([rest isEqual:@"label"]) return channel_label(m, c);
        if ([rest isEqual:@"place"]) return kit_place(m, c, es);
        if ([rest isEqual:@"source.usb"]) return usb_position(m, c, c, port, es);
        if ([rest isEqual:@"source.usb_other"]) return usb_position(m, c, c, port ? 3 - port : 0, es);
        if ([rest isEqual:@"source.analogue"] || [rest isEqual:@"source.positions"]) {
            const SimdataLabel *l = label_of(m, [NSString stringWithFormat:@"channel%d.source", c]);
            if (!l || !l->label) return nil;
            NSMutableArray *ps = [NSMutableArray array];
            for (NSString *p in split([rest isEqual:@"source.analogue"] ? l->analogue : l->positions)) [ps addObject:position_short(p.UTF8String, es)];
            return join(ps, es, [rest isEqual:@"source.analogue"]);
        }
        return control(m, [NSString stringWithFormat:@"channel%d.%@", c, rest], c, es);
    }
    if ([ph hasPrefix:@"q:"]) {
        /* {q:ch.x}, {q:chN.x}, {q:x}: the label alone. */
        NSString *id = [ph substringFromIndex:2];
        if ([id hasPrefix:@"ch."]) id = [NSString stringWithFormat:@"channel%d.%@", ch, [id substringFromIndex:3]];
        else if ([id hasPrefix:@"ch"] && id.length > 2 && isdigit([id characterAtIndex:2])) id = [@"channel" stringByAppendingString:[id substringFromIndex:2]];
        if ([id isEqual:@"fx.usb_insert"] && port == 2 && kit_has_control(m, @"fx.usb_insert_b")) id = @"fx.usb_insert_b";
        const SimdataLabel *l = label_of(m, id);
        return l && l->label && l->label[0] && strcmp(l->label, "?") ? quoted(l->label, es) : nil;
    }
    if ([ph isEqual:@"unconfirmed"]) {
        NSMutableArray *each = [NSMutableArray array];
        for (NSDictionary *u in kit_unconfirmed(m)) [each addObject:control(m, u[@"id"], 0, es)];
        return each.count ? join(each, es, NO) : nil;
    }
    if ([ph isEqual:@"each.source.usb"]) {
        NSMutableArray *each = [NSMutableArray array];
        for (int n = 1; n <= nch_of(m); n++)
            [each addObject:[NSString stringWithFormat:es ? @"%@ en %@" : @"%@ on %@", control(m, [NSString stringWithFormat:@"channel%d.source", n], n, es),
                             usb_position(m, n, n, port, es)]];
        return [each componentsJoinedByString:@"; "];
    }
    if ([ph hasPrefix:@"proc."]) {
        const SimdataProcedure *p = panel_procedure(uid_of(m), [ph substringFromIndex:5].UTF8String);
        if (!p || !p->en || depth > 2) return nil;
        return fill(m, port, ch, @(es ? p->es : p->en), es, depth + 1);
    }
    /* The FlexFX insert of the port this Mac is on, where each port has its own (the Sixty-Four's A and B INSERT). */
    if ([ph isEqual:@"fx.usb_insert"] && port == 2 && kit_has_control(m, @"fx.usb_insert_b")) ph = @"fx.usb_insert_b";
    return control(m, ph, 0, es);
}

static NSString *fill(const KitModelName *m, int port, int ch, NSString *t, BOOL es, int depth) {
    NSMutableString *out = [NSMutableString string];
    NSUInteger i = 0;
    while (i < t.length) {
        NSRange open = [t rangeOfString:@"{" options:0 range:NSMakeRange(i, t.length - i)];
        if (open.location == NSNotFound) { [out appendString:[t substringFromIndex:i]]; break; }
        /* Its matching close: a {?...} holds placeholders of its own. */
        NSUInteger close = open.location + 1;
        for (int nest = 1; close < t.length; close++) {
            unichar c = [t characterAtIndex:close];
            if (c == '{') nest++;
            if (c == '}' && --nest == 0) break;
        }
        if (close >= t.length) { [out appendString:[t substringFromIndex:i]]; break; }
        [out appendString:[t substringWithRange:NSMakeRange(i, open.location - i)]];
        NSString *ph = [t substringWithRange:NSMakeRange(open.location + 1, close - open.location - 1)];
        if ([ph hasPrefix:@"?"]) {
            /* {?id|text}: text, filled, if the model has the control or procedure id; else nothing. */
            NSRange bar = [ph rangeOfString:@"|"];
            NSString *id = bar.location == NSNotFound ? @"" : [ph substringWithRange:NSMakeRange(1, bar.location - 1)];
            if ([id hasPrefix:@"ch."]) id = [NSString stringWithFormat:@"channel%d.%@", ch, [id substringFromIndex:3]];
            const SimdataProcedure *p = [id hasPrefix:@"proc."] ? panel_procedure(uid_of(m), [id substringFromIndex:5].UTF8String) : NULL;
            BOOL has = p ? p->en != NULL : kit_has_control(m, id);
            if (has) [out appendString:fill(m, port, ch, [ph substringFromIndex:bar.location + 1], es, depth + 1)];
        } else {
            /* A placeholder the model has no control for stays visible, so kittest's check of every prompt finds it. */
            [out appendString:expand(m, port, ch, ph, es, depth) ?: [NSString stringWithFormat:@"{%@: none on the %s}", ph, m->title]];
        }
        i = close + 1;
    }
    /* Spanish contracts "de el" and "a el": "del canal de la izquierda". */
    if (depth == 0 && es) {
        [out replaceOccurrencesOfString:@" de el " withString:@" del " options:0 range:NSMakeRange(0, out.length)];
        [out replaceOccurrencesOfString:@" a el " withString:@" al " options:0 range:NSMakeRange(0, out.length)];
    }
    /* A sentence starts with a capital: "The fader labelled ..." */
    if (depth == 0 && out.length && islower([out characterAtIndex:0]))
        [out replaceCharactersInRange:NSMakeRange(0, 1) withString:[[out substringToIndex:1] uppercaseString]];
    return out;
}

/* A box whose table has its panel's labels (the SL boxes): {id}, the control as its table words it; {q:id}, its label
   alone, quoted. A placeholder its table hasn't stays visible, as fill leaves one. */
static NSString *fill_box(const KitModelName *m, NSString *t, BOOL es) {
    NSMutableString *out = [NSMutableString string];
    NSScanner *sc = [NSScanner scannerWithString:t];
    sc.charactersToBeSkipped = nil;
    while (!sc.isAtEnd) {
        NSString *run = nil, *ph = nil;
        if ([sc scanUpToString:@"{" intoString:&run]) [out appendString:run];
        if (sc.isAtEnd) break;
        sc.scanLocation++;
        if (![sc scanUpToString:@"}" intoString:&ph] || sc.isAtEnd) { [out appendFormat:@"{%@", ph ?: @""]; break; }
        sc.scanLocation++;
        BOOL q = [ph hasPrefix:@"q:"];
        NSString *id = q ? [ph substringFromIndex:2] : ph, *text = nil;
        for (size_t i = 0; i < m->box->nPanel && !text; i++) {
            const KitPanelLabel *l = &m->box->panelLabels[i];
            if ([id isEqual:@(l->id)]) text = q ? quoted(l->label, es) : @(es ? l->es : l->en);
        }
        [out appendString:text ?: [NSString stringWithFormat:@"{%@: none on the %s}", ph, m->title]];
    }
    if (out.length && islower([out characterAtIndex:0]))
        [out replaceCharactersInRange:NSMakeRange(0, 1) withString:[[out substringToIndex:1] uppercaseString]];
    return out;
}

NSString *kit_fill(const KitModelName *m, int port, int ch, NSString *tmpl, BOOL es) {
    /* m is never NULL: every caller has the run's model, or one from the table. */
    if (m->box->panelLabels) return fill_box(m, tmpl, es);
    return fill(m, port, ch, tmpl, es, 0);
}

NSArray<NSDictionary *> *kit_unconfirmed(const KitModelName *m) {
    NSMutableArray *out = [NSMutableArray array];
    const char *uid = uid_of(m);
    for (int i = 0; i < SIMDATA_NPANEL; i++) {
        const SimdataLabel *l = &kSimdataPanel[i];
        if (strcmp(l->model, uid) || !l->label || strcmp(l->label, "?")) continue;
        [out addObject:@{ @"id": @(l->id), @"ids": @(l->ids), @"guess": @(l->guess), @"tag": @(l->tag), @"source": @(l->src) }];
    }
    return out;
}

NSString *kit_none(const KitModelName *m, NSString *procedure) {
    const SimdataProcedure *p = panel_procedure(uid_of(m), procedure.UTF8String);
    if (!p || p->en) return nil;
    return [NSString stringWithFormat:@"%s (%s)", p->none_en, p->src];
}
