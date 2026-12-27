"""Read pinned revisions and archive receipts without trusting filenames or cached contents."""

from functools import lru_cache
import hashlib
import json
from pathlib import PurePosixPath
import stat
import subprocess

import dependencies

from .contracts import catalog_keys


CATALOG = dependencies.ROOT / "tools/regression/catalog.json"
SCHEMA = CATALOG.with_name("evidence.schema.json")
REGISTRY = CATALOG.with_name("ui-surfaces.json")
INSTALL_DELTA = CATALOG.with_name("install-delta.json")


def read_json(path):
    def unique_fields(items):
        result = {}
        for key, value in items:
            if key in result:
                raise ValueError(f"{path}: duplicate JSON field {key!r}")
            result[key] = value
        return result

    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique_fields)


def git(*args):
    return subprocess.check_output(["git", *args], cwd=dependencies.ROOT)


def commit_id(ref):
    return git("rev-parse", "--verify", "--end-of-options", ref + "^{commit}").decode().strip()


def revision(ref):
    commit = commit_id(ref)
    return {
        "commit": commit,
        "tree": git("rev-parse", commit + "^{tree}").decode().strip(),
        "dependency_lock_sha256": hashlib.sha256(
            git("show", f"{commit}:{dependencies.LOCK.as_posix()}")).hexdigest(),
    }


def checked_main(catalog, archive):
    from ui_test import checked_distribution

    if archive is None:
        raise ValueError("Main-reference evidence requires --main-zip")
    ref = revision(catalog["mainBase"])
    if ref["commit"] != catalog["mainBase"] or ref["tree"] != catalog["mainTree"]:
        raise ValueError("Wrong main reference commit or tree")
    if checked_distribution(archive) != catalog["mainZipSha256"]:
        raise ValueError("Wrong main reference ZIP SHA-256")
    return ref


@lru_cache(maxsize=1)
def parity_cases():
    # Keep historical failing controls separate from the released behavior.
    return frozenset(key[:2] for key, (mode, _) in catalog_keys(read_json(CATALOG), []).items()
                     if mode == "parity")


def uses_main(contract, case):
    return (contract, case) in parity_cases()


def distribution_for(contract, side, digests, case):
    return digests["main" if side == "base" and uses_main(contract, case) else side]


def changed_paths(base, candidate):
    return [path.decode("utf-8") for path in
            git("diff", "--name-only", "--no-renames", "-z", base, candidate, "--").split(b"\0") if path]


def safe_relative(name):
    relative = PurePosixPath(name)
    if relative.is_absolute() or ".." in relative.parts or relative.as_posix() != name or name == ".":
        raise ValueError(f"Invalid evidence path: {name!r}")
    return relative


def file_stamp(path):
    info = path.stat()
    if not stat.S_ISREG(info.st_mode):
        raise ValueError(f"Expected a regular file: {path}")
    return info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns


class Artifacts:
    def __init__(self, root):
        self.root = root.resolve(strict=True)
        self.digests = {}

    def locate(self, relative):
        path = (self.root / relative).resolve(strict=True)
        if not path.is_relative_to(self.root) or not path.is_file():
            raise ValueError(f"Evidence path is outside the root or is not a file: {relative}")
        return path

    def digest(self, path):
        stamp = file_stamp(path)
        if path not in self.digests:
            digest = dependencies.sha256(path)
            if file_stamp(path) != stamp:
                raise ValueError(f"File changed while hashing: {path}")
            self.digests[path] = stamp, digest
        original, digest = self.digests[path]
        if stamp != original:
            raise ValueError(f"File changed during verification: {path}")
        return digest

    def check(self, artifact):
        relative = safe_relative(artifact["path"])
        path = self.locate(relative)
        if self.digest(path) != artifact["sha256"]:
            raise ValueError(f"Wrong SHA-256 for {relative}")
        return path


def grouped_rows(reports, root):
    root = root.resolve(strict=True)
    for report in reports:
        directory = report.resolve(strict=True).parent.relative_to(root)
        for row in read_json(report)["rows"]:
            descriptors = [row["comparison"]]
            for side in ("base", "candidate"):
                if row[side]:
                    descriptors.append(row[side]["log"])
                    descriptors.extend(row[side]["observables"])
            for descriptor in descriptors:
                descriptor["path"] = (directory / safe_relative(descriptor["path"])).as_posix()
            yield row
