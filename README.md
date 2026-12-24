<div align="center">

<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo-dark.svg">
    <img src="assets/logo-light.svg" alt="yayx" width="420">
  </picture>
</h1>

**yay does the work. yayx makes it worth watching.**

*A stage for `yay` on Arch Linux: the plan before you say yes, the download as a landscape,
the installation as a forge, and a report of what is left to do.*

[![CI](https://github.com/mantantis/yayx/actions/workflows/ci.yml/badge.svg)](https://github.com/mantantis/yayx/actions/workflows/ci.yml)
![Status](https://img.shields.io/badge/status-early-orange)
![Zig](https://img.shields.io/badge/Zig-0.17-f7a41d?logo=zig&logoColor=white)
![Platform](https://img.shields.io/badge/platform-Arch%20Linux-1793D1?logo=archlinux&logoColor=white)
![Best in kitty](https://img.shields.io/badge/best%20in-kitty-informational)
![License](https://img.shields.io/badge/license-GPL--3.0--or--later-blue)

</div>

<p align="center">
  <img src="assets/demo.webp" alt="A system upgrade in yayx: manifest, download mountains, the forged blade, hooks and the report" width="880">
</p>

> **Early days.** yayx is young and in daily use on exactly one Arch laptop so far.
> It is built to get out of the way when something goes wrong, and that is tested.
> `yay` and `pacman` themselves are never touched.

## What is yayx?

You type `yay` as always. yayx starts the real `/usr/bin/yay` in a terminal of its
own, reads along and draws what happens. Your answers, your password and your
Ctrl+C go straight to yay, and its exit status comes back to you.

- **Before you say yes:** every package with its old and new version, sorted by
  what it is, major jumps marked, and a hint if you will have to reboot or log in again.
- **While it runs:** downloads, installation and hooks as one picture instead of
  three hundred lines.
- **Afterwards:** what yay mentioned in passing and you would have scrolled past.
  Pending `.pacnew` files, orphans, full caches, packages flagged out of date. It
  suggests the command and never runs it.

## The golden rule

An upgrade is a bad moment for a pretty program to crash. So:

- If the drawing fails, yay keeps running, plain and undisturbed. Errors, panics,
  segmentation faults and stack overflows are provoked on purpose in every CI run;
  yay finishes every time.
- In pipes and scripts yayx steps aside and becomes yay (`exec`).
- An option of yayx never reaches yay, not even a misspelled one. A leftover bare
  `yay` would upgrade the system.
- Typed input is wiped from memory after it has been handed on. yayx never goes online.

## Themes

`mohawk-ii` is the default and the house style: one continuous drawing from the first
sync to the last hook. Downloads pile up as a mountain of light, every installed
package adds to the Λ blade, and pink appears only where you should look twice.

<p align="center">
  <img src="assets/mohawk-ii.webp" alt="mohawk-ii in the middle of an upgrade: the finished download mountain and the half-forged blade at package 8 of 11" width="880">
</p>

Ten more come along, each with bars of its own, and `random` draws lots. In kitty
they are drawn with real pixels; other terminals get Braille and text.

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

You need **Zig 0.17.x**, and `yay`, obviously.

```sh
git clone https://github.com/mantantis/yayx.git
cd yayx
zig build --prefix ~/.local    # installs ~/.local/bin/yayx
```

Try it without touching the system:

```sh
yayx --demo
yayx --setup
```

If you like it, let `yay` start it. In `~/.zshrc` or `~/.bashrc`:

```sh
alias yay=yayx
```

`command yay` is still the plain one. To get rid of yayx, delete the alias, the
binary, `~/.config/yayx` and `~/.local/state/yayx`. That is all there is.

## Beyond the upgrade

| | |
|---|---|
| `yayx --report` | The table from the end of the last run. It remembers what it told you, marks what is new or resolved, and shrinks to one line when nothing changed. |
| `yayx --case [package\|topic] [days]` | Something has been crashing? Holds the crashes in your journal against the upgrade history, grades the leads and describes a way back. Closeness in time is a lead, not a proof. |
| `yayx --demo-all` | Races the bars of all themes. |
| `yayx --profile quiet\|standard\|cinema` | How much stage you want, for this run. |
| `yayx --still` | The same picture without the movement. |

`yayx --yayx-help` knows the rest.

## Good to know

- **Settings** live in `~/.config/yayx/config`, plain `key = value`. What the report
  and the case study remember is in `~/.local/state/yayx`.
- **For a single call** there are `YAYX_THEME`, `YAYX_CYCLES`, `YAYX_PANTHEON`,
  `YAYX_ICONS` and `YAYX_STILL`.
- **Languages:** yayx understands yay and pacman in English and German. In other
  languages everything still runs, with less to look at.
- **The Greek** behind the phases is the pantheon on duty: Hermes fetches, Themis
  checks, Hestia installs. `--pantheon off` sends them home.
- **Colors:** `mohawk-ii` has a palette of its own and follows ICHOR, the color
  tokens of the ARKHE desktop, if there are any. The other themes follow your terminal.

## Roadmap

- `--chronicle`: the history of your upgrades, as something you want to read
- A first release and an AUR package

## Building and testing

```sh
zig build test      # unit tests
zig build golden    # draws everything and compares it, step by step and to the pixel
```

Want to help? See [CONTRIBUTING.md](CONTRIBUTING.md).

## Credits

Idea & design: **Mausmann**. Built with Claude Code & Antigravity.
yayx is part of ARKHE, a desktop in the making, and runs happily without it.
Nothing would happen here without [yay](https://github.com/Jguer/yay) and pacman.
yayx is an independent project and not affiliated with yay or Arch Linux.

<p align="center">
  <a href="https://ko-fi.com/mausmann" title="Buy me a coffee on Ko-fi"><img src="assets/kofi-top.svg" alt="Like yayx? Buy me a coffee on Ko-fi"><br><img src="assets/kofi.webp" alt="A punk rat with a turquoise mohawk glances into its coffee mug and winks" height="148"><br><img src="assets/kofi-bottom.svg" alt="Proceed with coffee? [Y/n]"></a>
</p>

## License

`Copyright (C) 2026 Mausmann` · [GNU GPL v3.0 or later](LICENSE), with additional
terms under section 7 (see [`NOTICE.md`](NOTICE.md)).

Free as in freedom: read it, bend it, share it. Forks get their own name, keep
the credits and tip their hat to the original: “Based on yayx by Mausmann”.
