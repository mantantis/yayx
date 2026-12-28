// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

//! What the setup looks like: frame, tabs, previews, dialogs.

const std = @import("std");
const bars = @import("bars.zig");
const case = @import("case.zig");
const classic = @import("classic.zig");
const config = @import("config.zig");
const demo = @import("demo.zig");
const draw = @import("draw.zig");
const facts = @import("facts.zig");
const lang = @import("lang.zig");
const lines = @import("lines.zig");
const film = @import("film.zig");
const report = @import("report.zig");
const runner = @import("runner.zig");
const setup = @import("setup.zig");
const stream = @import("stream.zig");
const sysinfo = @import("sysinfo.zig");
const text = @import("text.zig");
const theme = @import("theme.zig");
const tube = @import("tube.zig");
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
        .effects => try effectsPage(s, area),
        .features => try featuresPage(s, area),
        .info => try infoPage(s, area),
        .finish => try finishPage(s, area),
    }
    if (s.tab == .info or s.tab == .finish) s.endStage();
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
    k.ticks = s.frame;
    return .{ .a = ar(s), .c = s.c, .l = s.language(), .px = s.px, .cols = cols, .rows = 40, .forms = &s.forms, .k = k };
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
};

// -- frame ------------------------------------------------------------------------

const tab_names = std.EnumArray(setup.Tab, Text).init(.{
    .themes = .{ .en = "Themes", .de = "Themes" },
    .effects = .{ .en = "Effects", .de = "Effekte" },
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
        .arcade => .{ .en = "Arcade: a pixel yak eats your packages. Segfault, Race, Leak and Deadlock get in its way until it finds the coffee. Combo +200 to +3200", .de = "Arcade: Ein Pixel-Yak frisst deine Pakete. Segfault, Race, Leak und Deadlock stehen im Weg, bis er den Kaffee findet. Combo +200 bis +3200" },
        .railgun => .{ .en = "1984 fire control computer on amber phosphor: downloads charge a bank of capacitors over an oscilloscope, every package lands at its real size in KiB/MiB on a logarithmic firing table, every hook draws a range ring", .de = "Feuerleitrechner von 1984 auf bernsteinfarbenem Phosphor: Downloads laden eine Kondensatorbank über einem Oszilloskop, jedes Paket landet auf seiner echten Größe in KiB/MiB auf einer logarithmischen Schusstafel, jeder Hook zieht einen Entfernungsring" },
        .boss_hp => .{ .en = "The most important package waits under an eclipse. Downloads become spears, packages strikes, hooks wake its second form. What is left to do is its health: three bars, then ash", .de = "Das wichtigste Paket wartet unter einer Finsternis. Downloads werden zu Speeren, Pakete zu Hieben, die Hooks wecken seine zweite Form. Was noch zu tun ist, ist sein Leben: drei Balken, dann Asche" },
        .matrix => .{ .en = "Rain as fast as the line delivers, names that decode while they arrive, and a white rabbit that every package makes clearer", .de = "Regen, so schnell wie die Leitung liefert, Namen, die sich beim Laden entschlüsseln, und ein weißes Kaninchen, das mit jedem Paket klarer wird" },
        .thermoptik => .{ .en = "Heat is the cloak: downloads melt your system until nothing can be made out, every installed package lets the new one set, line by line as in 1984. Whatever is still pink at the end went wrong", .de = "Hitze ist die Tarnung: Downloads schmelzen dein System, bis nichts mehr zu erkennen ist, jedes installierte Paket lässt das neue erstarren, Zeile für Zeile wie 1984. Was am Ende noch pink ist, ging schief" },
        .crt84 => .{ .en = "An amber PC of 1984: downloads are written to a diskette that turns as fast as your line is, every package gets sectors as large as it is, the hooks verify them, and then the machine starts from it. A sector that cannot be read went wrong", .de = "Ein Bernstein-PC von 1984: Downloads landen auf einer Diskette, die so schnell dreht, wie deine Leitung lädt, jedes Paket belegt Sektoren nach seiner Größe, die Hooks prüfen sie, und dann startet der Rechner davon. Ein unlesbarer Sektor ging schief" },
        .nachleuchten => .{ .en = "A night ride on long exposure: every download is a tail light, the skyline is the speed of the line, every package lights its windows, the hooks are the lamps of a tunnel", .de = "Eine Nachtfahrt mit offener Blende: Jeder Download ist ein Rücklicht, die Skyline ist das Tempo der Leitung, jedes Paket macht seine Fenster hell, die Hooks sind die Lampen im Tunnel" },
        .random => .{ .en = "Every update rolls one of the themes: the lucky bag for the undecided", .de = "Jedes Update würfelt eines der Themes neu: die Wundertüte für Unentschlossene" },
    };
}

fn series(th: Theme) Text {
    return switch (th) {
        .mohawk_ii => .{ .en = "ARKHE", .de = "ARKHE" },
        .random => .{ .en = "Random", .de = "Zufall" },
        else => .{ .en = "Classic series", .de = "Klassische Reihe" },
    };
}

