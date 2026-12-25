// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! What the setup looks like: frame, tabs, previews, dialogs.

const std = @import("std");
const bars = @import("bars.zig");
const case = @import("case.zig");
const classic = @import("classic.zig");
const config = @import("config.zig");
const cycle = @import("cycle.zig");
const demo = @import("demo.zig");
const draw = @import("draw.zig");
const facts = @import("facts.zig");
const lang = @import("lang.zig");
const lines = @import("lines.zig");
const report = @import("report.zig");
const runner = @import("runner.zig");
const setup = @import("setup.zig");
const stream = @import("stream.zig");
const sysinfo = @import("sysinfo.zig");
const text = @import("text.zig");
const theme = @import("theme.zig");
const Config = config.Config;
const Error = text.Error;
const Item = setup.Item;
const Rgb = text.Rgb;
const Setup = setup.Setup;
const Target = setup.Target;
const Text = lang.Text;
const Theme = config.Theme;
const fmt = text.fmt;
const reset = text.reset;
const shade = text.shade;
const bold = "\x1b[1m";

/// How long the farewell stays.
pub const farewell = 3.0;
const x0 = 3;

/// Between the frame lines `top` and `bottom`, `w` cells from column `x0` on.
const Area = struct { top: usize, bottom: usize, w: usize };

/// Colored text; without a color it is already styled.
const Bit = struct { ?Rgb, []const u8 };

pub fn all(s: *Setup, cols: usize, rows: usize) Error!void {
    if (s.resting()) return rest(s, cols, rows);
    if (s.cheer) |since| return cheer(s, cols, rows, since);
    if (cols < 60 or rows < 18) {
        const list = try text.wrap(ar(s), t(s, "yayx Setup Utility needs at least 60 × 18 cells. Esc quits.", "yayx Setup Utility braucht mindestens 60 × 18 Zeichen. Esc beendet."), cols);
        for (list, (rows -| list.len) / 2 + 1..) |l, y| try s.screen.put(y, 1, try clip(s, try paint(s, &.{.{ s.c.accent, l }}), cols));
        return;
    }
    const div = divider(cols);
    const area: Area = .{ .top = 3, .bottom = rows - 1, .w = div - 4 };
    try head(s, cols);
    try frame(s, cols, div, area);
    if (s.paper) |*p| {
        s.endStage();
        try paperPage(s, area, p);
    } else switch (s.tab) {
        .themes => try themesPage(s, area),
        .cycle => try cyclePage(s, area),
        .features => try featuresPage(s, area),
        .info => try infoPage(s, area),
        .finish => try finishPage(s, area),
    }
    if (s.tab != .features and s.tab != .themes) s.endStage();
    if (div < cols) try sideColumn(s, cols, div, area);
    try foot(s, cols, rows, div < cols);
    if (s.dialog) |d| try dialog(s, cols, rows, d);
}

fn divider(cols: usize) usize {
    return if (cols >= 90) cols * 68 / 100 else cols;
}

// -- small helpers --------------------------------------------------------------

fn ar(s: *Setup) std.mem.Allocator {
    return s.tmp.allocator();
}

fn t(s: *const Setup, en: []const u8, de: []const u8) []const u8 {
    return if (s.language() == .en) en else de;
}

fn say(s: *const Setup, w: Text) []const u8 {
    return w.in(s.language());
}

fn onOff(s: *const Setup, on: bool) []const u8 {
    return if (on) t(s, "on", "an") else t(s, "off", "aus");
}

fn paint(s: *Setup, bits: []const Bit) Error![]const u8 {
    var out: text.Buf = .empty;
    for (bits) |b| {
        if (b[0]) |c| try out.print(ar(s), "{f}", .{c});
        try out.appendSlice(ar(s), b[1]);
    }
    return out.items;
}

fn number(s: *Setup, n: usize) Error![]const u8 {
    return fmt(ar(s), "{d}", .{n});
}

fn padded(s: *Setup, line: []const u8, w: usize) Error![]const u8 {
    return text.pad(ar(s), line, w);
}

fn gap(s: *Setup, n: usize) Error![]const u8 {
    return text.spaces(ar(s), n);
}

fn rule(s: *Setup, n: usize) Error![]const u8 {
    return text.repeat(ar(s), "─", n);
}

fn clip(s: *Setup, line: []const u8, w: usize) Error![]const u8 {
    var b: text.Buf = .empty;
    try text.clip(&b, ar(s), line, w);
    return b.items;
}

fn hit(s: *Setup, y: usize, from: usize, w: usize, target: Target) Error!void {
    try s.hits.append(s.gpa, .{ .y = y, .from = from, .to = from + w -| 1, .target = target });
}

/// Puts a line into the area; what does not fit is cut, and images arrive anyway.
fn put(s: *Setup, r: Area, y: usize, line: []const u8) Error!void {
    const inside = y > r.top and y < r.bottom;
    try s.screen.put(if (inside) y else 0, x0, try clip(s, line, if (inside) r.w else 0));
}

fn label(s: *const Setup) Rgb {
    return shade(s.c.accent, 0.85);
}

/// Text that is there, but not where the cursor is.
fn calm(s: *const Setup) Rgb {
    return text.lerp(s.c.text_dim, s.c.text, 0.62);
}

/// An entry of a list, `on` where the cursor is.
fn entry(s: *Setup, line: []const u8, on: bool) Error![]const u8 {
    return paint(s, if (on) &.{ .{ null, bold }, .{ Rgb.white, line }, .{ null, reset } } else &.{.{ calm(s), line }});
}

/// The margin before an entry: a bar for the cursor, amber for what is not saved yet.
fn margin(s: *Setup, r: Area, y: usize, on: bool, unsaved: bool) Error!void {
    if (y <= r.top or y >= r.bottom or !(on or unsaved)) return;
    try s.screen.put(y, x0 - 1, try paint(s, &.{.{ if (unsaved) s.c.time else s.c.signal, if (on) "▎" else "·" }}));
}

fn changed(s: *const Setup, f: setup.Field) bool {
    return setup.differs(s.pend, s.saved, f);
}

/// A point of light where something is chosen.
fn radio(s: *Setup, on: bool, live: bool) Error![]const u8 {
    return paint(s, &.{.{ if (!on) s.c.bridge else if (live) s.c.signal else s.c.text_dim, if (on) " • " else " · " }});
}

/// A light on a track of three cells. It takes a moment to the other side.
fn slider(s: *Setup, f: setup.Field, on: bool, live: bool) Error![]const u8 {
    const under_way = if (s.flipped) |x| x.field == f and s.now - x.at < 0.12 else false;
    const hot = if (live) s.c.signal else s.c.text_dim;
    const track = if (on or under_way) shade(hot, 0.5) else s.c.rail;
    const at: usize = if (under_way) 1 else if (on) 2 else 0;
    const dot: Bit = .{ if (on or under_way) hot else s.c.faint(), "•" };
    return paint(s, switch (at) {
        0 => &.{ dot, .{ track, "──" } },
        1 => &.{ .{ track, "─" }, dot, .{ track, "─" } },
        else => &.{ .{ track, "──" }, dot },
    });
}

fn section(s: *Setup, r: Area, y: usize, name: []const u8, value: []const u8) Error!void {
    if (value.len == 0) return put(s, r, y, try paint(s, &.{.{ label(s), name }}));
    try put(s, r, y, try paint(s, &.{
        .{ label(s), name },  .{ null, try gap(s, r.w -| text.width(name) -| text.width(value) -| 2) },
        .{ s.c.bridge, "[" }, .{ s.c.signal, value },
        .{ s.c.bridge, "]" },
    }));
}

/// A name and a line of light running out of it.
fn preview(s: *Setup, r: Area, y: usize, name: []const u8) Error!void {
    const n = r.w -| text.width(name) -| 1;
    var out: text.Buf = .empty;
    const run = @min(n, 24);
    for (0..run) |i| try out.appendSlice(ar(s), try paint(s, &.{.{ text.lerp(shade(s.c.accent, 0.6), s.c.rail, text.flt(i) / text.flt(run)), "─" }}));
    try put(s, r, y, try paint(s, &.{ .{ label(s), name }, .{ null, " " }, .{ null, out.items }, .{ s.c.rail, try rule(s, n - run) } }));
}

/// "name                 value"
fn pair(s: *Setup, name: []const u8, value: []const u8, hue: Rgb) Error![]const u8 {
    return paint(s, &.{ .{ calm(s), try padded(s, name, 21) }, .{ hue, value } });
}

fn themeName(s: *const Setup, th: Theme) []const u8 {
    return if (th == .random) t(s, "random", "Zufall") else th.keyName();
}

