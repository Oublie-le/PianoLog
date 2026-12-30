#!/usr/bin/env python3
"""Restore just the FLAC files listed in Resources/Banks.json.

Usage: python3 Tools/fetch_pianos.py /path/to/Pianos [--archives /path/to/cache]
Only missing samples require an archive. Existing files are checked, never replaced.
The upstream credits and licenses are in Resources/*-Credits.txt.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from zipfile import BadZipFile, ZipFile

MANIFEST = Path(__file__).resolve().parents[1] / "Resources" / "Banks.json"
MAX_SAMPLE_SIZE = 16 * 1024 * 1024
SOURCES = {
    "Salamander": ("SalamanderGrandPiano", "3382bf9496bba2486f5ab0de55a264d1dfc38404"),
    "Headroom Piano": ("BengtNilsson.HeadroomPiano", "2a7df3f7252227a3484202c1d61bc1bfe352a971"),
    "VCSL Keys": ("VCSL_Keys", None),
}


def read_manifest(path):
    entries = {source: {} for source in SOURCES}
    for bank in json.loads(path.read_text(encoding="utf-8")).values():
        for sample in bank["files"]:
            name, expected = sample["path"], sample["sha256"]
            source, _, relative = name.partition("/")
            if (source not in SOURCES or not re.fullmatch(r"[a-zA-Z0-9#_, /.-]+\.flac", relative)
                    or any(part in ("", ".", "..") for part in relative.split("/"))
                    or not re.fullmatch("[a-f0-9]{64}", expected)):
                raise ValueError(f"Invalid sample entry: {name}")
            if entries[source].setdefault(relative, expected) != expected:
                raise ValueError(f"Conflicting hashes for {name}")
    if not all(entries.values()):
        raise ValueError("Incomplete sample manifest")
    return entries


def archive_for(source, cache):
    repo, commit = SOURCES[source]
    filename = f"{repo}-{commit}.zip" if commit else f"{repo}.zip"
    url = (f"https://codeload.github.com/sfzinstruments/{repo}/zip/{commit}"
           if commit else "https://versilian-studios.com/Distro/VCSL_Keys.zip")
    cache.mkdir(parents=True, exist_ok=True)
    archive = cache / filename
    if not archive.exists():
        print(f"Downloading {filename}", flush=True)
        with tempfile.NamedTemporaryFile(dir=cache, prefix=filename + ".", delete=False) as tmp:
            partial = Path(tmp.name)
        subprocess.run(["curl", "-q", "--fail", "--silent", "--show-error", "--location",
                        "--proto", "=https", "--connect-timeout", "20", "--max-time", "1200",
                        "--retry", "3", "--retry-delay", "3", "--retry-all-errors",
                        "--max-filesize", str(1024**3), "--output", str(partial), url], check=True)
        with ZipFile(partial) as check:
            if commit and check.comment != commit.encode("ascii"):
                raise ValueError(f"Unexpected GitHub revision: {filename}")
        partial.rename(archive)
    return archive


def verify(data, digest, name):
    if not data.startswith(b"fLaC") or hashlib.sha256(data).hexdigest() != digest:
        raise ValueError(f"FLAC integrity check failed: {name}")


def restore(source, samples, output, cache):
    missing = {}
    for relative, digest in samples.items():
        target = output / source / relative
        if target.is_symlink() or target.resolve() != target:
            raise ValueError(f"Unexpected symbolic link in output path: {target}")
        if target.exists():
            if not target.is_file() or target.stat().st_size > MAX_SAMPLE_SIZE:
                raise ValueError(f"Unexpected output file: {target}")
            verify(target.read_bytes(), digest, target)
        else:
            missing[relative] = target

    if missing:
        archive = archive_for(source, cache)
        repo, commit = SOURCES[source]
        with ZipFile(archive) as bundle:
            prefix = ""
            if commit:
                if bundle.comment != commit.encode("ascii"):
                    raise ValueError(f"Unexpected GitHub revision: {archive}")
                # A cached branch archive may have a different top-level name.
                prefix = bundle.infolist()[0].filename.partition("/")[0] + "/"
                if not prefix.startswith(repo + "-"):
                    raise ValueError(f"Unexpected archive layout: {archive}")
            # Only the local manifest names output files. Never extract arbitrary members.
            for relative, target in missing.items():
                entry = bundle.getinfo(prefix + relative)
                if not 0 < entry.file_size <= MAX_SAMPLE_SIZE:
                    raise ValueError(f"Unexpected sample size for {relative}")
                data = bundle.read(entry)
                verify(data, samples[relative], relative)
                target.parent.mkdir(parents=True, exist_ok=True)
                with target.open("xb") as out:
                    out.write(data)
    print(f"{source}: {len(samples)} verified, {len(missing)} restored", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="Destination Pianos directory")
    parser.add_argument("--archives", type=Path, help="ZIP cache (default: a sibling of Pianos)")
    args = parser.parse_args()
    output = args.output.resolve()
    cache = (args.archives or output.parent / "PianoLog-archives").resolve()
    if cache == output or output in cache.parents:
        parser.error("Keep the archive cache outside Pianos")
    for source, samples in read_manifest(MANIFEST).items():
        restore(source, samples, output, cache)


if __name__ == "__main__":
    try:
        main()
    except (BadZipFile, KeyError, OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"Cannot prepare piano samples: {error}")
