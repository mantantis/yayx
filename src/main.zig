// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.

const std = @import("std");
const Io = std.Io;
const yayx = @import("yayx");
const lang_mod = yayx.lang;
const Lang = lang_mod.Lang;
const Text = lang_mod.Text;
const config_mod = yayx.config;
const runner = yayx.runner;
const writeStdout = runner.writeStdout;

/// A failure while drawing must not take yay down with it.
pub const panic = std.debug.FullPanic(yayx.pty.onPanic);

fn writeStderr(io: Io, bytes: []const u8) void {
    Io.File.stderr().writeStreamingAll(io, bytes) catch {};
}

const usage: Text = .{
    .en =
    \\yayx — visual PTY wrapper & update companion for yay
    \\
    \\Usage:  yayx [YAYX-OPTIONS] [YAY-ARGS...]
    \\
    \\Instead of yay:
    \\  --setup                Open interactive Text-BIOS setup (live EN/DE switch)
    \\  --setup-window         The same in a Kitty window of its own
    \\  --themes               List available themes
    \\  --demo                 Play a sample upgrade; changes nothing
    \\  --demo-all             Race the bars of all themes
    \\  --report, --lage       Show the saved end-of-run report
    \\  --case, --akte [package|topic] [days]
    \\                         Hold crashes against the upgrade history
    \\  --chronicle, --chronik Show upgrade chronicle (planned)
    \\  --yayx-version         Show yayx version
    \\  --yayx-help            Show this help
    \\
    \\For this run only:
    \\  --theme <name>         Use this theme
    \\  --lang <auto|en|de>    Override UI language
    \\  --profile <name>       quiet | standard | cinema
    \\  --still                Headers and bars only: no manifest, stages or report
    \\  --no-cycles, --no-episode
    \\                         Without cycle framing
    \\  --no-banner            Without head and cycle framing
    \\  --sprites, --no-sprites
    \\                         Force pictures on or off
    \\
    \\Saved:
    \\  --set-theme <name>     Default theme
    \\  --set-lang <auto|en|de> Default UI language
    \\  --cycles, --episodes <on|off>
    \\                         Cycle framing
    \\  --pantheon <on|off>    Greek names behind the phases
    \\  --icons, --symbole [off|owl|small|large]
    \\                         Pantheon icons; without a value: show the setting
    \\
    \\Environment, for one call: YAYX_THEME, YAYX_CYCLES, YAYX_PANTHEON,
    \\YAYX_ICONS, YAYX_STILL. YAYX_PULSE=still keeps the 30-day line from moving.
    \\
    \\Every other argument is passed straight through to /usr/bin/yay.
    \\Independent project — not affiliated with yay or Arch Linux.
    \\Copyright (C) 2026 Mausmann · License: GNU GPL v3+ (see LICENSE & NOTICE.md)
    \\
    ,
    .de =
    \\yayx — visueller PTY-Wrapper & Update-Begleiter für yay
    \\
    \\Aufruf: yayx [YAYX-OPTIONEN] [YAY-ARGUMENTE...]
    \\
    \\Statt yay:
    \\  --setup                Interaktives Text-BIOS-Setup öffnen (Live-Sprachwahl EN/DE)
    \\  --setup-window         Dasselbe in einem eigenen Kitty-Fenster
    \\  --themes               Verfügbare Themes auflisten
    \\  --demo                 Beispiel-Update vorführen, ändert nichts
    \\  --demo-all             Die Balken aller Themes um die Wette laufen lassen
    \\  --lage, --report       Gespeicherten Lagebericht anzeigen
    \\  --akte, --case [Paket|Thema] [Tage]
    \\                         Abstürze gegen den Update-Verlauf halten
    \\  --chronik, --chronicle Update-Chronik anzeigen (geplant)
    \\  --yayx-version         yayx-Version anzeigen
    \\  --yayx-help            Diese Hilfe anzeigen
    \\
    \\Nur für diesen Lauf:
    \\  --theme <name>         Dieses Theme nehmen
    \\  --lang <auto|en|de>    Sprache überschreiben
    \\  --profile <name>       still | standard | kino (quiet | standard | cinema)
    \\  --still                Nur Kopfzeilen und Balken: ohne Manifest, Bühnen, Lagebericht
    \\  --no-episode, --no-cycles
    \\                         Ohne Zyklus-Rahmen
    \\  --no-banner            Ohne Kopf und Zyklus-Rahmen
    \\  --sprites, --no-sprites
    \\                         Bilder erzwingen oder abschalten
    \\
    \\Dauerhaft:
    \\  --set-theme <name>     Standard-Theme
    \\  --set-lang <auto|en|de> Standard-Sprache
    \\  --episodes, --cycles <on|off>
    \\                         Zyklus-Rahmen
    \\  --pantheon <on|off>    Griechische Namen hinter den Phasen
    \\  --symbole, --icons [aus|eule|klein|gross]
    \\                         Göttersymbole, ohne Wert: Einstellung zeigen
    \\
    \\Umgebung, für einen Aufruf: YAYX_THEME, YAYX_CYCLES, YAYX_PANTHEON,
    \\YAYX_ICONS, YAYX_STILL. Mit YAYX_PULSE=still ruht die 30-Tage-Linie.
    \\
    \\Alle anderen Argumente gehen unverändert an /usr/bin/yay weiter.
    \\Eigenständiges Projekt — nicht verbunden mit yay oder Arch Linux.
    \\Copyright (C) 2026 Mausmann · Lizenz: GNU GPL v3+ (siehe LICENSE & NOTICE.md)
    \\
    ,
};

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;
    const arena = init.arena.allocator();
    const env = init.environ_map;
    const app = appOf(init);

    const raw_args = try init.minimal.args.toSlice(arena);
    var args_slice = try arena.alloc([]const u8, if (raw_args.len > 0) raw_args.len - 1 else 0);
    for (raw_args[1..], 0..) |a, i| args_slice[i] = a;

    const sys_lang = lang_mod.fromLocale(env.get("LC_ALL"), env.get("LC_MESSAGES"), env.get("LANG"));
    var cfg = config_mod.load(gpa, io, env);

    var parsed = try yayx.cli.parse(gpa, args_slice);
    defer parsed.deinit(gpa);

    const active_lang: Lang = (parsed.lang_override orelse cfg.language).resolve(sys_lang);

    if (parsed.bad_arg) |bad| {
        const msg = if (parsed.meant) |meant| try std.fmt.allocPrint(arena, "yayx: {s} {s}. {s} {s}?\n", .{
            Text.in(.{ .en = "there is no", .de = "es gibt kein" }, active_lang),
            bad,
            Text.in(.{ .en = "Did you mean", .de = "Meintest du" }, active_lang),
            meant,
        }) else try std.fmt.allocPrint(arena, "{s}: {s}\n", .{
            Text.in(.{ .en = "yayx: invalid or missing option value", .de = "yayx: ungültiger oder fehlender Optionswert" }, active_lang),
            bad,
        });
        writeStderr(io, msg);
        std.process.exit(2);
    }
    if (parsed.save.any()) try writeStdout(io, try saveChanges(init, &cfg, parsed, sys_lang));
    if (config_mod.envBool(env, "YAYX_STILL") orelse false) parsed.still = true;
    const run_cfg = forThisRun(init, cfg, parsed);
    const pixels = parsed.pixels_override orelse runner.inKitty(env);

    switch (parsed.action) {
        .save => {},
        .help => try writeStdout(io, usage.in(active_lang)),
        .version => {
            const line = try std.fmt.allocPrint(arena, "yayx {s} — {s} Mausmann (GPL-3.0-or-later)\n", .{
                runner.version,
                if (active_lang == .en) "by" else "von",
            });
            try writeStdout(io, line);
        },
        .themes => {
            var out: std.ArrayList(u8) = .empty;
            defer out.deinit(gpa);
            for (config_mod.Theme.all) |t| {
                const mark: []const u8 = if (t == cfg.theme) "●" else " ";
                try out.print(gpa, "  {s} {s:<14} {s}\n", .{ mark, t.keyName(), t.summary(active_lang) });
            }
            try writeStdout(io, out.items);
        },
        .setup => try yayx.setup.run(app, cfg, sys_lang, if (parsed.lang_override) |v| v.resolve(sys_lang) else null, pixels),
        .setup_window => {
            yayx.setup.openWindow(.{ .a = arena, .h = .{ .io = io, .env = env }, .l = active_lang }) catch {};
            writeStderr(io, Text.in(.{ .en = "yayx: --setup-window needs kitty.\n", .de = "yayx: --setup-window braucht kitty.\n" }, active_lang));
            std.process.exit(2);
        },
        .icons => if (parsed.save.icons == null) try writeStdout(io, try std.fmt.allocPrint(arena, "{s}: {s}  ({s})\n", .{
            Text.in(.{ .en = "Pantheon icons", .de = "Göttersymbole" }, active_lang),
            cfg.icons.label(active_lang),
            Text.in(.{ .en = "yayx --icons off|owl|small|large, theme mohawk in Kitty only", .de = "yayx --symbole aus|eule|klein|gross, nur Theme mohawk in Kitty" }, active_lang),
        })),
        .report => {
            try printLines(io, arena, try yayx.report.fromMemory(try runner.withOwl(app, run_cfg, pixels, runner.tableView(app, run_cfg, active_lang)), .{ .io = io, .env = env }));
        },
        .case_study => {
            const rows = yayx.pty.Window.get().ws.row;
            const r = try yayx.case.show(runner.tableView(app, run_cfg, active_lang), .{ .io = io, .env = env }, parsed.case_query, parsed.case_days, rows);
            try printLines(io, arena, r.lines);
            if (r.code != 0) std.process.exit(r.code);
        },
        .chronicle => {
            const msg = Text.in(.{
                .en = "yayx: the chronicle is still to come, see the roadmap in README.md.\n",
                .de = "yayx: Die Chronik kommt noch, siehe Roadmap in der README.md.\n",
            }, active_lang);
            try writeStdout(io, msg);
        },
        .run_yay => {
            const args = parsed.yay_args.items;
            if (!yayx.pty.yayExists(env.get("PATH") orelse "")) {
                writeStderr(io, Text.in(.{
                    .en = "yayx: yay is not installed, and without it there is nothing to see. Get it here: https://github.com/Jguer/yay\n",
                    .de = "yayx: yay ist nicht installiert, und ohne yay gibt es nichts zu sehen. Hier entlang: https://github.com/Jguer/yay\n",
                }, active_lang));
                std.process.exit(127);
            }
            if (!yayx.pty.interactive()) std.process.exit(yayx.pty.execRaw(arena, args));
            const card = if (run_cfg.cycles) yayx.cycle.cardFor(arena, args) catch null else null;
            const stream = openStream(init, run_cfg, pixels, active_lang, args, parsed, card) catch null;
            const code = yayx.pty.run(arena, args, .{
                .stream = stream,
                .lang = active_lang,
                .error_log = errorLog(arena, io, env),
            });
            if (stream) |s| if (card != null and !s.broken) {
                if (s.forecast(code, yayx.pty.clock())) |end| writeStdout(io, end) catch {} else |_| {}
            };
            if (yayx.cli.changesSystem(args)) yayx.case.remember(arena, .{ .io = io, .env = env });
            if (stream) |s| runner.closeStream(s);
            if (code != 0) std.process.exit(code);
        },
        .demo => _ = try runner.playDemo(app, run_cfg, pixels, active_lang, parsed.banner, false),
        .demo_all => try race(init, run_cfg, pixels, active_lang),
    }
}