/// Everything a drawing of theme `th` needs, for a window of `cols` cells.
fn ctx(s: *Setup, th: Theme, cols: usize) draw.Ctx {
    const k = s.kits.getPtr(th);
    k.greek = s.pend.greek_names;
    k.ticks = s.frame;
    return .{ .a = ar(s), .c = s.c, .l = s.language(), .greek = s.pend.greek_names, .px = s.px, .cols = cols, .rows = 40, .forms = &s.forms, .k = k };
}

fn bar(s: *Setup, th: Theme, cells: usize, pct: usize, key: []const u8) Error![]const u8 {
    const x = ctx(s, th, cells + 20);
    return if (th == .mohawk_ii) (try draw.bar(x, cells, pct, s.frame))[1..] else bars.bar(x.a, x.k, cells, pct, key);
}

/// Runs for 78 % of six seconds, then rests at the end.
fn percent(s: *const Setup, k: usize) usize {
    const period = setup.fps * 6;
    const run = period * 78 / 100;
    const at = (s.frame + k * 11) % period;
    return if (at >= run) 100 else at * 100 / run;
}

fn phase(x: draw.Ctx, p: lines.Phase, words_: []const u8) Error![]const u8 {
    return if (x.k.theme == .mohawk_ii) draw.phaseLine(x, p, words_, .{}) else classic.phaseLine(x, p, words_);
}

const bodies = struct {
    const sync: [2]Text = .{ .{ .en = "Synchronizing package databases...", .de = "Paketdatenbanken werden synchronisiert …" }, .{ .en = "Databases...", .de = "Datenbanken …" } };
    const upgrade: [2]Text = .{ .{ .en = "Starting full system upgrade...", .de = "Vollständige Systemaktualisierung wird gestartet …" }, .{ .en = "System upgrade...", .de = "Aktualisierung …" } };
    const fetch: Text = .{ .en = "Retrieving packages...", .de = "Pakete werden empfangen …" };
    const install: Text = .{ .en = "Processing package changes...", .de = "Paketänderungen werden verarbeitet …" };
    const hooks: Text = .{ .en = "Running post-transaction hooks...", .de = "Post-transaction-Hooks werden gestartet …" };
    const warning: Text = .{ .en = "warning: pacman.conf.pacnew", .de = "Warnung: pacman.conf.pacnew" };
};

// -- frame ------------------------------------------------------------------------

const tab_names = std.EnumArray(setup.Tab, Text).init(.{
    .themes = .{ .en = "Themes", .de = "Themes" },
    .cycle = .{ .en = "Cycle", .de = "Zyklus" },
    .features = .{ .en = "Features", .de = "Funktionen" },
    .info = .{ .en = "Info", .de = "Info" },
    .finish = .{ .en = "Save & Exit", .de = "Speichern & Beenden" },
});

/// Every language is written in itself, so that one always finds the way back.
fn languageName(s: *const Setup, v: lang.Setting) []const u8 {
    const en = v.resolve(s.sys) == .en;
    if (v == .auto) return if (en) "Auto · English" else "Auto · Deutsch";
    return if (en) "English" else "Deutsch";
}

fn head(s: *Setup, cols: usize) Error!void {
    const title = "yayx Setup Utility";
    try s.screen.put(1, (cols - title.len) / 2 + 1, try paint(s, &.{ .{ s.c.accent, "yayx" }, .{ calm(s), " Setup Utility" } }));
    const name = if (s.voice) |v| languageName(s, if (v == .en) .en else .de) else languageName(s, s.pend.language);
    try s.screen.put(1, x0, try paint(s, &.{ .{ s.c.accent, "F2 " }, .{ s.c.text_dim, name } }));
    try hit(s, 1, x0, 3 + text.width(name), .{ .key = .f2 });
    if (s.dirty()) {
        const tag = t(s, "• unsaved", "• ungespeichert");
        try s.screen.put(1, cols - text.width(tag) - 1, try paint(s, &.{.{ s.c.time, tag }}));
    }
    var x: usize = x0;
    for (std.enums.values(setup.Tab)) |tab| {
        const tab_name = say(s, tab_names.get(tab));
        const w = text.width(tab_name) + 2;
        const on = tab == s.tab;
        try s.screen.put(2, x + 1, if (on) try entry(s, tab_name, true) else try paint(s, &.{.{ shade(s.c.accent, 0.62), tab_name }}));
        try hit(s, 2, x, w, .{ .tab = tab });
        if (on) follow(s, text.flt(x) + text.flt(w) / 2, text.flt(w) / 2);
        x += w + @intFromBool(cols >= 64);
    }
}

/// The light under the tabs glides to the open one.
fn follow(s: *Setup, center_: f64, half: f64) void {
    const l = s.light orelse [2]f64{ center_, half };
    const k = 1 - @exp(-s.dt * 16);
    s.light = .{ l[0] + (center_ - l[0]) * k, l[1] + (half - l[1]) * k };
}

fn frame(s: *Setup, cols: usize, div: usize, r: Area) Error!void {
    const side = div < cols;
    const light = s.light.?;
    // when it opens, the line grows out of the light
    const reach = (s.now - s.t0) / 0.4 * text.flt(cols);
    var top: text.Buf = .empty;
    for (1..cols + 1) |x| {
        const off = @abs(text.flt(x) + 0.5 - light[0]);
        const near = 1 - (off - light[1] + 1) / 3; // 1 below the name, fading beside it
        const hue = if (near >= 1) text.lerp(s.c.text, s.c.accent, @min(1, off / light[1])) else text.lerp(s.c.rail, s.c.accent, @max(0, near));
        const cell = if (x == 1) "╭" else if (x == cols) "╮" else if (side and x == div) "┬" else "─";
        try top.appendSlice(ar(s), try paint(s, &.{.{ hue, if (off > reach) " " else cell }}));
    }
    try s.screen.put(r.top, 1, top.items);
    const left = try rule(s, div - 2);
    try s.screen.put(r.bottom, 1, try paint(s, &.{ .{ s.c.rail, "╰" }, .{ null, left }, .{ null, if (side) "┴" else "" }, .{ null, if (side) try rule(s, cols - div - 1) else "" }, .{ null, "╯" } }));
    const wall = try paint(s, &.{.{ s.c.rail, "│" }});
    for (r.top + 1..r.bottom) |y| {
        try s.screen.put(y, 1, wall);
        if (side) try s.screen.put(y, div, wall);
        try s.screen.put(y, cols, wall);
    }
}

const legend = [_]struct { Text, Text, ?setup.Key }{
    .{ .{ .en = "→←", .de = "→←" }, .{ .en = "Select tab", .de = "Reiter wählen" }, null },
    .{ .{ .en = "↑↓", .de = "↑↓" }, .{ .en = "Select entry", .de = "Eintrag wählen" }, null },
    .{ .{ .en = "Enter", .de = "Enter" }, .{ .en = "Choose", .de = "Auswählen" }, null },
    .{ .{ .en = "Bksp", .de = "Rück" }, .{ .en = "Undo entry", .de = "Eintrag zurücksetzen" }, .back },
    .{ .{ .en = "F2", .de = "F2" }, .{ .en = "Language", .de = "Sprache" }, .f2 },
    .{ .{ .en = "F5", .de = "F5" }, .{ .en = "Full demo", .de = "Volle Demo" }, .f5 },
    .{ .{ .en = "F9", .de = "F9" }, .{ .en = "Defaults", .de = "Standardwerte" }, .f9 },
    .{ .{ .en = "F10", .de = "F10" }, .{ .en = "Save & Exit", .de = "Speichern & Beenden" }, .f10 },
    .{ .{ .en = "Esc", .de = "Esc" }, .{ .en = "Quit", .de = "Beenden" }, .esc },
};

fn sideColumn(s: *Setup, cols: usize, div: usize, r: Area) Error!void {
    const x = div + 2;
    const top = r.bottom - legend.len;
    try s.screen.put(top - 1, div, try paint(s, &.{ .{ s.c.rail, "├" }, .{ null, try rule(s, cols - div - 1) }, .{ null, "┤" } }));
    for (legend, top..) |l, y| {
        const what = say(s, l[1]);
        const idle = if (l[2]) |k| k == .back and !s.undoable() else false; // nothing to take back
        try s.screen.put(y, x, try paint(s, &.{ .{ if (idle) s.c.bridge else s.c.accent, try padded(s, say(s, l[0]), 6) }, .{ if (idle) s.c.bridge else calm(s), what } }));
        if (l[2]) |k| try hit(s, y, x, 6 + text.width(what), .{ .key = k });
    }
    var y = r.top + 1;
    for (try help(s), 0..) |part, i| {
        const list: []const []const u8 = if (part.len == 0) &.{""} else try text.wrap(ar(s), part, cols - div - 5);
        for (list) |line| {
            if (y >= top - 1) return;
            try s.screen.put(y, x, try paint(s, &.{.{ if (i == 0) s.c.text else s.c.text_dim, line }}));
            y += 1;
        }
    }
}

