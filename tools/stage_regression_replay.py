#!/usr/bin/env python3
"""Stage the evidence needed to replay a combined regression report."""

import argparse
from pathlib import Path
import shutil

from regression_evidence import Artifacts, read_json, safe_relative


def stage(report_path, root, output):
    report = read_json(report_path)
    artifacts = Artifacts(root)
    files = {}

    def add(artifact):
        path = artifacts.check(artifact)
        files[safe_relative(artifact["path"])] = path
        return path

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
    for directory in ("checked-baseline", "checked-package"):
        for name in ("kindle.zip", "SHA256SUMS"):
            relative = Path(directory) / name
            path = (artifacts.root / relative).resolve(strict=True)
            if not path.is_relative_to(artifacts.root) or not path.is_file():
                raise ValueError(f"Distribution file is outside the evidence root: {relative}")
            files[relative] = path

    output.mkdir()
    for relative, source in files.items():
        destination = output / relative
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, destination)

    shutil.copyfile(report_path, output / "combined-regression-evidence.json")
    (output / "REPLAY.md").write_text(f"""# Replaying KindleHF regression evidence

On Ubuntu 24.04, check out the harness commit `{report["harness_commit"]}`
with the recorded base and candidate commits in Git history. Install the project
build dependencies and the verifier packages `luajit`, `libutf8proc-dev`,
`python3-jsonschema`, `python3-pypdf` and `python3-pil`. The composition
oracle also uses the pinned build inputs.

From the harness checkout, set `replay` to the absolute path of this extracted
artifact and run the command below.

```bash
/usr/bin/python3 tools/regression_evidence.py verify "$replay/combined-regression-evidence.json" \\
  --root "$replay" --phase {report["phase"]} --base {report["base"]["commit"]} \\
  --candidate {report["candidate"]["commit"]} --harness {report["harness_commit"]} \\
  --base-zip "$replay/checked-baseline/kindle.zip" --candidate-zip "$replay/checked-package/kindle.zip"
```
""", encoding="utf-8")
    print(f"Staged {len(files)} replay inputs in {output}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("report", type=Path)
    parser.add_argument("--root", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    try:
        stage(args.report, args.root, args.output)
    except (OSError, ValueError, KeyError, TypeError) as error:
        parser.exit(1, f"Could not stage regression replay: {error}\n")


if __name__ == "__main__":
    main()
