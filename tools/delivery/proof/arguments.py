"""Command-line schema for the evidence tools."""

import argparse
from pathlib import Path

from .contracts import INVENTORY_VARIANTS


def arguments(description):
    parser = argparse.ArgumentParser(description=description)
    commands = parser.add_subparsers(dest="command", required=True)
    keys = commands.add_parser("keys", help="list scoped or full case/profile keys")
    keys.add_argument("contracts", nargs="*")
    scope = commands.add_parser("scope", help="derive required contracts from two committed source trees")
    scope.add_argument("base")
    scope.add_argument("candidate")
    inventory = commands.add_parser("inventory", help="print file contents and permissions for a directory or ZIP")
    inventory.add_argument("path", type=Path)
    delta = commands.add_parser("compare-inventory", help="compare two builds with a reviewed list of changed paths")
    delta.add_argument("base", type=Path)
    delta.add_argument("candidate", type=Path)
    delta.add_argument("--rules", type=Path, required=True)
    delta.add_argument("--variant", choices=sorted(INVENTORY_VARIANTS), required=True)
    delta.add_argument("--evidence-dir", type=Path, help="write the inventories and the assemble item here")
    delta.add_argument("--evidence-root", type=Path, help="root for relative evidence paths")
    assemble = commands.add_parser("assemble", help="join executed evidence rows into a report")
    assemble.add_argument("rows", type=Path, nargs="*")
    assemble.add_argument("--group", type=Path, action="append", default=[],
                          help="include rows from a report with paths relative to its directory")
    assemble.add_argument("--root", type=Path, help="common containing directory for grouped reports")
    assemble.add_argument("--inventory", type=Path, action="append", default=[])
    verify = commands.add_parser("verify", help="validate evidence and check referenced artifacts")
    verify.add_argument("evidence", type=Path)
    verify.add_argument("--root", type=Path, required=True, help="directory containing the evidence artifacts")
    for operation in (verify, assemble):
        operation.add_argument("--phase", choices=("local", "pr", "release"), required=True)
        operation.add_argument("--base", required=True, help="expected baseline ref")
        operation.add_argument("--candidate", default="HEAD", help="expected candidate ref")
        operation.add_argument("--harness", default="HEAD", help="expected test harness ref")
    verify.add_argument("--main-zip", type=Path, help="pinned main reference for current UI parity")
    verify.add_argument("--base-zip", type=Path)
    verify.add_argument("--candidate-zip", type=Path)
    return parser