fn appOf(init: std.process.Init) runner.App {
    return .{ .gpa = init.gpa, .arena = init.arena.allocator(), .io = init.io, .env = init.environ_map };
}

/// Keeps new settings; returns what to say about them.
fn saveChanges(init: std.process.Init, cfg: *config_mod.Config, parsed: yayx.cli.Parsed, sys_lang: Lang) ![]const u8 {
    const new = parsed.save;
    if (new.theme) |v| cfg.wear(v);
    if (new.language) |v| cfg.language = v;
    if (new.cycles) |v| cfg.cycles = v;
    if (new.greek_names) |v| cfg.greek_names = v;
    if (new.icons) |v| cfg.icons = v;
    try config_mod.save(init.gpa, init.io, init.environ_map, cfg.*);

    const spoken: lang_mod.Setting = new.language orelse parsed.lang_override orelse cfg.language;
    const l = spoken.resolve(sys_lang);
    const on: Text = .{ .en = "on", .de = "an" };
    const off: Text = .{ .en = "off", .de = "aus" };
    const said = [_]struct { Text, ?[]const u8 }{
        .{ .{ .en = "theme saved", .de = "Theme gespeichert" }, if (new.theme) |v| v.keyName() else null },
        .{ .{ .en = "language saved", .de = "Sprache gespeichert" }, if (new.language) |v| v.label(l) else null },
        .{ .{ .en = "cycle framing saved", .de = "Zyklus-Rahmen gespeichert" }, if (new.cycles) |v| (if (v) on else off).in(l) else null },
        .{ .{ .en = "Greek names saved", .de = "Griechische Namen gespeichert" }, if (new.greek_names) |v| (if (v) on else off).in(l) else null },
        .{ .{ .en = "pantheon icons saved", .de = "Göttersymbole gespeichert" }, if (new.icons) |v| v.label(l) else null },
    };
    var out: std.ArrayList(u8) = .empty;
    for (said) |line| if (line[1]) |value| try out.print(init.arena.allocator(), "yayx: {s}: {s}\n", .{ line[0].in(l), value });
    return out.items;
}

