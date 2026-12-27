#!/usr/bin/env python3
"""Stage the evidence needed to replay a combined regression report."""

import argparse
import hashlib
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

from regression_evidence import (Artifacts, CATALOG, catalog_keys, uses_main, checked_main,
                                 file_stamp, read_json, safe_relative)


def require_combined_rows(catalog, report):
    # Coverage is computed from this bundle and required for PR and release evidence.
    expected = set(catalog_keys(catalog, []))
    if report["phase"] == "local":
        expected = {key for key in expected if key[0] != "ui.surface-coverage"}
    actual = {(row["contract"], row["case"], row["profile"]) for row in report["rows"]}
    if expected != actual:
        raise ValueError(f"Incomplete replay. Missing {sorted(expected - actual)}, unexpected {sorted(actual - expected)}")


def stage(report_path, root, output, main_zip=None):
    # Keep incomplete copies private. A failed stage must not leave a publishable bundle.
    with TemporaryDirectory(dir=output.parent) as work:
        bundle = Path(work) / "bundle"
        bundle.mkdir()
        count = copy_bundle(report_path, root, bundle, main_zip)
        output.mkdir()
        bundle.replace(output)
    print(f"Staged {count} replay inputs in {output}")


def copy_bundle(report_path, root, output, main_zip):
    staged_report = output / "combined-regression-evidence.json"
    shutil.copyfile(report_path, staged_report)
    report = read_json(staged_report)
    require_combined_rows(read_json(CATALOG), report)
    artifacts = Artifacts(root)
    files = {}

    def add(artifact):
        relative = safe_relative(artifact["path"])
        source = artifacts.locate(relative)
        target = output / relative
        if relative not in files:
            stamp = file_stamp(source)
            target.parent.mkdir(parents=True, exist_ok=True)
            digest = hashlib.sha256()
            with source.open("rb") as stream, target.open("xb") as copy:
                for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                    digest.update(chunk)
                    copy.write(chunk)
            files[relative] = source, stamp, digest.hexdigest()
        original, before, actual = files[relative]
        if source != original or file_stamp(source) != before:
            raise ValueError(f"File changed while staging: {relative}")
        if actual != artifact["sha256"]:
            raise ValueError(f"Wrong SHA-256 for {relative}")
        return target

    for row in report["rows"]:
        add(row["comparison"])
        for side in ("base", "candidate"):
            run = row[side]
            if run is not None:
                add(run["log"])
                for observable in run["observables"]:
                    add(observable)

    for item in report.get("inventory_delta", []):
        comparison = read_json(add(item["comparison"]))
        for side in ("base", "candidate"):
            add(comparison[side])

    # The verifier also passes these paths to archive-specific oracles.
    directories = ["checked-baseline", "checked-package"]
    main_option = ""
    if main_zip is not None or any(uses_main(row["contract"], row["case"]) for row in report["rows"]):
        source = artifacts.root / "main-reference/kindle.zip"
        if main_zip is not None and main_zip.resolve(strict=True) != source.resolve(strict=True):
            raise ValueError("Replay requires main-reference/kindle.zip under the evidence root")
        directories.append("main-reference")
        main_option = ' --main-zip "$replay/main-reference/kindle.zip"'
    for directory in directories:
        for name in ("kindle.zip", "SHA256SUMS"):
            relative = Path(directory) / name
            if relative not in files:
                target = output / relative
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(artifacts.locate(relative), target)
                files[relative] = None

    if main_option:
        checked_main(read_json(CATALOG), output / "main-reference/kindle.zip")

    if (output / "REPLAY.md").exists():
        raise ValueError("Evidence path conflicts with REPLAY.md")
    (output / "REPLAY.md").write_text(f"""# Replaying KindleHF regression evidence

On Ubuntu 24.04, check out the harness commit `{report["harness_commit"]}`
with the recorded base and candidate commits in Git history. Install the project
build dependencies and the verifier packages `luajit`, `lua-lpeg`, `libutf8proc-dev`,
`python3-jsonschema`, `python3-pypdf` and `python3-pil`. The composition
oracle also uses the pinned build inputs.

From the harness checkout, set `replay` to the absolute path of this extracted
artifact and run the command below.

```bash
/usr/bin/python3 tools/regression_evidence.py verify "$replay/combined-regression-evidence.json" \\
  --root "$replay" --phase {report["phase"]} --base {report["base"]["commit"]} \\
  --candidate {report["candidate"]["commit"]} --harness {report["harness_commit"]} \\
  --base-zip "$replay/checked-baseline/kindle.zip" --candidate-zip "$replay/checked-package/kindle.zip"{main_option}
```
""", encoding="utf-8")
    return len(files)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("report", type=Path)
    parser.add_argument("--root", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--main-zip", type=Path)
    args = parser.parse_args()
    try:
        stage(args.report, args.root, args.output, args.main_zip)
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Could not stage regression replay: {error}\n")


if __name__ == "__main__":
    main()
