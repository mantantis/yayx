# Changelog

All notable changes to yayx are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and yayx uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.3.0] - 2026-12-31

Less theater, more truth. `umbra` keeps a file on the big one of every run, `nachleuchten` calls out what kept you waiting, and the white rabbit finally runs. Follow it.

### Added
- Effects for `nachleuchten`: usual time, a dashed line to where the hook at work comes down on other days, and what took longest, with name, seconds and share below its arc. Both are on by default. In the config they are `nachleuchten_usual` and `nachleuchten_names`.
- Effects for `umbra`: earlier updates, diamond ring and exit status, all on by default. In the config they are `umbra_history`, `umbra_diamond` and `umbra_exit`.

### Changed
- Theme `nachleuchten` is drawn anew and shows where the time went: the whole run on one axis of seconds, every download, check, hook and AUR build an arc of light that is wider and higher the longer it took, every package a needle as high as it is large. Waiting for your answer does not count. There is no opening any more, and the picture comes to rest within a second.
- Theme `boss-hp` is now called `umbra`, is drawn anew and answers what the big one is and how much of it is left: a black sun with a file beside it. Every ray of the corona is an earlier update of that package from pacman's log, the ring is what is left to download, install and run, piece by piece. The file has versions, size, how often the package was here and how many days usually lie between, and at the end whether a reboot is due. There is no opening any more, and the picture comes to rest within a second. A failed run leaves a crack in the ring, with exit status, reason and the version that stays installed. The old name still works, in the config, in `YAYX_THEME` and with `--theme`, and the next save writes the new one.
- The white rabbit of `matrix` is much smaller, four rows instead of twenty-one, and looks like a real one: white where there is light, code where there is not, in real pixels in kitty and Ghostty and in Braille elsewhere. It runs along the bar, to the right with the packages and back with the hooks, sits down when one takes longer, and at the end goes down its hole. The picture takes eleven rows instead of twenty-one.
- The setup and `--themes` say what `railgun` and `nachleuchten` measure: both draw arcs, one for size, the other for time.

### Removed
- The town, the tunnel and the motorcycle of `nachleuchten`, and with them `nachleuchten_paint`, `nachleuchten_tunnel`, `nachleuchten_slide`, `nachleuchten_rain` and `nachleuchten_traffic`. In an old config they are ignored.
- The demon, the knight and the large words of `boss-hp`, and with them `boss_hp_gate`, `boss_hp_phase`, `boss_hp_felled`, `boss_hp_death`, `boss_hp_phantoms` and `boss_hp_messages`. In an old config they are ignored.

## [0.2.0] - 2026-12-29

Six themes drawn anew, AUR builds as part of the picture in every theme, and real pixel graphics in Ghostty.

### Added
- Theme `crt84`: an amber PC of 1984. It counts your real memory, writes the downloads to a 5¼-inch diskette that turns as fast as your connection is, and lists every package under a name of eight characters, with sectors as large as it is. A new kernel takes over the screen when it gets track 0, the hooks verify the diskette, and then the machine starts from it. A failed run ends at a sector that cannot be read.
- Effects for `crt84`: memory test, boot sector, restart and the name on the screen, all on by default. In the config they are `crt84_memory`, `crt84_sector`, `crt84_reboot` and `crt84_logo`.
- AUR builds in every theme: instead of forty lines of makepkg per package there are `LOAD` with a real progress bar for aria2, curl and git, `CHECK`, `UNPACK`, `BUILD` and `PACK`. What a compiler prints still goes through untouched, warnings stay, and when sources or packaging fail, all the lines come back. In the themes with a finale, one line sums up what was installed before a build, and the finale at the very end counts everything together.
- Tab "Effects" in the setup, in place of "Tube": what the chosen theme can do on top of its picture, each with a switch and a preview.
- Effects for `matrix`: white rabbit, cloudburst and shock wave, on by default, and lightning, frozen time, rockets and two pills. Profile `cinema` has all of them, `quiet` none. In the config they are `matrix_rabbit`, `matrix_burst`, `matrix_wave`, `matrix_bolts`, `matrix_freeze`, `matrix_rockets` and `matrix_pills`.
- Effects for `nachleuchten`: light painting, tunnel and late braking, on by default, and rain and oncoming traffic. In the config they are `nachleuchten_paint`, `nachleuchten_tunnel`, `nachleuchten_slide`, `nachleuchten_rain` and `nachleuchten_traffic`.
- Effects for `boss-hp`: fog gate, second form, "boss felled" and "YOU DIED", on by default, and phantoms and messages. In the config they are `boss_hp_gate`, `boss_hp_phase`, `boss_hp_felled`, `boss_hp_death`, `boss_hp_phantoms` and `boss_hp_messages`.
- Effects for `railgun`: range rings, on by default, and MRSI salvo and Mach cones. In the config they are `railgun_rings`, `railgun_mrsi` and `railgun_mach`.
- Effects for `thermoptik`: cold start, heat wave, snap and the real CPU temperature, all on by default. In the config they are `thermoptik_cold`, `thermoptik_flare`, `thermoptik_snap` and `thermoptik_sensor`.
- Native Ghostty support: real pixel graphics in Ghostty, full animations and the picture tube from Ghostty 1.4+, `--setup-window` fallback, and OSC 11 terminal background matching so the picture tube blends seamlessly on non-black terminal themes.

