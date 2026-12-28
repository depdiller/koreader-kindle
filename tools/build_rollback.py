#!/usr/bin/env python3
"""Create a standalone KUAL extension for the reviewed USB rollback pair."""
from argparse import ArgumentParser
from pathlib import Path

from delivery.rollback.package import Release, assemble, digest


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--from-39", type=Path, required=True, help="Original release 39 ZIP")
    parser.add_argument("--from-40", type=Path, required=True, help="Original release 40 ZIP")
    parser.add_argument("--output", type=Path, required=True, help="New ZIP for USB installation")
    parser.add_argument("--history", nargs=2, action="append", default=[], metavar=("NUMBER", "ZIP"))
    args = parser.parse_args()
    pair = [Release.load(n, p.read_bytes()) for n, p in (("39", args.from_39), ("40", args.from_40))]
    kit = assemble(*pair, history=[Release.load(n, Path(p).read_bytes()) for n, p in args.history])
    with args.output.open("xb") as file:
        file.write(kit)
    print(f"{digest(kit)}  {args.output.name}")


if __name__ == "__main__":
    main()