fn foot(s: *Setup, cols: usize, rows: usize, side: bool) Error!void {
    if (s.now < s.said_until) return center(s, cols, rows, try paint(s, &.{
        .{ if (s.said == .failed) s.c.time else s.c.ok, "• " },
        .{ s.c.text, switch (s.said) {
            .saved => t(s, "Saved. The next yay runs with ", "Gespeichert. Das nächste yay läuft mit "),
            .failed => t(s, "Could not be saved. Is the configuration writable?", "Ließ sich nicht speichern. Ist die Konfiguration beschreibbar?"),
            .defaults => t(s, "Defaults loaded. F10 saves them.", "Standardwerte geladen. F10 speichert sie."),
        } },
        .{ s.c.accent, if (s.said == .saved) themeName(s, s.saved.theme) else "" },
    }));
    try center(s, cols, rows, try paint(s, &.{.{ s.c.faint(), if (side)
        "yayx " ++ runner.version ++ " · © 2026 Mausmann · ARKHE"
    else
        t(s, "F5 Demo · F9 Defaults · F10 Save · Esc Quit", "F5 Demo · F9 Standard · F10 Speichern · Esc Ende") }}));
}

fn center(s: *Setup, cols: usize, y: usize, line: []const u8) Error!void {
    try s.screen.put(y, (cols -| text.width(line)) / 2 + 1, try clip(s, line, cols));
}

/// Nobody there: a faint sign that keeps moving, everything else stays dark.
fn rest(s: *Setup, cols: usize, rows: usize) Error!void {
    s.endStage();
    const h = std.hash.Wyhash.hash(text.idx(s.now / 20), "yayx");
    try s.screen.put(1 + h % rows, 1 + (h >> 32) % cols, try paint(s, &.{.{ shade(s.c.accent, 0.4), "Λ" }}));
}

// -- themes -----------------------------------------------------------------------

fn themesPage(s: *Setup, r: Area) Error!void {
    try section(s, r, r.top + 1, t(s, "Update theme", "Update-Theme"), themeName(s, s.pend.theme));
    const top = r.top + 3;
    const n = Theme.all.len;
    const room = @min(n, r.bottom - 4 - top);
    const cur = s.cursor.get(.themes);
    s.scroll = @min(@max(@min(s.scroll, cur), (cur + 1) -| room), n - room);
    const cells = @max(10, r.w -| 27);
    for (Theme.all[s.scroll..][0..room], s.scroll.., top..) |th, k, y| {
        const chosen = th == s.pend.theme;
        try margin(s, r, y, k == cur, chosen and changed(s, .theme));
        try put(s, r, y, try paint(s, &.{
            .{ null, try radio(s, chosen, true) },                                  .{ null, try entry(s, try padded(s, themeName(s, th), 14), k == cur) }, .{ null, " " },
            .{ null, try bar(s, s.shown(th), cells, percent(s, k), th.keyName()) },
        }));
        try hit(s, y, x0, r.w, .{ .theme = k });
    }
    const edge = x0 + r.w - 1;
    if (s.scroll > 0) try s.screen.put(top, edge, try paint(s, &.{.{ s.c.text_dim, "↑" }}));
    if (s.scroll + room < n) try s.screen.put(top + room - 1, edge, try paint(s, &.{.{ s.c.text_dim, "↓" }}));
    const below = top + room + 1;
    try preview(s, r, below, t(s, "Preview", "Vorschau"));
    const marked = Theme.all[cur];
    if (r.bottom - below > 7) return stage(s, r, below + 1, r.bottom - below - 1, .all, marked);
    s.endStage();
    const x = ctx(s, s.shown(marked), r.w + 1);
    try put(s, r, below + 1, try headFit(s, x, .SYNC, bodies.sync, r.w));
    try put(s, r, below + 2, try headFit(s, x, .UPGRADE, bodies.upgrade, r.w));
}

/// The longer text if it fits.
fn headFit(s: *Setup, x: draw.Ctx, p: lines.Phase, body: [2]Text, w: usize) Error![]const u8 {
    const long = try phase(x, p, say(s, body[0]));
    if (text.width(long) <= w) return long;
    try s.screen.put(0, 1, long); // images already counted as sent
    return phase(x, p, say(s, body[1]));
}

fn aboutTheme(th: Theme) Text {
    return switch (th) {
        .mohawk_ii => .{
            .en = "One run, one drawing: downloads as mountains of light, the installation forges the Λ blade, colors from ICHOR",
            .de = "Ein Lauf, eine Zeichnung: Downloads als Lichtgebirge, die Installation schmiedet die Λ-Klinge, Farben aus ICHOR",
        },
        .mohawk => .{ .en = "Filigree light needle in pink and cyan, a hairline with afterglow", .de = "Filigrane Lichtnadel in Pink und Cyan, eine Haarlinie mit Nachglühen" },
        .arcade => .{ .en = "Arcade: a pixel yak eats your packages. Segfault, Race, Leak and Deadlock get in its way until it finds the coffee. Combo +200 to +3200", .de = "Arcade: Ein Pixel-Yak frisst deine Pakete. Segfault, Race, Leak und Deadlock stehen im Weg, bis er den Kaffee findet. Combo +200 bis +3200" },
        .railgun => .{ .en = "Plasma cannon, animated projectile head, lock-on reticle & detonation", .de = "Plasma-Kanone, animierter Projektil-Kopf, Lock-On-Reticle & Detonation" },
        .katana => .{ .en = "Neon katana blade slices a data crystal with an icy gleam", .de = "Neon-Katana-Klinge zerteilt Daten-Kristall mit Eis-Glanz" },
        .boss_hp => .{ .en = "Boss skull + melting HP bar with hit sparks & a crown on SLAIN", .de = "Boss-Schädel + schmelzende HP-Leiste mit Treffer-Funken & Krone bei SLAIN" },
        .matrix => .{ .en = "Neural chip + katakana data stream in glowing waves towards the cyberbrain core", .de = "Neural-Chip + Katakana-Datenstrom in leuchtenden Wellen zum Cyberbrain-Core" },
        .synchro => .{ .en = "Two waves find each other: orange chaos → green sync, Mincho warning panels", .de = "Zwei Wellen finden zueinander: Orange-Chaos → grüner Gleichlauf, Mincho-Warnpanels" },
        .thermoptik => .{ .en = "Invisible bar, only refraction + sensor eye; the cloak breaks at 85 %", .de = "Unsichtbarer Balken, nur Lichtbrechung + Sensor-Auge; ab 85 % bricht die Tarnung" },
        .konsens => .{ .en = "Three Fates at the thread of life: Clotho spins, Lachesis measures, Atropos cuts; they reject errors", .de = "Drei Moiren am Lebensfaden: Klotho spinnt, Lachesis misst, Atropos schneidet; Fehler lehnen sie ab" },
        .nachleuchten => .{ .en = "Red tail-light trail with afterglow, speed lines, film grain & sparking brakes", .de = "Rote Rücklicht-Spur mit Nachglühen, Speedlines, Filmkorn & Funken-Bremsung" },
        .random => .{ .en = "Every update rolls one of the themes: the lucky bag for the undecided", .de = "Jedes Update würfelt eines der Themes neu: die Wundertüte für Unentschlossene" },
    };
}

fn series(th: Theme) Text {
    return switch (th) {
        .mohawk_ii => .{ .en = "ARKHE", .de = "ARKHE" },
        .random => .{ .en = "Random", .de = "Zufall" },
        .mohawk, .synchro, .thermoptik, .konsens, .nachleuchten => .{ .en = "Anime series", .de = "Anime-Reihe" },
        else => .{ .en = "Classic series", .de = "Klassische Reihe" },
    };
}

// -- cycle ------------------------------------------------------------------------

fn cyclePage(s: *Setup, r: Area) Error!void {
    const framing = say(s, fieldName(.cycles));
    const on = s.pend.cycles;
    const x = ctx(s, s.shown(s.pend.theme), r.w + 1);
    try section(s, r, r.top + 1, framing, "");
    const y = r.top + 3;
    try margin(s, r, y, true, changed(s, .cycles));
    try put(s, r, y, try paint(s, &.{ .{ null, try slider(s, .cycles, on, true) }, .{ null, " " }, .{ null, try entry(s, try padded(s, framing, 19), true) }, .{ if (on) s.c.signal else s.c.text_dim, onOff(s, on) } }));
    try hit(s, y, x0, r.w, .cycle);
    for ([_][2][]const u8{
        .{ t(s, "Next cycle", "Nächster Zyklus"), try cycle.name(x, s.next_cycle) },
        .{ t(s, "Applies to", "Gilt für"), t(s, "Update · Install · Remove · Search", "Update · Installation · Entfernen · Suche") },
    }, y + 1..) |p, row| try put(s, r, row, try paint(s, &.{ .{ null, "    " }, .{ calm(s), try padded(s, p[0], 19) }, .{ s.c.text_dim, p[1] } }));
    try preview(s, r, y + 4, t(s, "Preview", "Vorschau"));
    if (!on) return put(s, r, y + 6, try paint(s, &.{.{ s.c.text_dim, t(s, "Off: updates run without title card, divider and forecast.", "Aus: Updates laufen ohne Titelkarte, Phasen-Trenner und Prognose.") }}));
    const card = (try cycle.cardFor(ar(s), &.{"-Syu"})).?;
    var it = std.mem.splitSequence(u8, try cycle.title(x, card, s.next_cycle, "yay -Syu", null, true), "\r\n");
    _ = it.next(); // starts with an empty line
    var at = y + 5;
    while (it.next()) |line| : (at += 1) try put(s, r, at, line);
}

