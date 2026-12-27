"""Restore the original replay paths without overwriting artifacts of another job."""

from pathlib import Path
import sys

from evidence_artifacts import PROFILES, REPLAY
from run_acceptance import GROUPS


def require_entries(folder, names):
    if (folder.is_symlink() or not folder.is_dir()
            or {child.name for child in folder.iterdir()} != set(names)):
        raise ValueError(f"{folder}: missing or unexpected UI evidence")


def join(parts, state):
    # The resolver has selected artifact IDs by successful job attempt. Download
    # separately so a misplaced profile cannot silently overwrite a file.
    moves = []
    profiles = set()
    for part in parts.iterdir():
        name, _, attempt = part.name.rpartition("-")
        profile = name.removeprefix(REPLAY + "-")
        if (name != f"{REPLAY}-{profile}" or profile not in PROFILES or profile in profiles
                or not attempt.isdecimal() or int(attempt) < 1):
            raise ValueError(f"{part}: unexpected or duplicate UI producer")
        profiles.add(profile)
        require_entries(part, ("acceptance", "rows"))
        for section, names in (("acceptance", GROUPS), ("rows", ("review",))):
            require_entries(part / section, (profile,))
            source = part / section / profile
            require_entries(source, names)
            parent = state / section / profile
            if not parent.is_dir() or parent.is_symlink():
                raise ValueError(f"{parent}: missing state producer")
            for child in source.iterdir():
                destination = parent / child.name
                if (not child.is_dir() or child.is_symlink()
                        or destination.exists() or destination.is_symlink()):
                    raise ValueError(f"{destination}: invalid or overlapping UI evidence")
                moves.append((child, destination))

    if profiles != set(PROFILES):
        raise ValueError("Incomplete UI replay matrix")
    for child, destination in moves:
        child.rename(destination)


if __name__ == "__main__":
    join(Path(sys.argv[1]), Path(sys.argv[2]))