// -- effects ----------------------------------------------------------------------

/// Themes with effects of their own get a list, the others only have what frames a run.
fn effectsPage(s: *Setup, r: Area) Error!void {
    const list = setup.effectsOf(s.pend.theme);
    const f = s.effect();
    if (list.len == 1) {
        try section(s, r, r.top + 1, say(s, fieldName(.tube)), "");
        try effectRow(s, r, r.top + 3, 0, .tube, 19);
        return tubeCard(s, r, r.top + 4);
    }
    try section(s, r, r.top + 1, t(s, "Effects", "Effekte"), themeName(s, s.pend.theme));
    for (list, r.top + 2.., 0..) |e, y, n| try effectRow(s, r, y, n, e, 26);
    const at = r.top + 2 + list.len;
    if (f == .tube) return tubeCard(s, r, at);
    try preview(s, r, at, if (effectOn(s, f)) t(s, "Preview", "Vorschau") else t(s, "Off. This is how it would look when on", "Aus. So sähe es eingeschaltet aus"));
    const room = r.bottom - at - 1;
    // each on its own, so that everybody sees what it adds
    var fx: film.Fx = .{
        .matrix = .{ .rabbit = s.pend.matrix_rabbit, .burst = false, .wave = false },
        .nachleuchten = .{ .paint = false, .tunnel = s.pend.nachleuchten_tunnel, .slide = false },
        .boss_hp = .{ .gate = false, .phase = s.pend.boss_hp_phase, .felled = false, .death = false },
        .railgun = .{ .rings = false },
        .thermoptik = .{ .cold = false, .flare = s.pend.thermoptik_flare, .snap = false },
        .crt84 = .{ .memory = false, .sector = s.pend.crt84_sector, .reboot = false, .logo = s.pend.crt84_logo },
    };
    const which: demo.Scene = switch (f) {
        .matrix_rabbit => scene: {
            fx.matrix.rabbit = true;
            break :scene .install;
        },
        .matrix_burst => scene: {
            fx.matrix.burst = true;
            break :scene .begin;
        },
        .matrix_wave => scene: {
            fx.matrix.wave = true;
            break :scene .finale;
        },
        .matrix_bolts => scene: {
            fx.matrix.bolts = true;
            break :scene .install;
        },
        .matrix_freeze => scene: {
            fx.matrix.freeze = true;
            break :scene .finale;
        },
        .matrix_rockets => scene: {
            fx.matrix.rockets = true;
            break :scene .finale;
        },
        .nachleuchten_paint => scene: {
            fx.nachleuchten.paint = true;
            break :scene .begin;
        },
        .nachleuchten_tunnel => scene: {
            fx.nachleuchten.tunnel = true;
            break :scene .finale;
        },
        .nachleuchten_slide => scene: {
            fx.nachleuchten.slide = true;
            break :scene .finale;
        },
        .nachleuchten_rain => scene: {
            fx.nachleuchten.rain = true;
            break :scene .install;
        },
        .nachleuchten_traffic => scene: {
            fx.nachleuchten.traffic = true;
            break :scene .download;
        },
        .boss_hp_gate => scene: {
            fx.boss_hp.gate = true;
            break :scene .begin;
        },
        .boss_hp_phase => scene: {
            fx.boss_hp.phase = true;
            break :scene .finale;
        },
        .boss_hp_felled => scene: {
            fx.boss_hp.felled = true;
            break :scene .finale;
        },
        .boss_hp_death => scene: {
            fx.boss_hp.death = true;
            break :scene .fall;
        },
        .boss_hp_phantoms => scene: {
            fx.boss_hp.phantoms = true;
            break :scene .install;
        },
        .boss_hp_messages => scene: {
            fx.boss_hp.messages = true;
            break :scene .install;
        },
        .railgun_rings => scene: {
            fx.railgun.rings = true;
            break :scene .hooks;
        },
        .railgun_mrsi => scene: {
            fx.railgun.mrsi = true;
            break :scene .finale;
        },
        .railgun_mach => scene: {
            fx.railgun.mach = true;
            break :scene .install;
        },
        .thermoptik_cold => scene: {
            fx.thermoptik.cold = true;
            break :scene .begin;
        },
        .thermoptik_flare => scene: {
            fx.thermoptik.flare = true;
            break :scene .install;
        },
        .thermoptik_snap => scene: {
            fx.thermoptik.snap = true;
            break :scene .finale;
        },
        .thermoptik_sensor => .download,
        .crt84_memory => scene: {
            fx.crt84.memory = true;
            break :scene .begin;
        },
        .crt84_sector => scene: {
            fx.crt84.sector = true;
            break :scene .install;
        },
        .crt84_reboot => scene: {
            fx.crt84.reboot = true;
            break :scene .finale;
        },
        .crt84_logo => scene: {
            fx.crt84.reboot = true;
            fx.crt84.logo = true;
            break :scene .finale;
        },
        else => scene: {
            fx.matrix.pills = true;
            break :scene .manifest;
        },
    };
    const need: usize = switch (which) {
        .manifest => 3,
        .begin => 10,
        .fall => 12,
        else => 15,
    };
    if (room < need or r.w < 56) {
        s.endStage();
        return put(s, r, at + 1, try paint(s, &.{.{ s.c.text_dim, t(s, "The preview needs a larger window. F5 shows a whole run.", "Die Vorschau braucht ein größeres Fenster. F5 zeigt einen ganzen Lauf.") }}));
    }
    try stageWith(s, r, at + 1, room, which, s.pend.theme, fx);
}