// -- features ---------------------------------------------------------------------

const Words = struct { name: Text, short: Text = .{ .en = "", .de = "" }, help: Text };
const words = std.EnumArray(Item, Words).init(.{
    .quiet = .{ .name = .{ .en = "Quiet", .de = "Still" }, .help = .{ .en = "headers and bars only", .de = "nur Kopfzeilen und Balken" } },
    .standard = .{ .name = .{ .en = "Standard", .de = "Standard" }, .help = .{ .en = "the theme's own picture, without cycles", .de = "das Bild des Themes, ohne Zyklus-Rahmen" } },
    .cinema = .{ .name = .{ .en = "Cinema", .de = "Kino" }, .help = .{ .en = "everything on, with cycle framing", .de = "alles an, mit Zyklus-Rahmen" } },
    .manifest = .{ .name = .{ .en = "Pre-upgrade manifest", .de = "Manifest vor dem „Ja“" }, .short = .{ .en = "Manifest", .de = "Manifest" }, .help = .{
        .en = "The package list before the confirmation becomes a manifest, grouped by kernel & boot, base system, graphics, Hyprland & desktop, libraries, applications and AUR. Major version jumps stand out, small ones stay muted. Reboot and re-login hints appear before you say yes.",
        .de = "Die Paketliste vor der Bestätigung wird zum Manifest, gruppiert nach Kernel & Boot, Systembasis, Grafik, Hyprland & Desktop, Bibliotheken, Anwendungen und AUR. Große Versionssprünge fallen auf, kleine bleiben gedämpft. Neustart- und Anmelde-Hinweise kommen schon vor dem „Ja“.",
    } },
    .download_graph = .{ .name = .{ .en = "Download graph", .de = "Download-Gesamtbild" }, .short = .{ .en = "Download", .de = "Download" }, .help = .{
        .en = "One overall picture instead of separate bars: throughput as a fine curve, total progress with time left, running downloads as hairlines. The curve stays with a summary at the end.",
        .de = "Statt einzelner Balken ein Gesamtbild: Durchsatz als feiner Verlauf, Gesamtfortschritt mit Restzeit, die laufenden Downloads als Haarlinien. Am Ende bleibt der Verlauf mit Bilanz stehen.",
    } },
    .install_mosaic = .{ .name = .{ .en = "Installation mosaic", .de = "Installations-Mosaik" }, .short = .{ .en = "Mosaic", .de = "Mosaik" }, .help = .{
        .en = "Each package is a dot in the grid. It lights up while being processed and glows on. In the theme mohawk-ii the packages forge the Λ blade instead. Messages such as .pacnew appear above as usual.",
        .de = "Jedes Paket ist ein Punkt im Raster. Er leuchtet beim Verarbeiten auf und glüht nach. Im Theme mohawk-ii schmieden die Pakete stattdessen die Λ-Klinge. Meldungen wie .pacnew erscheinen wie gewohnt darüber.",
    } },
    .hook_stage = .{ .name = .{ .en = "Hook stage", .de = "Hook-Bühne" }, .short = .{ .en = "Hooks", .de = "Hooks" }, .help = .{
        .en = "Every hook with icon and status. Small scenes for the initramfs build (progress estimated from earlier runs in pacman.log), the Secure Boot seal, snapper snapshots and DKMS modules.",
        .de = "Jeder Hook mit Symbol und Status. Kleine Szenen für den initramfs-Bau (Fortschritt geschätzt aus früheren Läufen im pacman.log), das Secure-Boot-Siegel, snapper-Schnappschüsse und DKMS-Module.",
    } },
    .report = .{ .name = .{ .en = "End-of-run report", .de = "Lagebericht am Ende" }, .short = .{ .en = "Report", .de = "Lagebericht" }, .help = .{
        .en = "yay's side notes (not in the AUR, no maintainer, flagged out of date, newer locally) are collected at the end in the REPORT table, plus unneeded packages, pending .pacnew files and a full AUR cache. A memory marks new findings and strikes out resolved ones once, AGE shows how long a finding has been known. If nothing happened, a single line remains (full table: yayx --report). The table never runs anything itself.",
        .de = "yays Randnotizen (nicht im AUR, ohne Betreuer, als veraltet markiert, lokal neuer) stehen am Ende geordnet in der Tafel REPORT, dazu überflüssige Pakete, offene .pacnew-Dateien und ein voller AUR-Cache. Ein Gedächtnis markiert Neues und streicht Erledigtes einmal durch, AGE zeigt, seit wann ein Befund besteht. Ist nichts passiert, bleibt eine Zeile (volle Tafel: yayx --lage). Die Tafel führt nie selbst etwas aus.",
    } },
    .table = .{ .name = .{ .en = "Table", .de = "Tafel" }, .help = .{
        .en = "Only on changes (default): the full table appears when a finding is new or has been resolved. Otherwise only the quiet line is shown at the end. Always full: the whole table after every update, even without changes. The full table is available any time with yayx --report.",
        .de = "Nur bei Änderungen (Vorgabe): Die volle Tafel kommt, wenn ein Befund neu ist oder sich erledigt hat. Sonst steht am Ende nur die ruhige Zeile. Immer voll: Nach jedem Update die ganze Tafel, auch ohne Änderungen. Die volle Tafel gibt es jederzeit mit yayx --lage.",
    } },
    .icons = .{ .name = .{ .en = "Pantheon icons", .de = "Göttersymbole" }, .help = .{
        .en = "Small drawings from Greek mythology in front of the phases: herald's staff, hearth fire, anvil. Athena's owl sits at the report: awake when there are new findings, dozing otherwise.",
        .de = "Kleine Zeichnungen aus der griechischen Mythologie vor den Phasen: Heroldsstab, Herdfeuer, Amboss. Die Eule der Athene sitzt am Lagebericht: wach bei neuen Befunden, sonst döst sie.",
    } },
    .greek = .{ .name = .{ .en = "Greek names", .de = "Griechische Namen" }, .help = .{
        .en = "Greek deity names behind phases and tables (INSTALL ΕΣΤΙΑ, HOOKS ΤΑΛΩΣ, REPORT ΑΡΓΟΣ, CASE ΜΙΝΩΣ) and in the cycle framing.",
        .de = "Griechische Götternamen hinter Phasen und Tafeln (INSTALL ΕΣΤΙΑ, HOOKS ΤΑΛΩΣ, REPORT ΑΡΓΟΣ, CASE ΜΙΝΩΣ) sowie im Zyklus-Rahmen.",
    } },
});

const switches = [_]Item{ .manifest, .download_graph, .install_mosaic, .hook_stage, .report };

fn iconName(i: config.Icons) Text {
    return switch (i) {
        .off => .{ .en = "off", .de = "aus" },
        .owl => .{ .en = "owl", .de = "Eule" },
        .small => .{ .en = "small", .de = "klein" },
        .large => .{ .en = "large", .de = "groß" },
    };
}

fn fieldName(f: setup.Field) Text {
    return switch (f) {
        .language => .{ .en = "Language", .de = "Sprache" },
        .theme => .{ .en = "Update theme", .de = "Update-Theme" },
        .cycles => .{ .en = "Cycle framing", .de = "Zyklus-Rahmen" },
        .manifest => words.get(.manifest).name,
        .download_graph => words.get(.download_graph).name,
        .install_mosaic => words.get(.install_mosaic).name,
        .hook_stage => words.get(.hook_stage).name,
        .report => words.get(.report).name,
        .report_always_full => .{ .en = "Report table", .de = "Tafel im Lagebericht" },
        .icons => words.get(.icons).name,
        .greek_names => words.get(.greek).name,
    };
}

fn fieldValue(s: *const Setup, c: Config, f: setup.Field) []const u8 {
    return switch (f) {
        .language => languageName(s, c.language),
        .theme => themeName(s, c.theme),
        .icons => say(s, iconName(c.icons)),
        .report_always_full => if (c.report_always_full) t(s, "always full", "immer voll") else t(s, "only on changes", "nur bei Änderungen"),
        inline else => |v| onOff(s, @field(c, @tagName(v))),
    };
}

