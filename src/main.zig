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
    \\  --no-tube              Without the picture tube
    \\  --no-banner            Without head and picture tube
    \\  --sprites, --no-sprites
    \\                         Force pictures on or off
    \\
    \\Saved:
    \\  --set-theme <name>     Default theme
    \\  --set-lang <auto|en|de> Default UI language
    \\  --tube <on|off>        Picture tube before and after a run
    \\
    \\Environment, for one call: YAYX_THEME, YAYX_TUBE, YAYX_STILL.
    \\YAYX_PULSE=still keeps the 30-day line from moving.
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
    \\  --no-tube              Ohne Bildröhre
    \\  --no-banner            Ohne Kopf und Bildröhre
    \\  --sprites, --no-sprites
    \\                         Bilder erzwingen oder abschalten
    \\
    \\Dauerhaft:
    \\  --set-theme <name>     Standard-Theme
    \\  --set-lang <auto|en|de> Standard-Sprache
    \\  --tube <on|off>        Bildröhre vor und nach einem Lauf
    \\
    \\Umgebung, für einen Aufruf: YAYX_THEME, YAYX_TUBE, YAYX_STILL.
    \\Mit YAYX_PULSE=still ruht die 30-Tage-Linie.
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

    const spoken: lang_mod.Setting = parsed.lang_override orelse parsed.save.language orelse cfg.language;
    const active_lang: Lang = spoken.resolve(sys_lang);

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
    if (parsed.action != .help and parsed.action != .version and yayx.pty.privileged()) {
        writeStderr(io, Text.in(.{
            .en = "yayx: not as root. Run it as yourself; yay asks for your password when it needs root.\n",
            .de = "yayx: Nicht als root. Starte es als normaler Benutzer, yay fragt selbst nach dem Passwort, wenn es root braucht.\n",
        }, active_lang));
        std.process.exit(1);
    }
    if (parsed.save.any()) {
        if (saveChanges(init, &cfg, parsed, sys_lang)) |said| {
            // when yay runs, stdout is for what yay has to say
            if (parsed.action == .run_yay) writeStderr(io, said) else try writeStdout(io, said);
        } else |err| {
            writeStderr(io, try std.fmt.allocPrint(arena, "{s}: {s}\n", .{
                Text.in(.{ .en = "yayx: could not save the settings", .de = "yayx: Einstellungen ließen sich nicht speichern" }, active_lang),
                @errorName(err),
            }));
            if (parsed.action == .save) std.process.exit(1);
        }
    }
    if (config_mod.envBool(env, "YAYX_STILL") orelse false) parsed.still = true;
    const run_cfg = forThisRun(init, cfg, parsed);
    const base_gfx: runner.Graphics = if (parsed.pixels_override) |on|
        .{ .pictures = on, .animations = on }
    else
        runner.graphics(env);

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
        .setup => try yayx.setup.run(app, cfg, sys_lang, if (parsed.lang_override) |v| v.resolve(sys_lang) else null, withBackground(base_gfx)),
        .setup_window => {
            yayx.setup.openWindow(.{ .a = arena, .h = .{ .io = io, .env = env }, .l = active_lang }) catch {};
            writeStderr(io, Text.in(.{ .en = "yayx: --setup-window needs kitty or ghostty.\n", .de = "yayx: --setup-window braucht kitty oder ghostty.\n" }, active_lang));
            std.process.exit(2);
        },
        .report => {
            try printLines(io, arena, try yayx.report.fromMemory(runner.tableView(app, run_cfg, active_lang), .{ .io = io, .env = env }));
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
            const yay = try yayx.pty.findYay(arena, env.get("PATH") orelse "") orelse {
                writeStderr(io, Text.in(.{
                    .en = "yayx: yay is not installed, and without it there is nothing to see. Get it here: https://github.com/Jguer/yay\n",
                    .de = "yayx: yay ist nicht installiert, und ohne yay gibt es nichts zu sehen. Hier entlang: https://github.com/Jguer/yay\n",
                }, active_lang));
                std.process.exit(127);
            };
            if (!yayx.pty.interactive()) std.process.exit(yayx.pty.execRaw(arena, yay, args));
            const how: yayx.pty.Options = .{ .lang = active_lang, .error_log = errorLog(arena, io, env) };
            yayx.pty.standBy(arena, yay, args, how) catch {};
            const card = if (run_cfg.tube and yayx.theme.kanji(run_cfg.theme)) yayx.episode.cardFor(arena, args) catch null else null;
            const stream = openStream(init, run_cfg, withBackground(base_gfx), active_lang, args, parsed, card) catch null;
            const code = yayx.pty.run(arena, yay, args, .{ .stream = stream, .lang = how.lang, .error_log = how.error_log });
            if (stream) |s| if (card != null and !s.broken) {
                if (s.forecast(code, yayx.pty.clock())) |end| yayx.pty.toScreen(end) else |_| {}
            };
            if (yayx.cli.changesSystem(args)) yayx.case.remember(arena, .{ .io = io, .env = env });
            if (stream) |s| runner.closeStream(s);
            if (code != 0) std.process.exit(code);
        },
        .demo => _ = try runner.playDemo(app, run_cfg, withBackground(base_gfx), active_lang, parsed.banner, false),
        .demo_all => try race(init, run_cfg, base_gfx, active_lang),
    }
}

