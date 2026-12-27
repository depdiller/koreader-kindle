"""Select only the packaged Lua modules required for Vocabulary replays."""

import re


VOCABULARY = "koreader/patches/kindlehf/vocabulary/"


def vocabulary_files(archive, *, storage_only=False):
    # Older ZIPs have no storage subdirectory. Do not mix in checkout modules.
    prefix = VOCABULARY + ("storage/" if storage_only else "")
    seen = set()
    for path in archive.namelist():
        if not path.startswith(prefix):
            continue
        relative = path[len(VOCABULARY):]
        if path in seen or not re.fullmatch(r"(?:storage/)?[a-z0-9][a-z0-9-]*\.lua", relative):
            raise ValueError(f"Unexpected Vocabulary module path: {path}")
        seen.add(path)
        yield path


def extract_storage(archive, reader):
    for path in vocabulary_files(archive, storage_only=True):
        target = reader / path.removeprefix("koreader/")
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(archive.read(path))