/// "Update theme          konsens → mohawk-ii", one line per setting.
fn differences(s: *Setup, from: Config, to: Config) Error![]const []const u8 {
    var out: draw.List = .empty;
    for (std.enums.values(setup.Field)) |f| if (setup.differs(from, to, f)) try out.append(ar(s), try paint(s, &.{
        .{ calm(s), try padded(s, say(s, fieldName(f)), 23) }, .{ s.c.text_dim, fieldValue(s, from, f) },
        .{ s.c.faint(), " → " },
        .{ s.c.time, fieldValue(s, to, f) },
    }));
    return out.items;
}

/// "Manifest, Hooks, Report (always full)"
fn summary(s: *Setup, cfg: Config) Error![]const u8 {
    var c = cfg;
    var out: text.Buf = .empty;
    for (switches) |i| if (i.flag(&c).?.*) {
        if (out.items.len > 0) try out.appendSlice(ar(s), ", ");
        try out.appendSlice(ar(s), say(s, words.get(i).short));
        if (i == .report and c.report_always_full) try out.appendSlice(ar(s), t(s, " (always full)", " (immer voll)"));
    };
    return if (out.items.len > 0) out.items else t(s, "none", "keine");
}

fn featuresPage(s: *Setup, r: Area) Error!void {
    const cur = s.item();
    const chosen = s.pend.profile();
    try section(s, r, r.top + 1, t(s, "Profile", "Profil"), if (chosen) |v| v.label(s.language()) else t(s, "Custom", "Eigene Auswahl"));
    var y = r.top + 2;
    for (std.enums.values(Item)) |i| {
        if (i == .manifest) {
            y += if (r.bottom - r.top > 14) 2 else 1; // no empty line in the smallest window
            try section(s, r, y, t(s, "Features", "Funktionen"), "");
        }
        y += 1;
        try hit(s, y, x0, r.w, .{ .item = i });
        try margin(s, r, y, i == cur, if (i.field()) |f| changed(s, f) else false);
        const name = say(s, words.get(i).name);
        if (i.profile()) |p| {
            try put(s, r, y, try paint(s, &.{ .{ null, try radio(s, chosen == p, true) }, .{ null, try entry(s, try padded(s, name, 12), i == cur) }, .{ s.c.text_dim, say(s, words.get(i).help) } }));
            continue;
        }
        const wide = try entry(s, try padded(s, name, 27), i == cur);
        switch (i) {
            .table => {
                const full = s.pend.report_always_full;
                try put(s, r, y, try paint(s, &.{
                    .{ s.c.rail, "  ╰ " },
                    .{ null, wide },
                    .{ null, try choice(s, t(s, "only on changes", "nur bei Änderungen"), !full, s.pend.report) },
                    .{ null, " " },
                    .{ null, try choice(s, t(s, "always full", "immer voll"), full, s.pend.report) },
                }));
            },
            .icons => try iconRow(s, r, y, wide),
            else => {
                const on = i.flag(&s.pend).?.*;
                const live = i != .greek or !theme.kanji(s.pend.theme);
                try put(s, r, y, try paint(s, &.{ .{ null, try slider(s, i.field().?, on, live) }, .{ null, " " }, .{ null, wide }, .{ if (on and live) s.c.signal else s.c.faint(), onOff(s, on) } }));
            },
        }
    }
    const at = y + @as(usize, if (r.bottom - y <= 11) 1 else 2);
    if (at + 1 >= r.bottom) return s.endStage();
    try preview(s, r, at, t(s, "Preview", "Vorschau"));
    var first = at + 1;
    const own = if (cur == .table or cur == .greek) null else cur.flag(&s.pend);
    if (own) |on| if (!on.*) {
        try put(s, r, first, try paint(s, &.{.{ s.c.text_dim, t(s, "Off. This is how it would look when on:", "Aus. So sähe es eingeschaltet aus:") }}));
        first += 1;
    };
    const scene: ?demo.Scene = switch (cur) {
        .manifest => .manifest,
        .download_graph => .download,
        .install_mosaic => .install,
        .hook_stage => .hooks,
        else => null,
    };
    if (scene) |which| return stage(s, r, first, r.bottom - first, which, s.pend.theme);
    s.endStage();
    const card = switch (cur) {
        .report, .table => try reportCard(s, r, cur == .table and !s.pend.report_always_full),
        .icons => try iconCard(s, r),
        .greek => try greekCard(s, r),
        else => try profileCard(s, cur),
    };
    for (card, first..) |line, row| try put(s, r, row, line);
}

/// " • name"
fn choice(s: *Setup, name: []const u8, on: bool, live: bool) Error![]const u8 {
    return paint(s, &.{ .{ null, try radio(s, on, live) }, .{ if (on and live) s.c.text else s.c.text_dim, name } });
}

/// Pantheon icons show in one theme only, and only where there are pictures.
fn iconsLive(s: *const Setup) bool {
    return s.sheet != null and (s.pend.theme == .mohawk or s.pend.theme == .random);
}

fn iconRow(s: *Setup, r: Area, y: usize, wide: []const u8) Error!void {
    const mode = s.pend.icons;
    const live = iconsLive(s);
    try put(s, r, y, try paint(s, &.{ .{ null, "    " }, .{ null, wide }, .{ null, if (r.w < 69) try choice(s, say(s, iconName(mode)), true, live) else "" } }));
    if (r.w < 69) return;
    var x: usize = x0 + 31;
    for (std.enums.values(config.Icons)) |m| {
        const line = try choice(s, say(s, iconName(m)), m == mode, live);
        try s.screen.put(y, x, line);
        try hit(s, y, x, text.width(line), .{ .icon = m });
        x += text.width(line) + 1;
    }
}

/// What theme `th` would show with the current choice.
fn worn(s: *const Setup, th: Theme) @FieldType(stream.Options, "features") {
    var c = s.pend;
    c.wear(th);
    return .{ .manifest = c.manifest, .download = c.download_graph, .forge = c.install_mosaic, .hooks = c.hook_stage };
}

/// A scene of the demo, played by the same code as a real run.
fn stage(s: *Setup, r: Area, y: usize, room: usize, which: demo.Scene, th: Theme) Error!void {
    const p = s.pend;
    const want: setup.Stage.For = .{ .which = which, .cols = r.w, .rows = room, .lang = s.language(), .theme = th, .greek = p.greek_names, .icons = p.icons };
    if (s.stage == null or !std.meta.eql(s.stage.?.as, want)) {
        s.endStage();
        s.stage = .{ .as = want, .scene = .init(s.gpa, s.px, which, .{
            .theme = s.shown(th),
            .roles = s.c,
            .palette = s.p,
            .sheet = s.sheet,
            .icons = p.icons,
            .lang = s.language(),
            .greek = p.greek_names,
            .features = if (which == .all) worn(s, s.shown(th)) else .{},
            .cols = r.w + 1,
            .rows = room + 3,
        }) };
    }
    const sc = &s.stage.?.scene;
    var up: text.Buf = .empty;
    if (th == .random and sc.over(s.now)) { // another one every time
        sc.o.theme = s.shown(.random);
        if (which == .all) sc.o.features = worn(s, sc.o.theme);
    }
    try sc.play(s.now, ar(s), &up);
    try s.screen.put(0, 1, up.items);
    const list = if (which == .manifest) sc.screen.lines.items[0..@min(room, sc.screen.lines.items.len)] else sc.screen.tail(room);
    for (list, y..) |l, row| try put(s, r, row, l.items);
}

fn profileCard(s: *Setup, i: Item) Error![]const []const u8 {
    var out: draw.List = .empty;
    var cfg = s.pend;
    cfg.applyProfile(i.profile().?);
    for ([_]setup.Field{ .manifest, .download_graph, .install_mosaic, .hook_stage, .report, .cycles }) |f| {
        const on = switch (f) {
            inline .manifest, .download_graph, .install_mosaic, .hook_stage, .report, .cycles => |v| @field(cfg, @tagName(v)),
            else => unreachable,
        };
        const new = setup.differs(cfg, s.pend, f);
        try out.append(ar(s), try paint(s, &.{
            .{ if (on) s.c.signal else s.c.bridge, if (on) " • " else " · " },
            .{ if (on) s.c.text else s.c.text_dim, try padded(s, say(s, fieldName(f)), 28) },
            .{ s.c.faint(), if (!new) "" else if (on) t(s, "comes on", "kommt dazu") else t(s, "goes off", "fällt weg") },
        }));
    }
    return out.items;
}

fn reportView(s: *Setup, th: Theme, w: usize, owl: ?*theme.Kit) report.View {
    return .{
        .a = ar(s),
        .c = s.kits.get(th).tones,
        .l = s.language(),
        .greek = s.pend.greek_names,
        .width = @max(40, w),
        .links = false,
        .today = sysinfo.today() orelse 0,
        .kanji = theme.kanji(th),
        .owl = owl,
    };
}

