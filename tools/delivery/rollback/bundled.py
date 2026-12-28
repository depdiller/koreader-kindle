"""Reproduce the reviewed offline releases and stage the same kit as USB."""
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

from dependencies import sha256

from .package import RELEASES, ROOT, Release, assemble, digest


REFS = {
    "36": "b3ae3491f0d55c320300237c27b543616dfcda92",
    "37": "c2789ae9151d4b0f94f29c032e661914606ee493",
    "38": "2b2932a0ca0bd94b904bf3c468e9c4ff5018482c",
    "39": "8d22a5eab309f27c028b3b543b36137b335de08f",
    "40": "d1a9b6d1943f494761385dba6757f7da885791da",
}


def release_paths(tmp, inputs=()):
    # check.sh can share these immutable inputs across builds. The caller owns
    # the temporary cache, otherwise it lives only for this invocation.
    cache = Path(os.environ.get("KINDLEHF_ROLLBACK_CACHE") or tmp).resolve()
    cache.mkdir(parents=True, exist_ok=True)
    candidates = {path.resolve() for path in inputs}
    peer = os.environ.get("KINDLEHF_VOCAB_V2_PEER_ZIP")
    if peer and Path(peer).is_file():
        candidates.add(Path(peer).resolve())
    available = {sha256(path): path for path in candidates}

    def resolve(number):
        expected = RELEASES[number]
        if expected in available:
            return available[expected]
        path = cache / f"{expected}.zip"
        if path.is_file():
            if sha256(path) != expected:
                raise ValueError(f"Damaged cached KindleHF {number} archive: {path}")
            return path
        # These historical sources predate install.sh, so staging them cannot
        # recurse. Publish only verified ZIPs, never a partial build.
        with TemporaryDirectory(prefix=f"kindlehf-{number}-", dir=cache) as scratch:
            output = Path(scratch) / "release"
            subprocess.run(
                [sys.executable, "-B", ROOT / "tools/build.py", "--ref", REFS[number],
                 "--distribution", "--package", "kindle.zip", "--output", output],
                cwd=ROOT, check=True, env=dict(os.environ, TZ="UTC"),
            )
            archive = output / "kindle.zip"
            if sha256(archive) != expected:
                raise ValueError(f"Build differs from the official KindleHF {number} ZIP")
            archive.replace(path)
        return path

    with ThreadPoolExecutor(max_workers=2) as pool:
        return dict(zip(REFS, pool.map(resolve, REFS)))


def stage_rollback(addons, destination):
    with TemporaryDirectory(prefix="kindlehf-rollback-") as tmp:
        paths = release_paths(tmp)
        releases = {n: Release.load(n, path.read_bytes()) for n, path in paths.items()}
    stock, newer = releases.pop("39"), releases.pop("40")
    source = addons / "rollback"
    kit = assemble(stock, newer, releases.values(), source=source, kual=addons / "kual")
    destination.mkdir()
    for name, data in (("kit.zip", kit), ("kit.sha256", (digest(kit) + "\n").encode("ascii")),
                       ("install.sh", (source / "install.sh").read_bytes())):
        path = destination / name
        path.write_bytes(data)
        path.chmod(0o644)
