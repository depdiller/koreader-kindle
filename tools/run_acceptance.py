#!/usr/bin/env python3
"""Exercise real windows on two pinned distributions in independent homes."""
import argparse
from contextlib import nullcontext
import csv
import hashlib
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile

import check_display
import ui_test

HERE = Path(__file__).resolve().parent
CATALOG = HERE / "regression/catalog.json"
GROUPS = ("reading", "notes", "lookup", "vocab", "storage", "ui", "platform",
          "assistant", "management", "history", "history-standalone")
PROFILES = ("compact", "paperwhite12", "paperwhite12-landscape")


REPAIRS = {
    "platform": {"simpleui-late": (
                     "show-retained=true close-retained=true booklist-retained=true retry-stacked=true",
                     "show-retained=false close-retained=false booklist-retained=false retry-stacked=false"),
                 "simpleui-retry": ("layout-retained=true gesture-retained=true retry-stacked=true",
                                    "layout-retained=false gesture-retained=false retry-stacked=false")},
    "notes": {
        "cache-cancel": ("cache cancel/cache cancel/after retry/after retry",
                         "after retry/after retry/after retry/after retry"),
        "cache-retry": ("cache retry/cache retry/cache retry/cache retry",
                        "after retry/cache retry/cache retry/cache retry"),
    },
    "vocab": {"words-orphan": ("dialog=true keyboard=true", "dialog=false keyboard=false")},
    "assistant": {
        "late-first-reply": ("Old document", "Current document"),
        **{"closed-scroll-" + fmt: ("queued=true calls=1", "queued=false calls=0")
           for fmt in ("markdown", "plain")},
    },
    "history": {
        "existing-tag": ("chat_actions.lua:74: attempt to call local '_' (a number value)", "south saved"),
        **{"align-" + direction: ("koassistant_chatgptviewer.lua:5612: attempt to call local '_' (a table value)",
                                  direction) for direction in ("right", "left", "justify")},
    },
}


def repairs(pair, group, profile):
    result = {}
    expected = REPAIRS.get(group, {})
    for index, side in enumerate(("base", "candidate")):
        folder = pair / side
        files = {f"repair-{key}.{suffix}" for key in expected for suffix in ("txt", "png")}
        if {path.name for path in folder.glob("repair-*")} != files:
            raise ValueError(f"{folder}: missing or extra repair evidence")
        for key, outcomes in expected.items():
            raw = (folder / f"repair-{key}.txt").read_text()
            png = (folder / f"repair-{key}.png").read_bytes()
            if (raw != outcomes[index] + "\n" or not png.startswith(b"\x89PNG\r\n\x1a\n")
                    or struct.unpack(">II", png[16:24]) != ui_test.PROFILES[profile][:2]):
                raise ValueError(f"{folder}: unexpected result of {key}")
            result.setdefault(key, {})[side] = {"observed": outcomes[index],
                                                "frame_sha256": hashlib.sha256(png).hexdigest()}
    return result


ROTATED = {"note-preview-rotated", "preview-replaced-after-rotation", "preview-current-completion",
           "rotated", "rotated-after-late-tile"}


def observations(directory, profile, ref, digest):
    stamp = json.loads((directory / "profile.json").read_text())
    width, height, dpi = ui_test.PROFILES[profile]
    expected = dict(source=ref, distribution_sha256=digest, width=width, height=height,
                    dpi=dpi, profile=profile, cycles=1)
    if any(stamp.get(k) != v for k, v in expected.items()):
        raise ValueError(f"{directory}: wrong source, distribution or profile")
    if stamp["appimage_sha256"] != ui_test.APPIMAGE_SHA256[stamp["core"]][stamp["arch"]]:
        raise ValueError(f"{directory}: renderer mismatch")
    if (directory / "run.log").read_text(errors="replace").splitlines().count("KINDLE_UI_TEST_OK") != 1:
        raise ValueError(f"{directory}: incomplete run")
    result = {}
    with (directory / "observations.tsv").open(encoding="utf-8") as f:
        for state, label, value, w, h in csv.reader(f, delimiter="\t", quoting=csv.QUOTE_NONE):
            if not re.fullmatch("[a-z0-9-]+", label) or not value or label in result:
                raise ValueError(f"{directory}: invalid observation {label!r}")
            png = (directory / f"probe-{label}.png").read_bytes()
            size = int(w), int(h)
            if (not png.startswith(b"\x89PNG\r\n\x1a\n") or size != ((height, width) if label in ROTATED else (width, height))
                    or struct.unpack(">II", png[16:24]) != size):
                raise ValueError(f"{directory}: wrong screen size for {label}")
            result[label] = [state, value, w, h, hashlib.sha256(png).hexdigest()]
    if not result or {p.name for p in directory.glob("probe-*.png")} != {f"probe-{label}.png" for label in result}:
        raise ValueError(f"{directory}: missing or extra frames")
    return stamp["appimage_sha256"], result


