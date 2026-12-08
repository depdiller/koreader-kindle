#!/usr/bin/env python3
"""Rebuild the KindleHF MuPDF wrapper using the locked KOReader toolchain."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
from tempfile import NamedTemporaryFile


RECIPE = Path(__file__).resolve().parent
IMAGE = "koreader/kokindle@sha256:7cdf21972cc3a8b9021cafcc0c4934354b37ea998e210bf234cd307301e68742"
QEMU_AMD64 = "99c6946c1804bc5a9e7dbef90b4a4f51b18c931254588afc4fa8ed3c0b84d939"
GIT_INPUTS = {
    "minizip": "0b46a2b4ca317b80bc53594688883f7188ac4d08",
    "libjpeg-turbo": "4e151a4ad91001b3aa8c2ece2205c15f487ce320",
}
ARCHIVE_INPUTS = {
    "zlib": "38ef96b8dfe510d42707d9c781877914792541133e1870841463bfa73f883e32",
    "freetype2": "44bd69d1f0750603410cfd4f26f1c5523c5a3a087a2dfa8639b757dc7c6677be",
    "libwebp": "e4ab7009bf0629fd11982d4c2aa83964cf244cffba7347ecd39019a9e38c4564",
    "libarchive": "db0dee91561cbd957689036a3a71281efefd131d35d1d98ebbc32720e4da58e2",
    "harfbuzz": "e5c81b7f6e0b102dfb000cfa424538b8e896ab78a2f4b8a5ec8cae62ab43369e",
    "mupdf": "a23d51c136c25553b2941b5ab6ffae28c8e7b57ca3a992b62694b235f4f47656",
}


def run(*arguments, **options):
    return subprocess.run(arguments, check=True, **options)


def verify(path, expected):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    actual = digest.hexdigest()
    if actual != expected:
        raise ValueError(f"{path}: expected SHA-256 {expected}, found {actual}")


def git_archive(repository, commit, target):
    with target.open("wb") as stream:
        run("git", "-C", repository, "archive", "--format=tar", commit, stdout=stream)


def prepare_dependency(name, repository, commit, cache, inputs):
    spec = subprocess.check_output(
        ["git", "-C", repository, "show", f"{commit}:thirdparty/{name}/CMakeLists.txt"], text=True
    )
    source = re.search(r"DOWNLOAD (URL|GIT) \S+\s+(https://[^\s]+)", spec)
    if source is None or source[1] != ("GIT" if name in GIT_INPUTS else "URL"):
        raise ValueError(f"{name}: unexpected upstream download definition")
    url = source[2]
    cache = cache / name / "build/downloads"
    cache.mkdir(parents=True, exist_ok=True)
    if name in GIT_INPUTS:
        git_source = cache / "source"
        pin = GIT_INPUTS[name]
        if not (git_source / ".git").exists():
            run("git", "init", "-q", git_source)
        has_commit = subprocess.run(
            ["git", "-C", git_source, "cat-file", "-e", f"{pin}^{{commit}}"], stderr=subprocess.DEVNULL
        )
        if has_commit.returncode:
            run("git", "-C", git_source, "fetch", "--depth=1", url, pin)
        git_archive(git_source, pin, inputs / f"{name}.tar")
    else:
        archive = cache / url.rsplit("/", 1)[-1]
        if not archive.exists():
            with NamedTemporaryFile(dir=cache) as temporary:
                run("curl", "-fLsS", "--retry", "3", "--max-time", "600", "-o", temporary.name, url)
                verify(Path(temporary.name), ARCHIVE_INPUTS[name])
                shutil.copyfile(temporary.name, archive)
        verify(archive, ARCHIVE_INPUTS[name])
        shutil.copyfile(archive, inputs / name)
    print(f"Verified {name}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", type=Path, required=True, help="clone of koreader/koreader-base")
    parser.add_argument("--cache", type=Path, required=True)
    parser.add_argument("--runtime", type=Path, required=True, help="stock KindleHF koreader directory")
    parser.add_argument("--native", type=Path, required=True, help="directory with lock.json and C sources")
    parser.add_argument("--output", type=Path, required=True, help="new directory for build products")
    parser.add_argument("--qemu", type=Path, help="locked static QEMU for linux/amd64 on an ARM host")
    args = parser.parse_args()
    lock = json.loads((args.native / "lock.json").read_text())
    target = lock["targets"]["kindlehf"]
    verify(args.runtime / "libs/libwrap-mupdf.so", target["stock_sha256"])
    for filename, digest in lock["source_sha256"].items():
        verify(args.native / filename, digest)
    if args.qemu:
        verify(args.qemu, QEMU_AMD64)

    output = args.output.resolve()
    inputs = output / "inputs"
    output.mkdir(parents=True, exist_ok=False)
    inputs.mkdir()
    commit = lock["koreader_base_commit"]
    git_archive(args.base, commit, inputs / "base.tar")
    with ThreadPoolExecutor(4) as executor:
        downloads = [
            executor.submit(prepare_dependency, name, args.base, commit, args.cache, inputs)
            for name in (*GIT_INPUTS, *ARCHIVE_INPUTS)
        ]
        for download in downloads:
            download.result()

    command = ["docker", "run", "--rm", "--network", "none", "--platform", "linux/amd64"]
    mounts = [(inputs, "/in"), (args.runtime / "libs", "/libs"), (args.native, "/native"), (RECIPE, "/recipe")]
    if args.qemu:
        mounts.append((args.qemu, "/q64"))
    for source, destination in mounts:
        command += ["-v", f"{source.resolve()}:{destination}:ro"]
    command += ["-v", f"{output}:/out", IMAGE, "bash", "/recipe/compile.sh"]
    run(*command)
    verify(output / "prod/libwrap-mupdf.so", target["binary_sha256"])


if __name__ == "__main__":
    main()