/// The kit of `mohawk` with the chosen icons.
fn iconKit(s: *Setup) Error!*theme.Kit {
    const k = try ar(s).create(theme.Kit);
    k.* = .init(ar(s), .mohawk, s.p, s.c, s.sheet, s.pend.greek_names, s.pend.icons);
    return k;
}

fn sampleReport(s: *Setup, th: Theme, w: usize, quiet: bool) Error![]const []const u8 {
    const owl = if (th == .mohawk) try iconKit(s) else null;
    return report.preview(reportView(s, th, w, owl), try report.sample(ar(s), s.language(), sysinfo.today() orelse 0), quiet);
}

fn reportCard(s: *Setup, r: Area, quiet: bool) Error![]const []const u8 {
    const list = try sampleReport(s, s.shown(s.pend.theme), r.w - 1, quiet);
    if (!quiet) return list;
    return std.mem.concat(ar(s), []const u8, &.{ &.{
        try paint(s, &.{.{ s.c.text_dim, t(s, "If nothing is new or resolved, only this line remains:", "Ist nichts neu oder erledigt, bleibt nur diese Zeile:") }}), "",
    }, list });
}

fn iconCard(s: *Setup, r: Area) Error![]const []const u8 {
    const a = ar(s);
    const dim = s.c.text_dim;
    if (s.sheet == null) return a.dupe([]const u8, &.{try paint(s, &.{.{ dim, t(s, "Icons are only available in Kitty.", "Symbole gibt es nur in Kitty.") }})});
    const mode = s.pend.icons;
    var out: draw.List = .empty;
    try out.append(a, try paint(s, &.{ .{ s.c.text, mode.label(s.language()) }, .{ dim, switch (mode) {
        .off => t(s, ": phases start with the needle.", ": Phasen beginnen mit der Nadel."),
        .owl => t(s, ": Athena's owl at the report.", ": die Eule der Athene am Lagebericht."),
        .small => t(s, ": icon within the line.", ": Symbol in der Zeile."),
        .large => t(s, ": icon across two lines.", ": Symbol über zwei Zeilen."),
    } } }));
    if (!iconsLive(s)) try note(s, &out, r, t(s, "Only visible in the mohawk theme.", "Nur im Theme mohawk zu sehen."));
    var x = ctx(s, .mohawk, r.w + 1);
    x.k = try iconKit(s);
    for ([_]struct { lines.Phase, Text }{ .{ .FETCH, bodies.fetch }, .{ .INSTALL, bodies.install }, .{ .WARN, bodies.warning } }) |p| {
        x.k.last = null;
        try split(a, &out, try classic.phaseLine(x, p[0], say(s, p[1])));
    }
    try out.appendSlice(a, try sampleReport(s, .mohawk, r.w - 1, true));
    return out.items;
}

/// Behind the last line if it fits, otherwise below.
fn note(s: *Setup, out: *draw.List, r: Area, what: []const u8) Error!void {
    const a = ar(s);
    const last = &out.items[out.items.len - 1];
    if (text.width(last.*) + 1 + text.width(what) <= r.w) {
        last.* = try paint(s, &.{ .{ null, last.* }, .{ null, " " }, .{ s.c.time, what } });
    } else try out.append(a, try paint(s, &.{.{ s.c.time, what }}));
}

fn split(a: std.mem.Allocator, out: *draw.List, s: []const u8) Error!void {
    var it = std.mem.splitSequence(u8, s, "\r\n");
    while (it.next()) |l| try out.append(a, l);
}

fn greekCard(s: *Setup, r: Area) Error![]const []const u8 {
    const a = ar(s);
    const th = s.shown(s.pend.theme);
    const kanji = theme.kanji(th);
    // the other themes name their phases without gods
    const speaks = th == .mohawk or th == .konsens or th == .mohawk_ii;
    const on = s.pend.greek_names;
    var out: draw.List = .empty;
    try out.append(a, try paint(s, &.{
        .{ s.c.text, if (on) t(s, "On", "An") else t(s, "Off", "Aus") },
        .{ s.c.text_dim, if (on) t(s, ": deity names on phases & tables.", ": Götternamen an Phasen & Tafeln.") else t(s, ": plain tags without Greek names.", ": schlichte Kürzel ohne griechische Namen.") },
    }));
    if (kanji) {
        try note(s, &out, r, t(s, "Kanji themes keep their Japanese characters.", "Kanji-Themes behalten ihre japanischen Zeichen."));
    } else if (!speaks) try note(s, &out, r, t(s, "Phases in mohawk/konsens; here on REPORT/CASE/hooks.", "Phasen in mohawk/konsens; hier an REPORT/CASE/Hooks."));
    var x = ctx(s, if (speaks) th else .mohawk, r.w + 1);
    const pictured = x.k.theme == .mohawk and (s.pend.icons == .small or s.pend.icons == .large);
    if (pictured) x.k = try iconKit(s);
    for ([_]struct { lines.Phase, Text }{ .{ .SYNC, bodies.sync[0] }, .{ .INSTALL, bodies.install }, .{ .HOOKS, bodies.hooks } }, 0..) |p, i| {
        if (i == 0 and pictured and s.pend.icons == .large) continue; // takes twice the room
        x.k.last = null;
        try split(a, &out, try phase(x, p[0], say(s, p[1])));
    }
    try out.appendSlice(a, try sampleReport(s, if (kanji) .mohawk else th, r.w - 1, true));
    return out.items;
}

// -- info -------------------------------------------------------------------------

fn infoPage(s: *Setup, r: Area) Error!void {
    if (s.known == null) if (s.app) |app| {
        s.known = try .gather(app, s.language());
    };
    const f: facts.Facts = s.known orelse .{ .arena = undefined };
    const unknown = t(s, "unknown", "unbekannt");
    const dim = s.c.text_dim;
    try section(s, r, r.top + 1, t(s, "This machine", "Diese Maschine"), "");
    var y = r.top + 3;
    if (f.pulse) |p| {
        const x = ctx(s, .mohawk_ii, r.w + 1);
        if (s.pulse == null) s.pulse = try s.known.?.arena.allocator().dupe(u8, try draw.pulseLine(x, &p.days, false));
        try put(s, r, y, try paint(s, &.{ .{ null, s.pulse.? }, .{ null, "  " }, .{ dim, try draw.lastUpdate(x, p) } }));
        s.pulse = withoutImages(s.pulse.?);
        y += 1;
    }
    if (f.machine.len > 0) {
        try put(s, r, y, try paint(s, &.{.{ s.c.faint(), f.machine }}));
        y += 1;
    }
    y += @intFromBool(r.bottom - r.top > 22);
    const cur: setup.Paper.Kind = @fromBackingInt(@intCast(s.cursor.get(.info)));
    for (std.enums.values(setup.Paper.Kind)) |k| {
        const value = switch (k) {
            .report => if (f.report) |st| try paint(s, &.{
                .{ if (st.check > 0) s.c.signal else s.c.ok, if (st.open == 0) t(s, "nothing open", "nichts offen") else try number(s, st.open) },
                .{ dim, if (st.open == 0) "" else t(s, " open", " offen") },
                .{ dim, if (st.check > 0) " · " else "" },
                .{ s.c.signal, if (st.check > 0) try number(s, st.check) else "" },
                .{ dim, if (st.check > 0) t(s, " to check", " prüfen") else "" },
                .{ s.c.faint(), if (st.as_of.len > 0) "  " else "" },
                .{ null, st.as_of },
            }) else try paint(s, &.{.{ dim, t(s, "none yet", "noch keiner") }}),
            .case => if (f.crashes_since > 0) try paint(s, &.{
                .{ if (f.crashes > 0) s.c.time else s.c.ok, if (f.crashes > 0) try number(s, f.crashes) else t(s, "no", "keine") },
                .{ dim, if (f.crashes == 1) t(s, " crash", " Absturz") else t(s, " crashes", " Abstürze") },
                .{ dim, t(s, " since ", " seit ") },
                .{ null, try day(s, f.crashes_since) },
            }) else try paint(s, &.{.{ dim, t(s, "nothing noted yet", "noch nichts notiert") }}),
        };
        const on = k == cur;
        try margin(s, r, y, on, false);
        try put(s, r, y, try paint(s, &.{ .{ null, try entry(s, try padded(s, say(s, paper_names.get(k)), 21), on) }, .{ null, value }, .{ s.c.faint(), if (on) t(s, "  Enter opens", "  Enter öffnet") else "" } }));
        try hit(s, y, x0, r.w, .{ .paper = @backingInt(k) });
        y += 1;
    }
    try put(s, r, y, try pair(s, t(s, "Fallback to yay", "Notlauf"), if (f.failures == 0) t(s, "never needed", "nie nötig gewesen") else try paint(s, &.{
        .{ s.c.time, try number(s, f.failures) },
        .{ dim, "× · ~/.local/state/yayx/error.log" },
    }), dim));
    y += 2;
    const pink = s.p.pink;
    const cyan = s.p.cyan;
    for ([_][2][]const u8{
        .{ "yayx", try paint(s, &.{ .{ null, runner.version }, .{ s.c.faint(), "  " }, .{ null, f.me } }) },
        .{ "yay", if (f.yay.len + f.alpm.len > 0) try paint(s, &.{ .{ null, "v" }, .{ null, f.yay }, .{ s.c.faint(), "  libalpm v" }, .{ null, f.alpm } }) else unknown },
        .{ "Terminal", if (f.terminal.len > 0) f.terminal else unknown },
        .{ t(s, "Kitty graphics", "Kitty-Grafik"), if (s.px != null) t(s, "active (Unicode placeholders)", "aktiv (Unicode-Platzhalter)") else t(s, "off (Unicode mode)", "aus (Unicode-Modus)") },
        .{ t(s, "Setup font", "Setup-Schrift"), if (f.plex) "IBM Plex Mono (--setup-window)" else t(s, "default font", "Standardschrift") },
        .{ t(s, "Configuration", "Konfiguration"), if (f.config.len > 0) f.config else unknown },
        .{ t(s, "Colors", "Farben"), try paint(s, &.{
            .{ s.c.accent, "■" },
            .{ s.c.signal, " ■" },
            .{ s.c.time, " ■" },
            .{ s.c.ok, " ■" },
            .{ s.c.info, " ■" },
            .{ dim, " mohawk-ii   " },
            .{ pink, "■ " },
            .{ cyan, "■" },
            .{ dim, " mohawk" },
        }) },
    }) |p| {
        try put(s, r, y, try pair(s, p[0], p[1], dim));
        y += 1;
    }
    y += 1;
    const v = s.saved;
    const set = [_][2][]const u8{
        .{ say(s, fieldName(.theme)), try paint(s, &.{ .{ s.c.accent, themeName(s, v.theme) }, .{ dim, " · " }, .{ null, say(s, fieldName(.cycles)) }, .{ null, " " }, .{ null, onOff(s, v.cycles) } }) },
        .{ say(s, words.get(.icons).name), try paint(s, &.{ .{ null, say(s, iconName(v.icons)) }, .{ null, " · " }, .{ null, say(s, words.get(.greek).name) }, .{ null, " " }, .{ null, onOff(s, v.greek_names) } }) },
        .{ t(s, "Features", "Funktionen"), try summary(s, v) },
        .{ say(s, fieldName(.language)), languageName(s, v.language) },
    };
    try section(s, r, y, t(s, "Saved", "Gespeichert"), "");
    for (set, y + 2..) |p, row| try put(s, r, row, try pair(s, p[0], p[1], dim));
}