def compare(pair, profile, refs, digests):
    base, candidate = [observations(pair / side, profile, refs[side], digests[side])
                       for side in ("base", "candidate")]
    if list(base[1]) != list(candidate[1]):
        raise ValueError(f"{pair}: observation sequence differs")
    if base != candidate:
        changed = [key for key in sorted(base[1].keys() | candidate[1].keys())
                   if base[1].get(key) != candidate[1].get(key)]
        for label in changed[:8]:
            print(label, base[1].get(label), candidate[1].get(label), file=sys.stderr)
        raise ValueError(f"{pair}: renderer or observations differ: {changed}")
    return base


def run(args):
    catalog = json.loads(CATALOG.read_text())
    refs = dict(base=catalog["mainBase"], candidate=ui_test.git("rev-parse", "--verify",
                "--end-of-options", args.candidate + "^{commit}").decode().strip())
    archives = dict(base=args.base_zip, candidate=args.candidate_zip)
    digests = {key: ui_test.checked_distribution(path) for key, path in archives.items()}
    if digests["base"] != catalog["mainZipSha256"]:
        raise ValueError("Unexpected released ZIP")
    job_cache = os.environ.get("KINDLEHF_UI_CACHE")
    scope = nullcontext(job_cache) if job_cache else tempfile.TemporaryDirectory(prefix="kh1-stage-")
    with scope as cache:
        run_groups(args.profile, args.group or GROUPS,
                   lambda group: run_group(args, group, refs, archives, digests, cache))


def run_groups(profile, groups, execute):
    """Report each independent module failure, then reject the whole profile."""
    failures = []
    for group in groups:
        try:
            execute(group)
        except (ValueError, OSError, subprocess.CalledProcessError) as error:
            print(f"{profile}/{group}: {error}", file=sys.stderr, flush=True)
            failures.append(group)
    if failures:
        raise ValueError(f"{profile}: failed acceptance groups: {', '.join(failures)}")


def run_group(args, group, refs, archives, digests, cache):
    pair = args.output / group
    # PathChooser displays a canonical path. Both homes see the same empty, private export root.
    with tempfile.TemporaryDirectory(prefix="kh1-export-") as scratch:
        for side in ("base", "candidate"):
            mode = ["--assistant-standalone"] if group == "history-standalone" else []
            if group in ("lookup", "vocab"):
                mode = ["--vocabulary", "capture"]
            print(args.profile, group, side, flush=True)
            subprocess.run([sys.executable, "-B", str(HERE / "ui_test.py"), "--appimage", args.appimage,
                            "--profile", args.profile, "--ref", refs[side], "--cycles", "1",
                            "--timeout", "420" if group == "history" else "180",
                            "--distribution-zip", archives[side], "--output", pair / side, *mode],
                           env=dict(os.environ, KINDLE_ACCEPT_GROUP=group, KINDLE_ACCEPT_SIDE=side,
                                    KINDLE_ACCEPT_SCRATCH=scratch, KINDLEHF_UI_CACHE=cache), check=True)
    _, data = compare(pair, args.profile, refs, digests)
    changes = repairs(pair, group, args.profile)
    display = check_display.verify(pair, group, ui_test.PROFILES[args.profile][:2], data, changes)
    print(f"{group} display: {display}")
    print(f"{group}: {len(data)} matching observations and frames in {len(set(v[0] for v in data.values()))} states")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--group", action="append", choices=GROUPS)
    parser.add_argument("--profile", required=True, choices=PROFILES)
    for name in ("appimage", "output", "base-zip", "candidate-zip"):
        parser.add_argument("--" + name, type=Path, required=True)
    parser.add_argument("--candidate", required=True)
    run(parser.parse_args())