fn withBackground(gfx: runner.Graphics) runner.Graphics {
    var out = gfx;
    if (out.pictures) out.bg = yayx.pty.background() orelse .black;
    return out;
}

fn appOf(init: std.process.Init) runner.App {
    return .{ .gpa = init.gpa, .arena = init.arena.allocator(), .io = init.io, .env = init.environ_map };
}

/// Keeps new settings; returns what to say about them.
fn saveChanges(init: std.process.Init, cfg: *config_mod.Config, parsed: yayx.cli.Parsed, sys_lang: Lang) ![]const u8 {
    const new = parsed.save;
    if (new.theme) |v| cfg.wear(v);
    if (new.language) |v| cfg.language = v;
    if (new.tube) |v| cfg.tube = v;
    try config_mod.save(init.gpa, init.io, init.environ_map, cfg.*);

    const spoken: lang_mod.Setting = new.language orelse parsed.lang_override orelse cfg.language;
    const l = spoken.resolve(sys_lang);
    const on: Text = .{ .en = "on", .de = "an" };
    const off: Text = .{ .en = "off", .de = "aus" };
    const said = [_]struct { Text, ?[]const u8 }{
        .{ .{ .en = "theme saved", .de = "Theme gespeichert" }, if (new.theme) |v| v.keyName() else null },
        .{ .{ .en = "language saved", .de = "Sprache gespeichert" }, if (new.language) |v| v.label(l) else null },
        .{ .{ .en = "picture tube saved", .de = "Bildröhre gespeichert" }, if (new.tube) |v| (if (v) on else off).in(l) else null },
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
    if (!parsed.tube or !parsed.banner) cfg.tube = false;
    return cfg;
}

/// Colors only for a terminal.
fn printLines(io: Io, a: std.mem.Allocator, list: []const []const u8) !void {
    const tty = Io.File.stdout().isTty(io) catch false;
    for (list) |l| try writeStdout(io, try std.fmt.allocPrint(a, "{s}\n", .{if (tty) l else try yayx.text.plain(a, l)}));
}

fn openStream(init: std.process.Init, cfg: config_mod.Config, gfx: runner.Graphics, l: Lang, args: []const []const u8, parsed: yayx.cli.Parsed, card: ?yayx.episode.Card) !*yayx.stream.Stream {
    const full = yayx.cli.changesSystem(args) and !parsed.still and parsed.banner;
    const s = try runner.newStream(appOf(init), cfg, gfx, l, full);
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
    yayx.pty.toScreen(if (card) |c|
        try s.title(c, yayx.episode.count(init.gpa, init.io, init.environ_map, true), shown, false)
    else
        try s.opening(shown, full, runner.pulseRests(init.environ_map), yayx.pty.clock()));
    return s;
}

fn race(init: std.process.Init, run_cfg: config_mod.Config, gfx: runner.Graphics, l: Lang) !void {
    var cfg = run_cfg;
    cfg.theme = .arcade; // any theme with sprites will do
    const s = try runner.newStream(appOf(init), cfg, gfx, l, false);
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