fn withoutImages(line: []const u8) []const u8 {
    const at = std.mem.lastIndexOf(u8, line, "\x1b_") orelse return line;
    return line[at + text.escLen(line[at..]) ..];
}

/// "12/03" or "3.12."
fn day(s: *Setup, epoch: f64) Error![]const u8 {
    const d = sysinfo.localAt(@intFromFloat(epoch)) orelse return "";
    return if (s.language() == .en) fmt(ar(s), "{d:0>2}/{d:0>2}", .{ d.month, d.day }) else fmt(ar(s), "{d}.{d}.", .{ d.day, d.month });
}

const paper_names = std.EnumArray(setup.Paper.Kind, Text).init(.{
    .report = .{ .en = "Report", .de = "Lagebericht" },
    .case = .{ .en = "Case study", .de = "Akte" },
});

/// Gathers what the open paper shows. The case study asks the journal and takes a moment.
pub fn read(app: runner.App, s: *Setup, cols: usize) Error!void {
    const p = &s.paper.?;
    const a = p.arena.allocator();
    var v = reportView(s, s.shown(s.saved.theme), divider(cols) - 4, null);
    v.a = a;
    v.cols = v.width;
    p.lines = switch (p.kind) {
        .report => try report.fromMemory(v, .{ .io = app.io, .env = app.env }),
        .case => (try case.show(v, .{ .io = app.io, .env = app.env }, "", 14, 200)).lines,
    };
}

fn paperPage(s: *Setup, r: Area, p: *setup.Paper) Error!void {
    try preview(s, r, r.top + 1, say(s, paper_names.get(p.kind)));
    const list = p.lines orelse return put(s, r, r.top + 3, try paint(s, &.{.{ s.c.text_dim, t(s, "Reading …", "Wird gelesen …") }}));
    const room = r.bottom - r.top - 5;
    p.top = @min(p.top, list.len -| room);
    for (list[p.top..][0..@min(room, list.len - p.top)], r.top + 3..) |l, y| try put(s, r, y, l);
    const more = list.len -| (p.top + room);
    try put(s, r, r.bottom - 1, try paint(s, &.{ .{ s.c.faint(), t(s, "Esc closes", "Esc schließt") }, .{ null, if (more > 0) t(s, " · ↓ more lines: ", " · ↓ weitere Zeilen: ") else "" }, .{ null, if (more > 0) try number(s, more) else "" } }));
}

// -- save and exit ----------------------------------------------------------------

const actions = std.EnumArray(setup.Action, struct { name: Text, title: Text, ask: Text, help: Text }).init(.{
    .save_exit = .{
        .name = .{ .en = "Save changes and exit", .de = "Änderungen speichern und beenden" },
        .title = .{ .en = "Save & Exit", .de = "Speichern & Beenden" },
        .ask = .{ .en = "Save configuration and exit?", .de = "Konfiguration speichern und beenden?" },
        .help = .{ .en = "Saves theme, language, cycle framing and features and closes the setup.", .de = "Speichert Theme, Sprache, Zyklus-Rahmen und Funktionen und schließt das Setup." },
    },
    .discard_exit = .{
        .name = .{ .en = "Discard changes and exit", .de = "Änderungen verwerfen und beenden" },
        .title = .{ .en = "Quit", .de = "Beenden" },
        .ask = .{ .en = "Discard changes and exit?", .de = "Änderungen verwerfen und beenden?" },
        .help = .{ .en = "Closes the setup, the saved configuration stays as it was.", .de = "Schließt das Setup, die gespeicherte Konfiguration bleibt, wie sie war." },
    },
    .save = .{
        .name = .{ .en = "Save changes", .de = "Änderungen speichern" },
        .title = .{ .en = "Save", .de = "Speichern" },
        .ask = .{ .en = "Save configuration now?", .de = "Konfiguration jetzt speichern?" },
        .help = .{ .en = "Saves immediately, the setup stays open.", .de = "Speichert sofort, das Setup bleibt offen." },
    },
    .defaults = .{
        .name = .{ .en = "Load defaults", .de = "Standardwerte laden" },
        .title = .{ .en = "Defaults", .de = "Standardwerte" },
        .ask = .{ .en = "Load defaults?", .de = "Standardwerte laden?" },
        .help = .{
            .en = "Sets the selection to mohawk-ii with the Standard profile: everything on but the cycle framing. Pantheon icons small, Greek names off, language automatic. Nothing is saved until F10.",
            .de = "Setzt die Auswahl auf mohawk-ii mit dem Profil Standard: alles an bis auf den Zyklus-Rahmen. Göttersymbole klein, griechische Namen aus, Sprache automatisch. Gespeichert wird erst mit F10.",
        },
    },
});

fn finishPage(s: *Setup, r: Area) Error!void {
    try section(s, r, r.top + 1, say(s, tab_names.get(.finish)), "");
    var y = r.top + 3;
    for (std.enums.values(setup.Action)) |i| {
        try margin(s, r, y, i == s.action(), false);
        try put(s, r, y, try entry(s, say(s, actions.get(i).name), i == s.action()));
        try hit(s, y, x0, r.w, .{ .action = i });
        y += 1;
    }
    y += 1;
    const list = try differences(s, s.saved, s.pend);
    try preview(s, r, y, t(s, "Changes", "Änderungen"));
    if (list.len == 0) try put(s, r, y + 1, try paint(s, &.{.{ s.c.text_dim, t(s, "None. Everything is saved.", "Keine. Alles ist gespeichert.") }}));
    for (list, y + 1..) |l, row| try put(s, r, row, l);
}