fn effectOn(s: *const Setup, f: setup.Field) bool {
    return switch (f) {
        inline else => |k| if (@FieldType(Config, @tagName(k)) == bool) @field(s.pend, @tagName(k)) else false,
    };
}

fn effectRow(s: *Setup, r: Area, y: usize, n: usize, f: setup.Field, w: usize) Error!void {
    const on = effectOn(s, f);
    const here = f == s.effect();
    try margin(s, r, y, here, changed(s, f));
    try put(s, r, y, try paint(s, &.{
        .{ null, try slider(s, f, on, true) },                                 .{ null, " " },
        .{ null, try entry(s, try padded(s, say(s, fieldName(f)), w), here) }, .{ if (on) s.c.signal else s.c.text_dim, onOff(s, on) },
    }));
    try hit(s, y, x0, r.w, .{ .effect = n });
}

/// What the tube costs and shows, from line `y` on.
fn tubeCard(s: *Setup, r: Area, y: usize) Error!void {
    s.endStage();
    const on = s.pend.tube;
    const th = s.shown(s.pend.theme);
    for ([_][2][]const u8{
        .{ t(s, "Costs", "Kostet"), if (film.plays(th)) t(s, "nothing: it only shows up when something is wrong or idle", "nichts: kommt nur bei Störung oder Leerlauf") else t(s, "nothing at the start, two seconds at the end", "am Anfang nichts, am Ende zwei Sekunden") },
        .{ t(s, "Applies to", "Gilt für"), t(s, "Update · Install · Remove", "Update · Installation · Entfernen") },
    }, y..) |p, row| try put(s, r, row, try paint(s, &.{ .{ null, "    " }, .{ calm(s), try padded(s, p[0], 19) }, .{ s.c.text_dim, p[1] } }));
    try preview(s, r, y + 3, t(s, "Preview", "Vorschau"));
    if (!on) return put(s, r, y + 5, try paint(s, &.{.{ s.c.text_dim, t(s, "Off: a run begins with its head and ends with its report.", "Aus: Ein Lauf beginnt mit dem Kopf und endet mit dem Lagebericht.") }}));
    const px = s.px orelse return put(s, r, y + 5, try paint(s, &.{.{ s.c.text_dim, t(s, "Needs kitty or Ghostty 1.4+ — elsewhere only the closing line.", "Braucht kitty oder Ghostty 1.4+ — sonst nur die Schlusszeile.") }}));
    if (!px.animations) return put(s, r, y + 5, try paint(s, &.{.{ s.c.text_dim, t(s, "Needs kitty or Ghostty 1.4+ — elsewhere only the closing line.", "Braucht kitty oder Ghostty 1.4+ — sonst nur die Schlusszeile.") }}));
    for (try tube.picture(ar(s), px, s.c, r.w + 1, r.bottom -| (y + 4), s.lit, s.lit > 0), y + 4..) |line, row| try put(s, r, row, line);
}

