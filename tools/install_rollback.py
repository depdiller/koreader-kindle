#!/usr/bin/env python3
"""Check or install only the verified Rollback extension on a USB Kindle."""
from argparse import ArgumentParser
from pathlib import Path
import sys
from zipfile import BadZipFile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from delivery.rollback import mtp, usb


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("kit", type=Path)
    parser.add_argument("--sha256", required=True, help="Verified SHA-256 from the acceptance run")
    parser.add_argument("--volume", type=Path, help="Mounted Kindle root, default MTP via calibre-debug")
    parser.add_argument("--previous", type=Path, help="Verified v2, v3 or v4 ZIP matching the installed menu")
    parser.add_argument("--restore-previous", action="store_true", help="Restore only the KUAL menu from --previous")
    parser.add_argument("--apply", action="store_true", help="Publish the selected extension after all checks")
    args = parser.parse_args()
    if args.restore_previous and not args.previous:
        parser.error("--restore-previous requires --previous")
    previous = args.previous.read_bytes() if args.previous else None
    version = "v5"
    if previous is not None:
        prior_version, _ = usb.previous_kit(previous)
        if args.restore_previous:
            version = prior_version
    payload = args.kit.read_bytes()
    usb.unpack(payload, args.sha256)
    storage = usb.Volume(args.volume) if args.volume else mtp.connect()
    _, count = usb.install(storage, payload, args.sha256, args.apply, previous, args.restore_previous)
    print(f"KindleHF USB compatibility check passed. Rollback {version}.", end=" ")
    unit = "file" if count == 1 else "files"
    if not count:
        print("Rollback already installed and verified.")
    elif args.apply:
        print(f"Installed and read back {count} {unit}. Rollback verified.")
    else:
        print(f"Dry run, {count} {unit} to install.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, ImportError, BadZipFile, KeyError) as exc:
        sys.exit(f"USB setup stopped: {exc}")
