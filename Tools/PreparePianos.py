#!/usr/bin/env python3
"""Stage only the licensed FLAC samples listed in Resources/Banks.json.

Examples, run from the repository root:

    python3 Tools/PreparePianos.py --salamander /path/SalamanderGrandPiano \
      --headroom "/path/Headroom Piano" --vcsl "/path/VCSL Keys" --output Pianos
    python3 Tools/PreparePianos.py --verify Pianos

Salamander and Headroom roots contain Samples/. The VCSL root contains
the Grand Piano and Upright Piano folders. No network access is required.
"""
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import sys

MANIFEST = Path(__file__).resolve().parents[1] / "Resources" / "Banks.json"
ROOTS = {"Salamander", "Headroom Piano", "VCSL Keys"}


def read_manifest():
    banks = json.loads(MANIFEST.read_text(encoding="utf-8"))
    result = {}
    for bank in banks.values():
        for entry in bank["files"]:
            path = PurePosixPath(entry["path"])
            digest = entry["sha256"]
            if (len(path.parts) < 2 or path.parts[0] not in ROOTS or
                    ".." in path.parts or path.suffix != ".flac" or
                    "\\" in str(path) or not re.fullmatch(r"[0-9a-f]{64}", digest)):
                raise ValueError(f"Invalid manifest entry: {path}")
            if result.setdefault(path, digest) != digest:
                raise ValueError(f"Inconsistent hashes: {path}")
    if not result:
        raise ValueError("No samples in manifest")
    return result


def read_sample(path, digest):
    if path.is_symlink() or not path.is_file():
        raise ValueError(f"Missing or invalid sample: {path}")
    data = path.read_bytes()
    if not data.startswith(b"fLaC") or hashlib.sha256(data).hexdigest() != digest:
        raise ValueError(f"FLAC verification failed: {path}")
    return data


def prepare(target, sources=None):
    if target.is_symlink():
        raise ValueError("Destination must not be a symlink")
    if sources is not None:
        target.mkdir(parents=True, exist_ok=True)
    if not target.is_dir():
        raise ValueError(f"No such directory: {target}")
    wanted = read_manifest()
    for path in target.rglob("*"):
        if path.is_symlink() or (not path.is_dir() and path.relative_to(target) not in wanted):
            raise ValueError(f"Unexpected item in sample directory: {path}")
    for rel, digest in wanted.items():
        dest = target / rel
        if sources is not None and not dest.exists():
            source = sources[rel.parts[0]].joinpath(*rel.parts[1:])
            data = read_sample(source, digest)
            dest.parent.mkdir(parents=True, exist_ok=True)
            with dest.open("xb") as handle:
                handle.write(data)
        read_sample(dest, digest)
    print(f"Verified {len(wanted)} unique FLAC files in {target}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--verify", type=Path, metavar="DIR", help="verify existing staged samples")
    mode.add_argument("--output", type=Path, metavar="DIR", help="stage samples and verify them")
    parser.add_argument("--salamander", type=Path, metavar="DIR")
    parser.add_argument("--headroom", type=Path, metavar="DIR")
    parser.add_argument("--vcsl", type=Path, metavar="DIR")
    args = parser.parse_args()
    inputs = {"Salamander": args.salamander, "Headroom Piano": args.headroom, "VCSL Keys": args.vcsl}
    if args.verify is not None:
        if any(inputs.values()):
            parser.error("--verify requires only a directory")
        prepare(args.verify)
    else:
        if not all(inputs.values()):
            parser.error("--output requires --salamander, --headroom and --vcsl")
        prepare(args.output, inputs)


if __name__ == "__main__":
    try:
        main()
    except (KeyError, OSError, ValueError) as error:
        sys.exit(f"Cannot prepare piano samples: {error}")
