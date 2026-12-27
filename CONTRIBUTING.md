# Contributing to yayx

Thanks for taking the time. yayx is a hobby project with a single maintainer,
so a few ground rules keep things smooth for both of us.

## Before you write code

- **Bugs:** open an issue with `yayx --yayx-version`, your terminal and language,
  the steps to reproduce, and what you expected instead. If `command yay` or
  `yayx --still` behaves differently, say so. `~/.local/state/yayx/error.log` tells
  why the drawing gave up, if it did.
- **Security issues** do not belong in public issues. See [SECURITY.md](SECURITY.md).
- **Features, themes and larger changes:** open an issue first. It is cheaper to
  agree on an idea than to throw away a finished pull request.
- **Platform:** yayx is built for Arch Linux and kitty. Fixes for other terminals
  are welcome, but that is where it gets tested.

## Build and test

You need **Zig 0.17.x** (CI uses 0.17.1). The scripts need Python 3 and, where
yay is installed, bubblewrap to hide the real one. None of the tests touches pacman.

```sh
zig build test --summary all                    # unit tests
zig build golden                                # draws everything and compares it with tests/golden
zig build && zig build tools
python3 tools/pty_test.py zig-out/bin/ptytest   # breaks the drawing on purpose
python3 tools/run_test.py zig-out/bin/yayx      # every option, with stand-ins for yay and friends
python3 tools/setup_test.py zig-out/bin/yayx    # walks through the setup with keys and clicks
```

All of them run in CI on every pull request and have to pass.

`zig build golden` plays every theme, the report, the case study and the setup
with a stopped clock on a made-up machine (`tests/machine`) and checks every step,
colors and pixels included. After an intended change, `zig build golden -- update`
takes the pictures anew and `git diff tests/golden` shows what has changed.

## Pictures

The pictures of the themes live in `art/`: PNG for any image editor, and
`pixels.txt` for the pixel art. `zig build` packs them into the program.
`tools/gen_blade.py` draws the Λ blade of `mohawk-ii` (needs numpy and Pillow).

## Pull requests

- Open pull requests against `main`, one fix or feature each.
- Titles in English, short and imperative: "Fix …", "Add …".
- A fix comes with a test that fails without it.
- User-visible changes get an entry under `[Unreleased]` in
  [CHANGELOG.md](CHANGELOG.md).
- Every UI text needs English and German; the compiler insists. Shaky German gets
  polished in review.
- No dependencies beyond libc, and the stripped binary stays below 2.5 MiB.
- Keep the surrounding style and don't reformat code you didn't touch. New files
  get the SPDX header.

And the golden rule: whatever happens in the drawing, yay has to finish.

## Releases

For the maintainer. The version is in `build.zig.zon` and `src/runner.zig`, and
`[Unreleased]` in the changelog becomes `[x.y.z]`. Once that is on `main`, a tag
`vx.y.z` there builds the archive for every x86-64 processor, tries it out, signs
where it comes from and leaves a draft with the notes from the changelog. Published
releases cannot be changed, so look at the draft first. `x.y.z-rc.1` works the same
way and becomes a pre-release, good for trying out the way there.

`tools/release.sh <new directory>` builds the archive at home. With Zig 0.17.1 from
[ziglang.org](https://ziglang.org/download/) it is the same to the last byte; the one
from Arch brings another LLVM and differs a little. And
`gh attestation verify <archive> --repo mantantis/yayx` tells whether one was built here.

## License

By submitting a pull request you agree that your contribution is licensed under
the GNU GPL v3.0 or later, with the additional terms in [NOTICE.md](NOTICE.md).