fn aboutEffect(f: setup.Field) Text {
    return switch (f) {
        .matrix_rabbit => .{
            .en = "It sits in the rain, and every package makes it clearer. With shock wave or rockets it jumps into its hole at the end, and they come out of it. A key cuts the finale short, but never the jump. Off, rain, list and finale have the picture for themselves.",
            .de = "Es sitzt im Regen und wird mit jedem Paket klarer. Mit Druckwelle oder Raketen springt es am Ende in seinen Bau, und sie kommen dort heraus. Eine Taste kürzt das Finale ab, den Sprung nie. Ausgeschaltet gehört das Bild ganz dem Regen, der Liste und dem Finale.",
        },
        .matrix_burst => .{
            .en = "Before a run the rain comes down hard, the name stays in it and its X strikes last. yay works meanwhile; what it says waits for two and a half seconds. A question ends it at once.",
            .de = "Vor einem Lauf bricht der Regen los, der Name bleibt darin hängen, das X schlägt zuletzt ein. yay arbeitet derweil, seine Ausgabe wartet zweieinhalb Sekunden. Eine Rückfrage beendet es sofort.",
        },
        .matrix_wave => .{
            .en = "When everything is done and yay is gone, a shock wave runs through the picture. About three seconds, a key ends it.",
            .de = "Ist alles fertig und yay beendet, läuft eine Druckwelle durchs Bild. Etwa drei Sekunden, eine Taste beendet sie.",
        },
        .matrix_bolts => .{
            .en = "Every package jumps out of the list as a spark. Major updates strike as lightning.",
            .de = "Jedes Paket springt als Funke aus der Liste. Große Versionssprünge schlagen als Blitz ein.",
        },
        .matrix_freeze => .{
            .en = "While snapper takes its snapshot after the installation, the rain hangs in the air and only the camera moves.",
            .de = "Während snapper nach der Installation seinen Schnappschuss macht, hängt der Regen in der Luft und nur die Kamera fährt.",
        },
        .matrix_rockets => .{
            .en = "When everything is done, code shoots up and bursts. Six to seven seconds after yay is gone, a key ends it.",
            .de = "Ist alles fertig, schießt Code in die Höhe und zerplatzt. Sechs bis sieben Sekunden, nachdem yay fertig ist, eine Taste beendet es.",
        },
        .matrix_pills => .{
            .en = "Two pills above the question whether to install. What yay asks and what it takes for an answer stay as they are.",
            .de = "Zwei Pillen über der Frage, ob installiert wird. Was yay fragt und was es als Antwort nimmt, bleibt gleich.",
        },
        .nachleuchten_paint => .{
            .en = "Before a run somebody writes the name into the dark with a tail light, and strikes the X last. yay works meanwhile; what it says waits for two and a half seconds. A question ends it at once.",
            .de = "Vor einem Lauf schreibt jemand mit einem Rücklicht den Namen ins Dunkel, das X zuletzt. yay arbeitet derweil, seine Ausgabe wartet zweieinhalb Sekunden. Eine Rückfrage beendet es sofort.",
        },
        .nachleuchten_tunnel => .{
            .en = "The hooks have a tunnel of their own. Every one of them is a pair of lamps: white while it works, amber once it is done, pink if it failed. The way out comes closer with each. Off, the town stays in the picture.",
            .de = "Die Hooks bekommen einen Tunnel. Jeder ist ein Lampenpaar: weiß, solange er arbeitet, bernsteinfarben, wenn er fertig ist, pink, wenn er scheitert. Mit jedem kommt die Ausfahrt näher. Ausgeschaltet bleibt die Stadt im Bild.",
        },
        .nachleuchten_slide => .{
            .en = "When everything is done and yay is gone, somebody comes out of the tunnel and brakes late. The new kernel is written into the sky, or the first major update. Three and a half seconds, a key ends it.",
            .de = "Ist alles fertig und yay beendet, kommt jemand aus dem Tunnel und bremst spät. Am Himmel steht der neue Kernel oder der erste große Sprung. Dreieinhalb Sekunden, eine Taste beendet es.",
        },
        .nachleuchten_rain => .{
            .en = "It rains on the town, the faster the line, the flatter.",
            .de = "Es regnet auf die Stadt, je schneller die Leitung, desto schräger.",
        },
        .nachleuchten_traffic => .{
            .en = "Headlights come the other way and leave white lines on the film.",
            .de = "Scheinwerfer kommen entgegen und ziehen weiße Linien auf den Film.",
        },
        .boss_hp_gate => .{
            .en = "A wall of fog in a doorway before a run, with the name in it. Somebody small walks through. yay works meanwhile; what it says waits for two and a half seconds. A question ends it at once.",
            .de = "Vor einem Lauf steht eine Nebelwand im Tor, darin der Name. Jemand Kleines geht hindurch. yay arbeitet derweil, seine Ausgabe wartet zweieinhalb Sekunden. Eine Rückfrage beendet es sofort.",
        },
        .boss_hp_phase => .{
            .en = "When the hooks begin, the boss stands up again and its sword catches fire. Every hook is a mark on the ring of the eclipse: white while it works, ember once it is done, pink if it failed. Off, it stays calm; the marks are there either way.",
            .de = "Beginnen die Hooks, steht der Boss noch einmal auf und sein Schwert fängt Feuer. Jeder Hook ist eine Marke am Ring der Finsternis: weiß, solange er arbeitet, glutrot, wenn er fertig ist, pink, wenn er scheitert. Ausgeschaltet bleibt er ruhig, die Marken gibt es trotzdem.",
        },
        .boss_hp_felled => .{
            .en = "When everything is done and yay is gone, one last blow. The boss burns to ash, the eclipse breaks open, and large words say who fell. Four and a half seconds, a key ends it.",
            .de = "Ist alles fertig und yay beendet, fällt ein letzter Hieb. Der Boss verbrennt zu Asche, die Finsternis reißt auf, und große Worte sagen, wer gefallen ist. Viereinhalb Sekunden, eine Taste beendet es.",
        },
        .boss_hp_death => .{
            .en = "If a run fails, you know the words. Below them stands why, as far as yay said so. They take the place of the tube's broken test card. Nothing comes when you said no yourself.",
            .de = "Scheitert ein Lauf, kennst du die Worte. Darunter steht der Grund, soweit yay ihn genannt hat. Sie ersetzen das gestörte Testbild der Bildröhre. Hast du selbst Nein gesagt, kommt nichts.",
        },
        .boss_hp_phantoms => .{
            .en = "Up to three golden phantoms stand by you. During downloads there are as many as downloads running.",
            .de = "Bis zu drei goldene Phantome stehen dir bei. Beim Herunterladen sind es so viele, wie gerade Downloads laufen.",
        },
        .boss_hp_messages => .{
            .en = "Messages on the floor, left by those who upgraded before you. Some of them lie.",
            .de = "Botschaften am Boden, hinterlassen von denen, die vor dir aktualisiert haben. Manche lügen.",
        },
        .railgun_rings => .{
            .en = "Every hook draws a range ring across the firing table — half drawn while it runs, faint when done, pink on error.",
            .de = "Jeder Hook zieht einen Entfernungsring über die Schusstafel — halb gezeichnet solange er läuft, blass wenn fertig, pink bei Fehlern.",
        },
        .railgun_mrsi => .{
            .en = "Multiple Rounds Simultaneous Impact: once everything is installed, all packages are fired once more, timed so every shot comes down at the same instant.",
            .de = "Multiple Rounds Simultaneous Impact: Ist alles installiert, werden alle Pakete noch einmal abgefeuert — so getaktet, dass alle Schüsse gleichzeitig einschlagen.",
        },
        .railgun_mach => .{
            .en = "Draws the Mach cone behind each dart in flight, opening wider as it slows and fading in thin air.",
            .de = "Zeichnet den Machkegel hinter jedem Geschoss im Flug — weiter geöffnet je langsamer es wird, verblassend in dünner Luft.",
        },
        .thermoptik_cold => .{
            .en = "Before a run your old system stands there once more, cold and sharp, with its kernel version. Two seconds, and yay already works underneath.",
            .de = "Vor einem Lauf steht dein altes System noch einmal da, kalt und scharf, mit seiner Kernelversion. Zwei Sekunden, und yay arbeitet darunter schon.",
        },
        .thermoptik_flare => .{
            .en = "A new kernel or a major version jump lets the heat rise once more, and even what has already set shakes.",
            .de = "Ein neuer Kernel oder ein großer Versionssprung lässt die Hitze noch einmal hochschlagen, und auch was schon erstarrt ist, wackelt.",
        },
        .thermoptik_snap => .{
            .en = "When everything is done, the last heat goes, a line of light runs down, and it stands. Under it the way from the old kernel to the new one. Less than two seconds, a key ends it.",
            .de = "Ist alles fertig, verfliegt die letzte Hitze, eine Lichtzeile läuft hinunter, und es steht. Darunter der Weg vom alten zum neuen Kernel. Keine zwei Sekunden, eine Taste beendet es.",
        },
        .thermoptik_sensor => .{
            .en = "Shows how hot your processor really is during a run. The picture itself follows the packages. Needs a sensor the kernel knows, and is not part of the preview.",
            .de = "Zeigt während eines Laufs, wie heiß dein Prozessor wirklich ist. Das Bild selbst folgt den Paketen. Braucht einen Sensor, den der Kernel kennt, und fehlt in der Vorschau.",
        },
        .crt84_memory => .{
            .en = "Before a run the machine counts its memory, as much as yours really has, and somebody puts a diskette in. yay works meanwhile; what it says waits for two seconds. A question ends it at once.",
            .de = "Vor einem Lauf zählt der Rechner seinen Speicher durch, so viel wie in deinem wirklich steckt, und jemand legt eine Diskette ein. yay arbeitet derweil, seine Ausgabe wartet gut zwei Sekunden. Eine Rückfrage beendet es sofort.",
        },
        .crt84_sector => .{
            .en = "The kernel belongs to track 0. While it gets there, the screen turns solid amber and shows its version.",
            .de = "Der Kernel gehört in Spur 0. Kommt er dort an, schlägt der Schirm in Vollbernstein um und zeigt seine Version.",
        },
        .crt84_reboot => .{
            .en = "When everything is done, the machine goes off and starts from the new diskette. Less than three seconds after yay is gone, a key ends it. Your computer keeps running, of course.",
            .de = "Ist alles fertig, geht der Rechner aus und startet von der neuen Diskette. Keine drei Sekunden, nachdem yay fertig ist, eine Taste beendet es. Dein Computer läuft natürlich weiter.",
        },
        .crt84_logo => .{
            .en = "YAYX above the last picture, its X strikes at the end. Off, the version of the kernel has the screen for itself.",
            .de = "YAYX steht über dem letzten Bild, das X schlägt zum Schluss ein. Ausgeschaltet gehört der Schirm ganz der Kernelversion.",
        },
        else => .{
            .en = "The screen of 1984: it lights up before a run while yay already works underneath, and goes dark at the end. If the run failed, the picture tears. If there was nothing to do, a test card stands in.",
            .de = "Der Bildschirm von 1984: Er geht vor einem Lauf an, während yay darunter schon arbeitet, und erlischt am Ende. Ist der Lauf gescheitert, reißt das Bild. Gab es nichts zu tun, steht dort ein Testbild.",
        },
    };
}

