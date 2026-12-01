"""Checks the places where this app keeps a copy of the Virtual Dyno on purpose, so the copies can't drift unnoticed.

    python tools/check_drift.py /path/to/virtual-dyno     (a full clone of syntaxless/virtual-dyno, with history)

Fails (exit 1) when:
- App/Resources/Dyno/index.html is not exactly the dyno's index.html at the commit in App/Resources/Dyno/VERSION
  (someone edited the bundled copy by hand; rebundle with tools/bundle_dyno.sh instead),
- the bundled page lacks a function the app calls (dynoRun, dynoShareLink, dynoCurve) or the toApp() message hook,
- a Phosphor color in App/Views/Theme.swift differs from the dyno's default (green) theme token it mirrors.

Warns (GitHub annotation, exit 0) when the dyno's main has a newer index.html than the bundled one, so a release
can rebundle; a newer dyno is normal between releases and not an error.
"""
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
BUNDLE = ROOT / "App/Resources/Dyno"
THEME = ROOT / "App/Views/Theme.swift"

# Phosphor name in Theme.swift -> the dyno's CSS custom property it mirrors.
COLORS = {
    "desk": "desk", "bg": "bg", "screen": "screen", "fg": "fg", "hi": "hi", "mut": "mut", "dim": "dim",
    "faint": "faint", "amber": "s2", "cyan": "s3", "pink": "s4", "err": "err", "ink": "ink", "halo": "halo",
}
UI_COLORS = {"uiDesk": "desk", "uiFg": "fg", "uiHi": "hi", "uiDim": "dim"}
BRIDGE = ["window.dynoRun", "dynoShareLink", "dynoCurve", "messageHandlers.dyno"]

errors: list[str] = []


def git(dyno: pathlib.Path, *args: str) -> str:
    return subprocess.run(["git", "-C", str(dyno), *args], check=True, capture_output=True, text=True).stdout


def tokens(html: str) -> dict[str, str]:
    """The default (green) theme's tokens: the plain :root rule, not the [data-phosphor] overrides."""
    m = re.search(r":root\{(--desk:[^}]*)\}", html)
    if not m:
        errors.append("Could not find the dyno's :root color tokens")
        return {}
    return {k: v.lower() for k, v in re.findall(r"--([a-z0-9]+):(#[0-9a-fA-F]{6})", m.group(1))}


def theme_colors(swift: str) -> dict[str, str]:
    out = {k: "#" + v.lower() for k, v in re.findall(r"static let (\w+) = Color\(hex: 0x([0-9A-Fa-f]{6})\)", swift)}
    for name, r, g, b in re.findall(
            r"static let (\w+) = UIColor\(red: (\S+?) / 255, green: (\S+?) / 255, blue: (\S+?) / 255", swift):
        out[name] = "#" + "".join(f"{int(x, 0):02x}" for x in (r, g, b))
    return out


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    dyno = pathlib.Path(sys.argv[1])
    page = (BUNDLE / "index.html").read_text(encoding="utf-8")
    pinned = (BUNDLE / "VERSION").read_text().strip()

    # 1. The bundled page is an untouched copy of the dyno at its pinned commit.
    try:
        original = git(dyno, "show", f"{pinned}:index.html")
    except subprocess.CalledProcessError:
        errors.append(f"VERSION names {pinned[:7]}, which is not in the dyno clone (clone it with full history)")
        original = None
    if original is not None and original != page:
        errors.append(f"App/Resources/Dyno/index.html differs from the dyno at {pinned[:7]}: rebundle with "
                      "tools/bundle_dyno.sh instead of editing the copy")

    # 2. The functions the app calls are there.
    for name in BRIDGE:
        if name not in page:
            errors.append(f"The bundled dyno has no {name}, which the app calls")

    # 3. Theme.swift matches the dyno's default theme.
    want = tokens(page)
    have = theme_colors(THEME.read_text(encoding="utf-8"))
    for swift, css in {**COLORS, **UI_COLORS}.items():
        if swift not in have:
            errors.append(f"Theme.swift has no Phosphor.{swift}")
        elif css in want and have[swift] != want[css]:
            errors.append(f"Phosphor.{swift} is {have[swift]} but the dyno's --{css} is {want[css]}")

    # 4. A newer dyno on main is a note for the next release, not a failure.
    try:
        newer = git(dyno, "log", "--oneline", f"{pinned}..origin/main", "--", "index.html").strip() or \
            git(dyno, "log", "--oneline", f"{pinned}..HEAD", "--", "index.html").strip()
    except subprocess.CalledProcessError:
        newer = ""
    if newer:
        n = len(newer.splitlines())
        print(f"::warning title=Bundled dyno is behind::{n} newer dyno commit(s) change index.html since {pinned[:7]}. "
              "Rebundle with tools/bundle_dyno.sh before the next release.")

    for e in errors:
        print(f"::error::{e}")
    if not errors:
        print(f"Bundled dyno {pinned[:7]} is an exact copy, has the app bridge, and Theme.swift matches its colors.")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