fn dialog(s: *Setup, cols: usize, rows: usize, d: setup.Dialog) Error!void {
    const what = actions.get(d.action);
    const list = switch (d.action) {
        .defaults => try differences(s, s.pend, .{}),
        else => try differences(s, s.saved, s.pend),
    };
    const some = list[0..@min(list.len, rows - 10)];
    var w: usize = @max(44, text.width(say(s, what.ask)) + 8);
    for (some) |l| w = @min(cols, @max(w, text.width(l) + 8));
    const h = some.len + 6 + @as(usize, if (some.len > 0) 1 else 0);
    const x = (cols - w) / 2 + 1;
    const y = (rows - h) / 2 + 1;
    const edge = shade(s.c.accent, 0.62);
    const title = say(s, what.title);
    const run = w - 5 - text.width(title);
    if (x > 1) for (y..y + h) |row| try s.screen.put(row, x - 1, try gap(s, @min(w + 2, cols + 2 - x))); // air around it
    try s.screen.put(y, x, try paint(s, &.{ .{ edge, "╭─ " }, .{ s.c.accent, title }, .{ edge, " " }, .{ null, try rule(s, run) }, .{ null, "╮" } }));
    const wall = try paint(s, &.{ .{ edge, "│" }, .{ null, try gap(s, w - 2) }, .{ null, "│" } });
    for (y + 1..y + h - 1) |row| try s.screen.put(row, x, wall);
    try s.screen.put(y + 2, x + 3, try paint(s, &.{.{ s.c.text, say(s, what.ask) }}));
    for (some, y + 4..) |l, row| try s.screen.put(row, x + 3, try clip(s, l, w - 6));
    const buttons = [2][]const u8{ t(s, "Yes", "Ja"), t(s, "No", "Nein") };
    var at = x + (w - buttons[0].len - buttons[1].len - 12) / 2;
    for (buttons, [2]bool{ true, false }) |b, yes| {
        const on = d.yes == yes;
        const hue = if (on) s.c.signal else s.c.bridge;
        try s.screen.put(y + h - 2, at, try paint(s, &.{ .{ hue, "[ " }, .{ null, try entry(s, b, on) }, .{ hue, " ]" } }));
        try hit(s, y + h - 2, at, b.len + 4, .{ .answer = yes });
        at += b.len + 8;
    }
    try s.screen.put(y + h - 1, x, try paint(s, &.{ .{ edge, "╰" }, .{ null, try rule(s, w - 2) }, .{ null, "╯" } }));
}

fn cheer(s: *Setup, cols: usize, rows: usize, since: f64) Error!void {
    s.endStage();
    const th = s.shown(s.saved.theme);
    const done = @min(1, (s.now - since) / 1.2);
    const forged = th == .mohawk_ii and rows >= 14 and cols >= 30;
    const large = rows >= 20;
    const high: usize = if (!forged) 2 else if (large) 12 else 7;
    var y = (rows -| (high + 4)) / 2 + 1;
    if (forged) {
        const list = try draw.blade(ctx(s, .mohawk_ii, cols), large, 1 - (1 - done) * (1 - done), s.now, false);
        const x = (cols - @as(usize, if (large) 24 else 13)) / 2 + 1;
        for (list, y..) |l, row| try s.screen.put(row, x, l);
    } else try center(s, cols, y, try bar(s, th, std.math.clamp(cols -| 24, 10, 56), text.idx(done * 100), "setup"));
    y += high;
    try center(s, cols, y, try paint(s, &.{ .{ null, bold }, .{ s.c.text, t(s, "Configuration saved", "Konfiguration gespeichert") } }));
    try center(s, cols, y + 1, try paint(s, &.{ .{ s.c.accent, themeName(s, s.saved.theme) }, .{ s.c.text_dim, " · " }, .{ null, try summary(s, s.saved) } }));
    try center(s, cols, y + 3, try paint(s, &.{.{ s.c.faint(), t(s, "No reboot needed. The next yay runs with it.", "Kein Neustart nötig. Das nächste yay läuft damit.") }}));
}

// -- help -------------------------------------------------------------------------

fn help(s: *Setup) Error![]const []const u8 {
    const a = ar(s);
    var out: draw.List = .empty;
    const toggles = t(s, "Enter or click toggles it.", "Enter oder Klick schaltet um.");
    switch (s.tab) {
        .themes => {
            const th = Theme.all[s.cursor.get(.themes)];
            try out.appendSlice(a, &.{ say(s, aboutTheme(th)), "", say(s, series(th)) });
            if (th == s.saved.theme) {
                try out.append(a, t(s, "Is saved.", "Ist gespeichert."));
            } else if (th != s.pend.theme) try out.append(a, t(s, "Enter or click selects it.", "Enter oder Klick wählt es aus."));
            if (s.dirty()) try out.appendSlice(a, &.{ "", t(s, "F10 saves the selection.", "F10 speichert die Auswahl.") });
        },
        .cycle => try out.appendSlice(a, &.{
            t(s, "Every update becomes a cycle: title card with counter and system telemetry, phase divider (lead-in / engage) and a forecast with totals, runtime, reboot hint and .pacnew files.", "Jedes Update wird ein Zyklus: Titelkarte mit Zähler und System-Telemetrie, Phasen-Trenner (Vorlauf / Eingriff) und eine Prognose mit Bilanz, Laufzeit, Neustart-Hinweis und .pacnew-Dateien."),
            "",
            t(s, "Kanji themes keep their anime episodes. Queries, pipes and scripts stay untouched.", "Kanji-Themes behalten ihre Anime-Episoden. Abfragen, Pipes und Skripte bleiben unberührt."),
            "",
            t(s, "Enter toggles it.", "Enter schaltet um."),
        }),
        .features => {
            const i = s.item();
            const w = words.get(i);
            switch (i) {
                .quiet, .standard, .cinema => try out.appendSlice(a, &.{
                    try paint(s, &.{ .{ null, t(s, "Profile ", "Profil ") }, .{ null, say(s, w.name) }, .{ null, ": " }, .{ null, say(s, w.help) }, .{ null, "." } }),
                    "",
                    if (i == .standard)
                        t(s, "mohawk-ii draws downloads and installation as one picture, the other themes show their bars.", "mohawk-ii zeichnet Downloads und Installation als ein Bild, die anderen Themes zeigen ihre Balken.")
                    else
                        t(s, "A profile sets all switches at once, including the cycle framing. Afterwards each feature can be toggled on its own.", "Ein Profil setzt alle Schalter auf einmal, auch den Zyklus-Rahmen. Danach lässt sich jede Funktion einzeln umschalten."),
                    "",
                    t(s, "Enter applies the profile.", "Enter übernimmt das Profil."),
                }),
                .table => try out.appendSlice(a, &.{ say(s, w.help), "", toggles }),
                .icons => try out.appendSlice(a, &.{
                    say(s, w.help),
                    "",
                    t(s, "Only in the mohawk theme and only in Kitty. Profiles leave this setting alone.", "Nur im Theme mohawk und nur in Kitty. Profile lassen die Einstellung in Ruhe."),
                    "",
                    t(s, "Enter cycles, a click selects directly.", "Enter schaltet weiter, ein Klick wählt direkt."),
                }),
                .greek => try out.appendSlice(a, &.{
                    say(s, w.help),
                    "",
                    t(s, "When off, only the plain tags remain. The three kanji themes keep their Japanese characters. Profiles leave this setting alone.", "Ausgeschaltet bleiben nur die schlichten Kürzel. Die drei Kanji-Themes behalten ihre japanischen Zeichen. Profile lassen diese Einstellung in Ruhe."),
                    "",
                    toggles,
                }),
                else => try out.appendSlice(a, &.{
                    say(s, w.help),
                    "",
                    t(s, "Applies to updates, installs and removals. Queries, pipes and scripts stay untouched.", "Gilt für Updates, Installationen und Entfernen. Abfragen, Pipes und Skripte bleiben unberührt."),
                    "",
                    toggles,
                    "",
                    t(s, "One run without any of it: yayx --still", "Ein Lauf ganz ohne: yayx --still"),
                }),
            }
        },
        .info => try out.appendSlice(a, &.{
            if (s.cursor.get(.info) == 0)
                t(s, "The report as it was after the last run, from memory. yay does not start for it.", "Der Lagebericht vom letzten Lauf, aus dem Gedächtnis. yay startet dafür nicht.")
            else
                t(s, "Crashes held against the upgrade history: which update came shortly before. Asks the journal, so it takes a moment.", "Abstürze gegen die Update-Geschichte gehalten: Welches Update kam kurz davor? Fragt das Journal, dauert also einen Moment."),
            "",
            t(s, "The line above shows the updates of the last 30 days, today at the right.", "Die Linie oben zeigt die Updates der letzten 30 Tage, heute steht rechts."),
            "",
            t(s, "Colors: mohawk-ii follows ICHOR, the color tokens of the ARKHE desktop, where they exist. Otherwise it brings its own.", "Farben: mohawk-ii folgt ICHOR, den Farbwerten des ARKHE-Desktops, wo es sie gibt. Sonst bringt es eigene mit."),
        }),
        .finish => try out.append(a, say(s, actions.get(s.action()).help)),
    }
    return out.items;
}