// -- features ---------------------------------------------------------------------

const Words = struct { name: Text, short: Text = .{ .en = "", .de = "" }, help: Text };
const words = std.EnumArray(Item, Words).init(.{
    .quiet = .{ .name = .{ .en = "Quiet", .de = "Still" }, .help = .{ .en = "headers and bars only", .de = "nur Kopfzeilen und Balken" } },
    .standard = .{ .name = .{ .en = "Standard", .de = "Standard" }, .help = .{ .en = "the theme's own picture, without the tube", .de = "das Bild des Themes, ohne Bildröhre" } },
    .cinema = .{ .name = .{ .en = "Cinema", .de = "Kino" }, .help = .{ .en = "everything on, with the picture tube", .de = "alles an, mit Bildröhre" } },
    .manifest = .{ .name = .{ .en = "Pre-upgrade manifest", .de = "Manifest vor dem „Ja“" }, .short = .{ .en = "Manifest", .de = "Manifest" }, .help = .{
        .en = "The package list before the confirmation becomes a manifest, grouped by kernel & boot, base system, graphics, Hyprland & desktop, libraries, applications and AUR. Major version jumps stand out, small ones stay muted. Reboot and re-login hints appear before you say yes.",
        .de = "Die Paketliste vor der Bestätigung wird zum Manifest, gruppiert nach Kernel & Boot, Systembasis, Grafik, Hyprland & Desktop, Bibliotheken, Anwendungen und AUR. Große Versionssprünge fallen auf, kleine bleiben gedämpft. Neustart- und Anmelde-Hinweise kommen schon vor dem „Ja“.",
    } },
    .download_graph = .{ .name = .{ .en = "Download graph", .de = "Download-Gesamtbild" }, .short = .{ .en = "Download", .de = "Download" }, .help = .{
        .en = "One overall picture instead of separate bars: throughput as a fine curve, total progress with time left, running downloads as hairlines. The curve stays with a summary at the end.",
        .de = "Statt einzelner Balken ein Gesamtbild: Durchsatz als feiner Verlauf, Gesamtfortschritt mit Restzeit, die laufenden Downloads als Haarlinien. Am Ende bleibt der Verlauf mit Bilanz stehen.",
    } },
    .install_mosaic = .{ .name = .{ .en = "Installation mosaic", .de = "Installations-Mosaik" }, .short = .{ .en = "Mosaic", .de = "Mosaik" }, .help = .{
        .en = "Each package is a dot in the grid. It lights up while being processed and glows on. In mohawk-ii the packages forge the Λ blade instead, in matrix they draw a white rabbit out of the rain, in nachleuchten they light the windows of a town, in boss-hp each one is a strike, in railgun a shot on the firing table, in thermoptik they let a molten picture set, in crt84 they catch the lines of a picture tube. Messages such as .pacnew appear above as usual.",
        .de = "Jedes Paket ist ein Punkt im Raster. Er leuchtet beim Verarbeiten auf und glüht nach. In mohawk-ii schmieden die Pakete stattdessen die Λ-Klinge, in matrix holen sie ein weißes Kaninchen aus dem Regen, in nachleuchten machen sie die Fenster einer Stadt hell, in boss-hp ist jedes ein Hieb, in railgun ein Schuss in der Schusstafel, in thermoptik lassen sie ein geschmolzenes Bild erstarren, in crt84 fangen sie die Zeilen einer Bildröhre ein. Meldungen wie .pacnew erscheinen wie gewohnt darüber.",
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
});

const switches = [_]Item{ .manifest, .download_graph, .install_mosaic, .hook_stage, .report };

fn fieldName(f: setup.Field) Text {
    return switch (f) {
        .language => .{ .en = "Language", .de = "Sprache" },
        .theme => .{ .en = "Update theme", .de = "Update-Theme" },
        .tube => .{ .en = "Picture tube", .de = "Bildröhre" },
        .matrix_rabbit => .{ .en = "White rabbit", .de = "Weißes Kaninchen" },
        .matrix_burst => .{ .en = "Cloudburst", .de = "Wolkenbruch" },
        .matrix_wave => .{ .en = "Shock wave", .de = "Druckwelle" },
        .matrix_bolts => .{ .en = "Lightning", .de = "Blitze" },
        .matrix_freeze => .{ .en = "Time stands still", .de = "Zeitstillstand" },
        .matrix_rockets => .{ .en = "Rockets", .de = "Raketen" },
        .matrix_pills => .{ .en = "Two pills", .de = "Zwei Pillen" },
        .nachleuchten_paint => .{ .en = "Light painting", .de = "Lichtmalerei" },
        .nachleuchten_tunnel => .{ .en = "Tunnel", .de = "Tunnel" },
        .nachleuchten_slide => .{ .en = "Late braking", .de = "Spätbremser" },
        .nachleuchten_rain => .{ .en = "Rain", .de = "Regen" },
        .nachleuchten_traffic => .{ .en = "Oncoming traffic", .de = "Gegenverkehr" },
        .boss_hp_gate => .{ .en = "Fog gate", .de = "Nebelwand" },
        .boss_hp_phase => .{ .en = "Second form", .de = "Zweite Form" },
        .boss_hp_felled => .{ .en = "Boss felled", .de = "Boss gefallen" },
        .boss_hp_death => .{ .en = "YOU DIED", .de = "YOU DIED" },
        .boss_hp_phantoms => .{ .en = "Phantoms", .de = "Phantome" },
        .boss_hp_messages => .{ .en = "Messages", .de = "Botschaften" },
        .railgun_rings => .{ .en = "Range rings", .de = "Entfernungsringe" },
        .railgun_mrsi => .{ .en = "MRSI salvo", .de = "MRSI-Salve" },
        .railgun_mach => .{ .en = "Mach cone", .de = "Machkegel" },
        .thermoptik_cold => .{ .en = "Cold start", .de = "Kaltstart" },
        .thermoptik_flare => .{ .en = "Heat wave", .de = "Hitzewelle" },
        .thermoptik_snap => .{ .en = "Snap", .de = "Einrasten" },
        .thermoptik_sensor => .{ .en = "CPU temperature", .de = "CPU-Temperatur" },
        .crt84_memory => .{ .en = "Memory test", .de = "Speichertest" },
        .crt84_sector => .{ .en = "Boot sector", .de = "Bootsektor" },
        .crt84_reboot => .{ .en = "Restart", .de = "Neustart" },
        .crt84_logo => .{ .en = "Name on the screen", .de = "Schriftzug" },
        .manifest => words.get(.manifest).name,
        .download_graph => words.get(.download_graph).name,
        .install_mosaic => words.get(.install_mosaic).name,
        .hook_stage => words.get(.hook_stage).name,
        .report => words.get(.report).name,
        .report_always_full => .{ .en = "Report table", .de = "Tafel im Lagebericht" },
    };
}

fn fieldValue(s: *const Setup, c: Config, f: setup.Field) []const u8 {
    return switch (f) {
        .language => languageName(s, c.language),
        .theme => themeName(s, c.theme),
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
            else => {
                const on = i.flag(&s.pend).?.*;
                try put(s, r, y, try paint(s, &.{ .{ null, try slider(s, i.field().?, on, true) }, .{ null, " " }, .{ null, wide }, .{ if (on) s.c.signal else s.c.faint(), onOff(s, on) } }));
            },
        }
    }
    const at = y + @as(usize, if (r.bottom - y <= 11) 1 else 2);
    if (at + 1 >= r.bottom) return s.endStage();
    try preview(s, r, at, t(s, "Preview", "Vorschau"));
    var first = at + 1;
    const own = if (cur == .table) null else cur.flag(&s.pend);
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
        else => try profileCard(s, cur),
    };
    for (card, first..) |line, row| try put(s, r, row, line);
}

