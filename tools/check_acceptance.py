"""Replay the released and candidate window measurements independently of CI."""
from collections import defaultdict
import hashlib
import json
from pathlib import Path
import re
import zlib

import check_display
import check_kual_commands
import check_main_parity
from delivery.device.launcher import ROLLBACK
from regression_evidence import read_json
import run_acceptance


KUAL = "kual.launch-menu/start-framework-and-update-commands"
MANIFEST = Path(__file__).with_name("regression") / "acceptance.json"
SIDES = ("base", "candidate")


def fingerprint(data):
    return hashlib.sha256(json.dumps(data, sort_keys=True, ensure_ascii=False).encode()).hexdigest()


def required_labels(manifest, group, profile):
    result = {}
    for state, labels in manifest[group].items():
        if isinstance(labels, dict):
            if set(labels) != set(run_acceptance.PROFILES):
                raise ValueError(f"{group}/{state}: incomplete profile matrix")
            labels = labels[profile]
        if not isinstance(labels, list) or not labels:
            raise ValueError(f"{group}/{state}: empty acceptance scenario")
        for label in labels:
            if not re.fullmatch("[a-z0-9-]+", label) or label in result:
                raise ValueError(f"{group}: invalid or duplicate measurement {label!r}")
            result[label] = state
    if not result:
        raise ValueError(f"{group}: no required measurements")
    return result


def require_observations(manifest, group, profile, observed):
    expected = required_labels(manifest, group, profile)
    actual = {label: item[0] for label, item in observed.items()}
    if expected != actual:
        difference = sorted(expected.items() ^ actual.items())
        raise ValueError(f"{group}/{profile}: missing, extra or misattributed measurements: {difference}")


def routes(registered, manifest):
    if set(manifest) != set(run_acceptance.GROUPS):
        raise ValueError("Missing or unexpected acceptance groups")
    expected = {(KUAL, "acceptance-kual")}
    for group in manifest:
        for profile in run_acceptance.PROFILES:
            required_labels(manifest, group, profile)
        expected.update((state, "acceptance-" + group) for state in manifest[group])
    actual = {(state, proof["route"]): proof["checks"] for state, item in registered.items()
              for proof in item["evidence"] if proof["route"].startswith("acceptance-")}
    if expected != actual.keys():
        raise ValueError(f"Unmatched acceptance routes: {sorted(expected ^ actual.keys())}")
    return actual


def validate_frame(path, label, windows):
    from PIL import Image

    with Image.open(path, formats=["PNG"]) as frame:
        frame.load()
        pixels = frame.convert("L")
        low, high = pixels.getextrema()
        if low == high:
            raise ValueError(f"{path}: blank frame")
        if label in run_acceptance.ROTATED:
            pixels = pixels.transpose(Image.Transpose.ROTATE_90)
        checksum = f"{zlib.crc32(pixels.tobytes()):08x}"
        for window in windows:
            if (checksum == window.crc) != (window.residual == 0):
                raise ValueError(f"{path}: captured pixels contradict the delivered panel")


def verify_previous_xray(root, profile, ref, archive, files, renderer):
    from ui import check_reader_variants

    directory = root / "evidence-ui-state" / "reader-variants" / profile / "xray-details" / "history"
    run, observed = check_reader_variants.measure("xray-details", directory, profile, root, archive, ref)
    corners = observed["corners"]
    if (run["appimage_sha256"] != renderer or set(corners) != {"before", "after"}
            or any(not all(stage["corner_pixels_by_quadrant"]) for stage in corners.values())):
        raise ValueError(f"{profile}: did not reproduce the historical X-Ray corner failure")
    files["base"].extend(root / item["path"] for item in (run["log"], *run["observables"]))
    return corners


def verify_previous_upgrade(root, profile, refs, digests, files, renderer):
    from ui import check_first_book

    folder = root / "evidence-first-book" / "history" / profile
    baseline, candidate = [dict(source=refs[side], distribution_sha256=digests[side]) for side in SIDES]
    report = check_first_book.measure(folder, profile, baseline, candidate)
    path = folder / "comparison.json"
    if (report != read_json(path)
            or any(run["appimage_sha256"] != renderer for run in report["runs"].values())):
        raise ValueError(f"{profile}: wrong historical upgrade or rollback evidence")
    files["base"].append(path)
    for side in SIDES:
        log, observations = check_first_book.evidence_files(folder, side)
        files[side].extend((log, *observations))
    return fingerprint(report)


def verify(directory, profile, refs, digests, archives, registered, renderer):
    manifest = read_json(MANIFEST)
    proofs = routes(registered, manifest)
    receipts = defaultdict(dict)
    repairs, display = {}, {}
    files = {side: [] for side in SIDES}
    base = check_kual_commands.verify(archives["base"])
    candidate = check_kual_commands.verify(archives["candidate"], require_rollback=True)
    # The reviewed rollback action is the only permitted addition to the stock dispatch.
    if candidate != {**base, "rollback": ROLLBACK}:
        raise ValueError("KUAL menu or handlers differ")
    menus = {"base": base, "candidate": candidate}
    receipts[KUAL]["acceptance-kual"] = fingerprint(menus)

    for group in run_acceptance.GROUPS:
        pair = directory / group
        appimage, data = run_acceptance.compare(pair, profile, refs, digests)
        if appimage != renderer:
            raise ValueError(f"{group}: renderer differs from the archived scenarios")
        require_observations(manifest, group, profile, data)
        changes = run_acceptance.repairs(pair, group, profile)
        display[group] = check_display.verify(
            pair, group, run_acceptance.ui_test.PROFILES[profile][:2], data, changes, validate_frame)
        if changes:
            repairs[group] = changes
        for side in SIDES:
            source = pair / side
            for key in changes:
                frame = source / f"repair-{key}.png"
                files[side].extend((source / f"repair-{key}.txt", frame))
            stamp = read_json(source / "profile.json")
            if stamp["acceptance_group"] != group or stamp["acceptance_side"] != side:
                raise ValueError(f"{source}: wrong acceptance scenario")
            files[side].extend(source / f for f in ("profile.json", "run.log", "observations.tsv", "display.tsv"))
            for label in sorted(data):
                frame = source / f"probe-{label}.png"
                files[side].append(frame)
        for state in manifest[group]:
            receipts[state]["acceptance-" + group] = fingerprint(
                {label: item for label, item in data.items() if item[0] == state})

    captures = []
    for side in SIDES:
        folder = directory / "capture" / side
        stamp, frames, tables = check_main_parity.capture(folder, profile, refs[side], archives[side])
        if stamp["appimage_sha256"] != renderer:
            raise ValueError(f"{profile}: wrong capture renderer")
        captures.append(({k: v for k, v in stamp.items() if k not in ("source", "distribution_sha256")},
                         frames, tables))
        files[side].extend(folder / name for name in ("profile.json", "run.log", *sorted(frames), *sorted(tables)))
    if captures[0] != captures[1]:
        raise ValueError(f"{profile}: released Vocabulary capture differs")
    extra = {state: {"receipts": items, "checks": sorted({c for route in items for c in proofs[state, route]})}
             for state, items in receipts.items()}
    return extra, files, {"vocabulary_capture": fingerprint(captures[0]), "kual": menus, "repairs": repairs, "display": display}