/// The saved configuration with environment and options of this call on top.
fn forThisRun(init: std.process.Init, saved: config_mod.Config, parsed: yayx.cli.Parsed) config_mod.Config {
    var cfg = saved;
    cfg.wear(runner.drawn(init.io, parsed.theme_override orelse config_mod.envTheme(init.environ_map) orelse cfg.theme));
    if (parsed.profile_override) |p| cfg.applyProfile(p);
    if (parsed.still) cfg.applyProfile(.quiet);
    cfg.applyEnv(init.environ_map);
    if (!parsed.cycles or !parsed.banner) cfg.cycles = false;
    return cfg;
}

/// Colors only for a terminal.
fn printLines(io: Io, a: std.mem.Allocator, list: []const []const u8) !void {
    const tty = Io.File.stdout().isTty(io) catch false;
    for (list) |l| try writeStdout(io, try std.fmt.allocPrint(a, "{s}\n", .{if (tty) l else try yayx.text.plain(a, l)}));
}

fn openStream(init: std.process.Init, cfg: config_mod.Config, pixels: bool, l: Lang, args: []const []const u8, parsed: yayx.cli.Parsed, card: ?yayx.cycle.Card) !*yayx.stream.Stream {
    const full = yayx.cli.changesSystem(args) and !parsed.still and parsed.banner;
    const s = try runner.newStream(appOf(init), cfg, pixels, l, full);
    errdefer runner.closeStream(s);
    if (s.o.report) |*r| r.kind = switch (yayx.cli.runOf(args)) {
        .update => .update,
        .remove => .remove,
        .install, .query => .query,
    };
    if (!parsed.banner) return s;
    var cmd: std.ArrayList(u8) = .empty;
    try cmd.appendSlice(init.arena.allocator(), "yay");
    for (args) |a| {
        try cmd.append(init.arena.allocator(), ' ');
        try cmd.appendSlice(init.arena.allocator(), a);
    }
    const shown = try yayx.text.plain(init.arena.allocator(), cmd.items);
    try writeStdout(init.io, if (card) |c|
        try s.title(c, yayx.cycle.count(init.gpa, init.io, init.environ_map, true), shown, false)
    else
        try s.opening(shown, full, runner.pulseRests(init.environ_map)));
    return s;
}