/// " • name"
fn choice(s: *Setup, name: []const u8, on: bool, live: bool) Error![]const u8 {
    return paint(s, &.{ .{ null, try radio(s, on, live) }, .{ if (on and live) s.c.text else s.c.text_dim, name } });
}

/// What theme `th` would show with the current choice.
fn worn(s: *const Setup, th: Theme) @FieldType(stream.Options, "features") {
    var c = s.pend;
    c.wear(th);
    return .{ .manifest = c.manifest, .download = c.download_graph, .forge = c.install_mosaic, .hooks = c.hook_stage };
}

/// A scene of the demo, played by the same code as a real run.
fn stage(s: *Setup, r: Area, y: usize, room: usize, which: demo.Scene, th: Theme) Error!void {
    return stageWith(s, r, y, room, which, th, s.pend.fx());
}

fn stageWith(s: *Setup, r: Area, y: usize, room: usize, which: demo.Scene, th: Theme, fx: film.Fx) Error!void {
    const want: setup.Stage.For = .{ .which = which, .cols = r.w, .rows = room, .lang = s.language(), .theme = th, .fx = fx };
    if (s.stage == null or !std.meta.eql(s.stage.?.as, want)) {
        s.endStage();
        s.stage = .{ .as = want, .scene = .init(s.gpa, s.px, which, .{
            .theme = s.shown(th),
            .roles = s.c,
            .palette = s.p,
            .sheet = s.sheet,
            .lang = s.language(),
            .fx = fx,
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
    const list = if (which == .manifest and !(th == .matrix and fx.matrix.pills)) sc.screen.lines.items[0..@min(room, sc.screen.lines.items.len)] else sc.screen.tail(room);
    for (list, y..) |l, row| try put(s, r, row, l.items);
}

fn profileCard(s: *Setup, i: Item) Error![]const []const u8 {
    var out: draw.List = .empty;
    var cfg = s.pend;
    cfg.applyProfile(i.profile().?);
    for ([_]setup.Field{ .manifest, .download_graph, .install_mosaic, .hook_stage, .report, .tube }) |f| {
        const on = switch (f) {
            inline else => |v| if (@FieldType(Config, @tagName(v)) == bool) @field(cfg, @tagName(v)) else unreachable,
        };
        const new = setup.differs(cfg, s.pend, f);
        try out.append(ar(s), try paint(s, &.{
            .{ if (on) s.c.signal else s.c.bridge, if (on) " • " else " · " },
            .{ if (on) s.c.text else s.c.text_dim, try padded(s, say(s, fieldName(f)), 28) },
            .{ s.c.faint(), if (!new) "" else if (on) t(s, "comes on", "kommt dazu") else t(s, "goes off", "fällt weg") },
        }));
    }
    const own = setup.effectsOf(s.pend.theme);
    if (own.len == 1) return out.items;
    var names: text.Buf = .empty;
    var n: usize = 0;
    for (own[0 .. own.len - 1]) |f| switch (f) {
        inline else => |v| if (@FieldType(Config, @tagName(v)) == bool and @field(cfg, @tagName(v))) {
            try names.print(ar(s), "{s}{s}", .{ if (n > 0) " · " else "", say(s, fieldName(f)) });
            n += 1;
        },
    };
    try out.append(ar(s), try paint(s, &.{
        .{ if (n > 0) s.c.signal else s.c.bridge, if (n > 0) " • " else " · " },
        .{ if (n > 0) s.c.text else s.c.text_dim, try padded(s, t(s, "Effects", "Effekte"), 28) },
        .{ s.c.faint(), if (n == 0) t(s, "none", "keine") else if (n + 1 == own.len) t(s, "all of them", "alle") else names.items },
    }));
    return out.items;
}

fn reportView(s: *Setup, th: Theme, w: usize) report.View {
    return .{
        .a = ar(s),
        .c = s.kits.get(th).tones,
        .l = s.language(),
        .width = @max(40, w),
        .links = false,
        .today = sysinfo.today() orelse 0,
    };
}

fn sampleReport(s: *Setup, th: Theme, w: usize, quiet: bool) Error![]const []const u8 {
    return report.preview(reportView(s, th, w), try report.sample(ar(s), s.language(), sysinfo.today() orelse 0), quiet);
}

fn reportCard(s: *Setup, r: Area, quiet: bool) Error![]const []const u8 {
    const list = try sampleReport(s, s.shown(s.pend.theme), r.w - 1, quiet);
    if (!quiet) return list;
    return std.mem.concat(ar(s), []const u8, &.{ &.{
        try paint(s, &.{.{ s.c.text_dim, t(s, "If nothing is new or resolved, only this line remains:", "Ist nichts neu oder erledigt, bleibt nur diese Zeile:") }}), "",
    }, list });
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
        .{ say(s, fieldName(.theme)), try paint(s, &.{ .{ s.c.accent, themeName(s, v.theme) }, .{ dim, " · " }, .{ null, say(s, fieldName(.tube)) }, .{ null, " " }, .{ null, onOff(s, v.tube) } }) },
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
    var v = reportView(s, s.shown(s.saved.theme), divider(cols) - 4);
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
        .help = .{ .en = "Saves theme, language, effects and features and closes the setup.", .de = "Speichert Theme, Sprache, Effekte und Funktionen und schließt das Setup." },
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
            .en = "Sets the selection to mohawk-ii with the Standard profile: everything on but the picture tube. Language automatic. Nothing is saved until F10.",
            .de = "Setzt die Auswahl auf mohawk-ii mit dem Profil Standard: alles an bis auf die Bildröhre. Sprache automatisch. Gespeichert wird erst mit F10.",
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
        .effects => if (s.effect() != .tube) try out.appendSlice(a, &.{ say(s, aboutEffect(s.effect())), "", toggles }) else try out.appendSlice(a, &.{
            say(s, aboutEffect(.tube)),
            "",
            t(s, "A question or a key ends it early. Queries, pipes and scripts stay untouched.", "Eine Rückfrage oder eine Taste beendet es vorzeitig. Abfragen, Pipes und Skripte bleiben unberührt."),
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
                        t(s, "mohawk-ii, railgun, boss-hp, matrix, nachleuchten, thermoptik and crt84 draw downloads and installation as one picture, the other themes show their bars.", "mohawk-ii, railgun, boss-hp, matrix, nachleuchten, thermoptik und crt84 zeichnen Downloads und Installation als ein Bild, die anderen Themes zeigen ihre Balken.")
                    else
                        t(s, "A profile sets all switches at once, including the effects. Afterwards each feature can be toggled on its own.", "Ein Profil setzt alle Schalter auf einmal, auch die Effekte. Danach lässt sich jede Funktion einzeln umschalten."),
                    "",
                    t(s, "Enter applies the profile.", "Enter übernimmt das Profil."),
                }),
                .table => try out.appendSlice(a, &.{ say(s, w.help), "", toggles }),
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
