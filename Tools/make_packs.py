#!/usr/bin/env python3
"""Create deterministic PianoLog packs from the verified subset of Pianos/."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import struct
import tempfile

RES = Path(__file__).resolve().parents[1] / 'Resources'
NAMES = {
    'Salamander': 'Yamaha-C5',
    'Steinway': 'Steinway-B',
    'Kawai': 'Kawai',
    'Headroom': 'Yamaha-C3',
    'Knight': 'Knight-Upright',
    'UprightY': 'Yamaha-Upright',
}


def write_pack(name, files, source, destination):
    filename = 'PianoLog-' + NAMES[name] + '.pianopack'
    credit = 'Salamander-Credits.txt' if name == 'Salamander' else 'Piano-Credits.txt'
    metadata = json.dumps({'bank': name, 'credits': (RES / credit).read_text(encoding='utf-8')},
                          ensure_ascii=False, sort_keys=True, separators=(',', ':')).encode('utf-8')
    if len(metadata) > 65536:
        raise ValueError('Pack metadata too large')
    digest = hashlib.sha256()
    with tempfile.TemporaryDirectory(dir=destination) as tmp:
        path = Path(tmp) / filename
        with path.open('xb') as output:
            def put(data):
                output.write(data)
                digest.update(data)

            def field(data):
                put(struct.pack('<I', len(data)))
                put(data)

            put(b'PLPACK01')
            field(metadata)
            for entry in files:
                rel = Path(entry['path'])
                if rel.is_absolute() or '..' in rel.parts or rel.suffix != '.flac':
                    raise ValueError('Invalid sample path')
                sample = source / rel
                if not 0 < sample.stat().st_size <= 16 * 1024 * 1024:
                    raise ValueError(f'Invalid sample size for {rel}')
                data = sample.read_bytes()
                if not data.startswith(b'fLaC') or hashlib.sha256(data).hexdigest() != entry['sha256']:
                    raise ValueError(f'Sample verification failed for {rel}')
                field(data)
            size = output.tell()
        # A hard link publishes the completed file without replacing an existing one.
        os.link(path, destination / filename)
    print(f'{filename}  {size:,} bytes  {len(files)} samples', flush=True)
    return {'filename': filename, 'size': size, 'sha256': digest.hexdigest()}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('pianos', type=Path)
    parser.add_argument('destination', type=Path, help='new output folder')
    parser.add_argument('--update-manifest', action='store_true',
                        help='update the bundled allowlist when publishing new packs')
    args = parser.parse_args()
    banks = json.loads((RES / 'Banks.json').read_bytes())
    if set(banks) != set(NAMES):
        raise ValueError('Instrument list does not match Banks.json')
    args.destination.mkdir(parents=True, exist_ok=True)
    packs = {name: write_pack(name, bank['files'], args.pianos, args.destination)
             for name, bank in sorted(banks.items())}
    manifest = RES / 'Packs.json'
    if args.update_manifest:
        manifest.write_text(json.dumps(packs, sort_keys=True, indent=2) + '\n', encoding='utf-8')
    elif json.loads(manifest.read_bytes()) != packs:
        raise ValueError('Generated packs differ from the bundled allowlist')
    print('Verified', len(packs), 'packs')


if __name__ == '__main__':
    main()