### Changed
- Theme `matrix` is drawn anew: code rain as dense as the download is fast, package names that decode as they arrive, and a white rabbit in the rain that every package makes clearer. The hooks run beside it, and at the end it leaves through its hole.
- Theme `nachleuchten` is drawn anew, as one long exposure: every download is a tail light on the road, the skyline is the speed of the download, every installed package lights windows, the hooks are the lamps of a tunnel, and at the end a motorcycle brakes under the new kernel version.
- Theme `boss-hp` is drawn anew, as a fight under an eclipse: the most important package gives the boss its name, downloads are spears, packages strikes, and the hooks wake its second form. What is left to do is its health. After a failed run it says "YOU DIED", with the reason below.
- Theme `railgun` is drawn anew, as a 1984 fire control computer on amber phosphor: downloads charge a bank of capacitors over an oscilloscope, every package arcs onto its real size in KiB/MiB on a logarithmic firing table with live package telemetry beside it, and every hook draws a range ring. What remains at the end is the diagram of that run.
- Theme `thermoptik` is drawn anew: heat is the cloak. Your system stands there cold, downloads melt it line by line like a raster effect of 1984, a line of light looks for it while pacman checks, and every installed package lets the new one set from its feet to its top. It has the picture tube now instead of an episode, and no kanji.

- What pacman says in passing stands below the words of the phases, in every theme but `arcade`, and `crt84` asks its questions behind `A>`.

### Fixed
- When a mirror fails to deliver package files (`failed to retrieve some files`), the failure screen names the silent mirrors instead of a generic error.
- When every database is up to date and there is nothing to do, the line for that shows up with a real pacman too, not only in the demo.
- Names of hooks are no longer cut off while there is room for them in the line, in every theme.
- makepkg's lines no longer carry a stray "B", and those of a build after the hooks are drawn like the others again. The color reset of makepkg, `ESC ( B`, was not recognized.

### Removed
- Themes `mohawk`, `katana`, `konsens` and `synchro`, and with the last one the episodes and the kanji. A config that still names one of them gets `mohawk-ii`.

## [0.1.0] - 2026-12-27

The first release.

### The run
- Theme `mohawk-ii`, the default: manifest, download mountains, Λ blade, hook stage and update pulse in one drawing, as kitty pixels or Braille, with a palette of its own or from ICHOR.
- Ten classic themes: `mohawk`, `arcade`, `railgun`, `katana`, `boss-hp`, `matrix`, `synchro`, `thermoptik`, `konsens`, `nachleuchten`, and `random`. Pixel sprites in kitty, text elsewhere.
- `arcade` has a cast of its own: a yak eats the packages, Segfault, Race, Leak and Deadlock get in its way, and coffee turns them over.
- Profiles `quiet`, `standard` and `cinema`. `standard`, the default, follows the theme: `mohawk-ii` draws downloads and installation as one picture, the others show their bars.
- The picture tube (`--tube on`, or profile `cinema`): it lights up before a run while yay already works underneath, collapses into the head and goes dark into the closing line. A failed run tears the picture and leaves `SIGNAL LOST` beside a broken test card that names the reason, from `404 Not Found` to `423 Locked`. With nothing to do there is a test card, too. A question or a key ends it early. The kanji themes tell an episode instead, with title card, transition and preview.
- Reads yay and pacman in English and German.

### Around it
- End-of-run report with a memory, after every run and with `--report`.
- Case study `--case`: crashes against the upgrade history, by package or topic, with graded leads and a described way back. Crashes are noted after every run that changes the system, before the journal forgets them.
- Setup `--setup`: themes, tube, features and info, with mouse, help and live previews drawn by the same code as a real run. `--setup-window` opens it in a kitty window of its own.
- `--demo` plays a sample upgrade and changes nothing, `--demo-all` races the bars of all themes.
- English and German everywhere, switchable while the setup is open.
- Ready-made for every x86-64 processor, with a checksum and a signed proof of where it was built. Nobody needs Zig anymore.
- Distributions and the AUR may package yayx under its own name and logo, even with patches for packaging and fixes (NOTICE, 4 d).

### Safety
- Failures while drawing (errors, panics, fatal signals) never reach yay: the run continues unadorned and the cause goes to `~/.local/state/yayx/error.log`.
- The same goes for a drawing that does not come to an end, and for a failure before yay has started: then yay takes the place of yayx.
- A long paste while yay is not reading no longer brings both to a halt.
- A line without end gets through as it comes, instead of slowing everything down.
- Nothing gets lost on a terminal that another program has left in non-blocking mode.
- `yay … 2>file` works as without yayx: errors go to the file and not to the screen.
- A setting in front of a command (`yay --tube on -Syu`) is kept, and the command runs. It runs even if the setting cannot be kept.
- Behind `--` everything belongs to yay, even a name that looks like an option of yayx.
- Saving leaves comments and unknown lines of the configuration alone, and a link to a file elsewhere stays a link.
- `--sync --refresh --sysupgrade` gets the full picture like `-Syu`, and so does `yay --noconfirm`, which upgrades as well.
- The memory of the report and of the crashes in `~/.local/state/yayx` is readable by its owner only. `error.log` starts over beyond 64 KB.
- pacman takes the names the report asks about as names, whatever they look like.
- The program is position-independent (PIE).
- Options of yayx never reach yay. Wrong values are turned down, and a name that is one letter off gets a “did you mean”.
- Pagers and editors have the terminal to themselves: while `less`, `delta` or `vim` shows a diff or a PKGBUILD, yayx draws nothing and changes nothing.
- Without yay, yayx says so and leaves it at that. A link named `yay` that leads back to yayx does not count as one.
- As root yayx refuses to work and saves nothing.
- The programs the report asks have no access to yay's terminal.
- `SIGTERM`, `SIGHUP`, `SIGINT` and `SIGQUIT` are handed on to yay. Typed input is wiped from memory after forwarding, and yayx leaves no core dumps while yay runs.
- `zig build golden` compares everything yayx draws, step by step, with `tests/golden`.