fn race(init: std.process.Init, run_cfg: config_mod.Config, pixels: bool, l: Lang) !void {
    var cfg = run_cfg;
    cfg.cycles = true; // for the sprites
    const s = try runner.newStream(appOf(init), cfg, pixels, l, false);
    defer runner.closeStream(s);
    var racers: yayx.demo.Race = .init(s.kit);
    defer racers.deinit();
    const io = init.io;
    try writeStdout(io, try std.fmt.allocPrint(init.arena.allocator(), "\n  {s}{d}{s}\n\n", .{
        Text.in(.{ .en = "Λ YAYX — live race of all ", .de = "Λ YAYX — Live-Rennen aller " }, l),
        racers.kits.len,
        Text.in(.{ .en = " themes", .de = " Themes" }, l),
    }));
    var tmp: std.heap.ArenaAllocator = .init(init.gpa);
    defer tmp.deinit();
    for (0..yayx.demo.Race.frames) |n| {
        _ = tmp.reset(.retain_capacity);
        var x = s.ctx();
        x.a = tmp.allocator();
        try writeStdout(io, try racers.frame(x, n));
        try io.sleep(.fromMilliseconds(@intFromFloat(yayx.demo.Race.seconds * 1000)), .awake);
    }
    try writeStdout(io, Text.in(.{ .en = "\n  Keep your favorite: yayx --set-theme <name|random>\n\n", .de = "\n  Favorit behalten: yayx --set-theme <name|random>\n\n" }, l));
}

/// `$XDG_STATE_HOME/yayx/error.log`, null when its directory cannot be made.
fn errorLog(arena: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map) ?[:0]const u8 {
    const xdg = env.get("XDG_STATE_HOME") orelse "";
    const dir = if (xdg.len > 0)
        std.fmt.allocPrint(arena, "{s}/yayx", .{xdg}) catch return null
    else
        std.fmt.allocPrint(arena, "{s}/.local/state/yayx", .{env.get("HOME") orelse return null}) catch return null;
    Io.Dir.cwd().createDirPath(io, dir) catch return null;
    return std.fmt.allocPrintSentinel(arena, "{s}/error.log", .{dir}, 0) catch null;
}
