<div align="center">

<h1>
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="assets/logo-still.webp">
    <img src="assets/logo.webp" alt="YAYX on a tired phosphor screen: yay -Syu, 11 packages, 2 major jumps. Worth watching." width="720">
  </picture>
</h1>

**yay does the work. yayx makes it worth watching.**

*A stage for `yay` on Arch Linux: the plan before you say yes, the download as a landscape,
the installation as a forge, and a report of what is left to do.*

[![CI](https://github.com/mantantis/yayx/actions/workflows/ci.yml/badge.svg)](https://github.com/mantantis/yayx/actions/workflows/ci.yml)
![Status](https://img.shields.io/badge/status-early-orange)
![Zig](https://img.shields.io/badge/Zig-0.17-f7a41d?logo=zig&logoColor=white)
![Platform](https://img.shields.io/badge/platform-Arch%20Linux-1793D1?logo=archlinux&logoColor=white)
![Best in kitty & Ghostty](https://img.shields.io/badge/best%20in-kitty%20%7C%20Ghostty-informational)
![License](https://img.shields.io/badge/license-GPL--3.0--or--later-blue)

</div>

<p align="center">
  <a href="assets/demo.webp"><picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="assets/film-mohawk-ii-still.webp">
    <img src="assets/film-mohawk-ii.webp" alt="mohawk-ii: the Λ blade grows package by package until all 11 are installed" width="49%">
  </picture></a>
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="assets/film-matrix-still.webp">
    <img src="assets/film-matrix.webp" alt="matrix: a white rabbit runs along the bar and jumps down its hole, and the rain turns into the new kernel version" width="49%">
  </picture><br>
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="assets/film-railgun-still.webp">
    <img src="assets/film-railgun.webp" alt="railgun: every package is a shot onto its real size, major updates in pink" width="49%">
  </picture>
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="assets/film-crt84-still.webp">
    <img src="assets/film-crt84.webp" alt="crt84: a diskette is written, then the amber PC boots the new kernel from it" width="49%">
  </picture>
</p>

<p align="center">
  <sub>Four of eight themes: <code>mohawk-ii</code>, <code>matrix</code>, <code>railgun</code>, <code>crt84</code>. Click the first one for <a href="assets/demo.webp">a whole run</a>.</sub>
</p>

> **Early days.** yayx is young and in daily use on exactly one Arch laptop so far.
> It is built to get out of the way when something goes wrong, and that is tested.
> `yay` and `pacman` themselves are never touched.

## What is yayx?

yayx is a wrapper around [yay](https://github.com/Jguer/yay), the AUR helper. You type
`yay` as always. yayx starts the real `/usr/bin/yay` in a terminal of its own, reads
along and draws what happens. Your answers and your Ctrl+C reach yay unchanged, and
its exit status comes back to you.

- **Before you say yes:** every package with its old and new version, sorted by
  what it is, major jumps marked, and a hint if you will have to reboot or log in again.
- **While it runs:** downloads, installation and hooks as one picture instead of
  three hundred lines.
- **Afterwards:** what yay mentioned in passing and you would have scrolled past.
  Pending `.pacnew` files, orphans, full caches, packages flagged out of date. It
  suggests the command and never runs it.

yayx stands on its own. In time it will also be an optional module of ARKHE, a Hyprland
desktop in the making.

## On stage

An upgrade has a plot: a plan, a delivery, some heavy work and a mess to clean up. yay
tells it all in one voice. yayx gives every part a picture of its own:

| | |
|---|---|
| **Manifest** | The plan, before you say yes. |
| **Download graph** | All downloads as one curve instead of a dozen bars fighting for the last line. In `mohawk-ii` it is the mountain. |
| **Mosaic** | One dot per package, lit once it is installed. In `mohawk-ii` the packages forge the Λ blade instead. |
| **AUR builds** | `LOAD`, `CHECK`, `UNPACK`, `BUILD` and `PACK` instead of forty lines of makepkg. What a compiler says is left alone. |
| **Hook stage** | The part after “done” that takes the longest: initramfs, DKMS modules, Secure Boot signatures, snapshots. |
| **Report** | What is left for you, with the command for it. It has a memory: news is marked, what you settled is crossed out once, and if nothing changed it is a single line. |
| **Picture tube** | The screen of 1984. It warms up over the first lines while yay is already at work, and goes dark at the end. A failed run tears the picture. Pure ceremony, off by default. |

Three profiles bundle them:

- **`quiet`**: heads and bars.
- **`standard`**: the picture a theme is made for, everything but the ceremony. This is the default, and what you see on this page.
- **`cinema`**: all of it, tube included.

And the tube, for those who still know the smell of dust on warm glass:

<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="assets/tube.webp">
    <img src="assets/tube-film.webp" alt="The picture tube of the cinema profile: YAYX lights up over a run and goes dark at the end. A failed run tears the picture and leaves SIGNAL LOST beside a broken test card that reads 409 Conflict, and with nothing to do the test card is whole" width="880">
  </picture>
</p>

## The golden rule

An upgrade is a bad moment for a pretty program to crash. So:

- If the drawing fails, yay keeps running, plain and undisturbed. Errors, panics,
  segmentation faults and stack overflows are provoked on purpose in every CI run;
  yay finishes every time.
- In pipes and scripts yayx steps aside and becomes yay (`exec`).
- An option of yayx never reaches yay, and a slip like `--setpu` gets a “did you
  mean”. A leftover bare `yay` would upgrade the system.
- yayx never goes online.

## Root, sudo and your password

Run yayx as yourself, never with `sudo`; as root it refuses to work. It has no special
rights and wants none.

- **The prompt is sudo's own.** When yay needs root, it calls `sudo`, exactly as it
  does without yayx.
- **Your keystrokes pass through.** yayx sits between your keyboard and yay, so the
  password comes by as well. It is never stored and never logged, it is wiped from
  memory once handed on, and yayx leaves no core dumps while yay runs. Better to
  check than to trust: it all happens in [`src/pty.zig`](src/pty.zig).
- **sudo may ask again.** It remembers you per terminal, and yay gets one of its own
  here. The password you typed a minute ago next door does not count.

## Themes

`mohawk-ii` is the default and the house style: one continuous drawing from the first
sync to the last hook. Downloads pile up as a mountain of light, every installed
package adds to the Λ blade, and pink appears only where you should look twice.

<p align="center">
  <img src="assets/mohawk-ii.webp" alt="mohawk-ii in the middle of an upgrade: the finished download mountain and the half-forged blade at package 8 of 11" width="880">
</p>

Seven more come along, and `random` draws lots. `matrix` is a film of its own: code rain
with a white rabbit in it. `umbra` keeps a file on the big one of every run: a black sun
whose corona is the history of that package from your own `pacman.log`, one ray per
update, and whose ring is what is left to do. It knows how many updates came before,
whether a reboot is due and when the next one is likely to come. `nachleuchten` leaves
the shutter open for the whole run and shows where the time went: downloads, checks and
hooks are arcs of light on an axis of seconds, the longer, the higher. A dashed line
marks where a hook usually comes down, from your own `pacman.log`, and at the end the
worst offenders are called by name. `railgun` is a 1984 fire control computer on amber
phosphor: downloads charge a bank of capacitors over an oscilloscope, and every package
arcs onto its real size in KiB/MiB on a logarithmic firing table. In `thermoptik` heat
is the cloak: downloads melt the mark of your system until nothing can be made out, and
every package lets the new one set, line by line. And `crt84` is an amber PC of 1984
that counts your real memory before it starts: downloads go to a 5¼-inch diskette that
turns as fast as your line is, every package gets sectors as large as it is, and the
kernel belongs to track 0. The hooks verify it track by track, and then the machine
starts from it. If the run fails, there is a sector it cannot read. In kitty and Ghostty
they are drawn with real pixels (animations and the picture tube need Ghostty 1.4+);
other terminals, and anything inside tmux, get blocks, Braille and text.

<details>
<summary>There is also one with a yak.</summary>

`arcade`: it eats your packages. Segfault, Race, Leak and Deadlock get in its way
until it finds the coffee.

<p align="center">
  <img src="assets/arcade.webp" alt="The arcade theme: pixel yaks eat their way through the downloads, past coffee cups and four bugs" width="880">
</p>

</details>

## Setup

`yayx --setup` looks like a BIOS, except that you may enjoy it. Every theme plays a
whole upgrade before you choose it, and nothing is saved without a list of what changes.
Keyboard and mouse, English and German.

<p align="center">
  <img src="assets/setup.webp" alt="The setup utility with live previews of all themes" width="880">
</p>

## Installation

You need `yay`, obviously, on x86-64. Download the archive and `SHA256SUMS` from the
[latest release](https://github.com/mantantis/yayx/releases/latest) into an empty
directory, and there:

```sh
sha256sum --check SHA256SUMS
tar -xzf yayx-*-x86_64-linux.tar.gz
install -Dm755 yayx-*-x86_64-linux/yayx ~/.local/bin/yayx
```

It needs no `sudo` and stays in your home directory. If your shell cannot find
`yayx` afterwards, `~/.local/bin` is not in your `PATH`; Arch leaves that to you. In
`~/.zshrc` or `~/.bashrc`:

```sh
export PATH="$HOME/.local/bin:$PATH"
```

Try it without touching the system:

```sh
yayx --demo
yayx --setup
```

If you like it, let `yay` start it, in the same file:

```sh
alias yay=yayx
```

`command yay` is still the plain one.

- **Worth having:** `sudo pacman -S pacman-contrib`. The report uses its `pacdiff` to
  find forgotten `.pacnew` files, and suggests its `paccache` against a full cache.
- **Updating:** the same three lines with the new archive. yayx does not look for new
  versions; GitHub tells you with *Watch → Custom → Releases*.
- **Checking where it comes from:** `gh attestation verify yayx-*.tar.gz --repo mantantis/yayx`
  confirms that GitHub built the archive from the code you see here.
- **Getting rid of it:** delete the alias, the binary, `~/.config/yayx` and
  `~/.local/state/yayx`.

### Building it yourself

For what is newer than the latest release, or because you would rather. This takes
**Zig 0.17**:

```sh
sudo pacman -S --needed git zig
git clone https://github.com/mantantis/yayx.git
cd yayx
zig build --prefix ~/.local    # installs ~/.local/bin/yayx
```

The first build takes about two minutes, on older machines longer.

- **Updating:** `git pull && zig build --prefix ~/.local` in the cloned directory.
- **Arch has moved on to a newer Zig?** yayx says so when you build it. Until it has
  caught up, Zig 0.17.1 from [ziglang.org](https://ziglang.org/download/) does the job.
- **Getting rid of it** then includes the cloned directory and Zig's cache in `~/.cache/zig`.

## Beyond the upgrade

| | |
|---|---|
| `yayx --report` | The table from the end of the last run. It remembers what it told you, marks what is new or resolved, and shrinks to one line when nothing changed. |
| `yayx --case [package\|topic] [days]` | Something has been crashing? Holds the crashes in your journal against the upgrade history, grades the leads and describes a way back. Closeness in time is a lead, not a proof. |
| `yayx --demo-all` | Races the bars of all themes. |
| `yayx --profile quiet\|standard\|cinema` | How much stage you want, for this run. The setup keeps it for good. |
| `yayx --still` | Headers and bars, nothing else: no plan, no stages, no report. |

`yayx --yayx-help` knows the rest.

## Good to know

- **Settings** live in `~/.config/yayx/config`, plain `key = value`. Your comments
  survive the setup, and the file may be a link into your dotfiles. What the report
  and the case study remember is in `~/.local/state/yayx`.
- **For a single call** there are `YAYX_THEME`, `YAYX_TUBE` and
  `YAYX_STILL`. `YAYX_PULSE=still` keeps the 30-day line in the head from moving.
- **Languages:** yayx understands yay and pacman in English and German. In other
  languages everything still runs, with less to look at.
- **Terminals:** Full pixel graphics work in kitty and Ghostty (1.4+ for animations
  and the picture tube; older Ghostty versions still draw static pictures). Everywhere
  else, and inside `tmux`, yayx falls back to blocks, Braille and text.
- **Colors:** `mohawk-ii` has a palette of its own and follows ICHOR, the color
  tokens of the ARKHE desktop, if there are any. The other themes bring their own, too;
  next to the illogical-impulse dotfiles they follow the terminal colors generated there.

## Roadmap

- `--chronicle`: the history of your upgrades, as something you want to read
- An AUR package, so that updates come by themselves, as soon as the AUR takes new accounts again
- After that, `paru`: same show, different engine

## Building and testing

```sh
zig build test      # unit tests
zig build golden    # draws everything and compares it, step by step and to the pixel
```

Want to help? See [CONTRIBUTING.md](CONTRIBUTING.md).

## Credits

Idea & design: **Mausmann**. Built with Claude Code & Antigravity.
Nothing would happen here without [yay](https://github.com/Jguer/yay) and pacman.
yayx is an independent project and not affiliated with yay or Arch Linux.

<p align="center">
  <a href="https://ko-fi.com/mausmann" title="Buy me a coffee on Ko-fi"><img src="assets/kofi.webp" alt="This program is free. Its author runs on coffee. Proceed with coffee? [Y/n]" width="420"></a>
</p>

## License

`Copyright (C) 2026 Mausmann` · [GNU GPL v3.0 or later](LICENSE), with additional
terms under section 7 (see [`NOTICE.md`](NOTICE.md)).

Free as in freedom: read it, bend it, share it. Forks get their own name, keep
the credits and tip their hat to the original: “Based on yayx by Mausmann”.
Distributions may ship it as yayx, patches for packaging and fixes included.
