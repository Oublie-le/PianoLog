#!/bin/zsh
# Build only a new bundle. An old one can contain resources for a different edition.
set -euo pipefail
cd "${0:A:h}"
app="${1:-$PWD/build/PianoLog.app}"
mode="${2:-system}"
if [[ -e "$app" || -L "$app" ]]; then
    echo "目标已存在，请为本次构建指定新路径。$app" >&2
    exit 1
fi
case "$mode" in
    system) ;;
    full)
        pianos="${PIANOLOG_PIANOS:-$PWD/Pianos}"
        python3 Tools/PreparePianos.py --verify "$pianos" ;;
    *) echo '用法: ./build.command [输出目录/PianoLog.app] [system|full]' >&2; exit 1 ;;
esac
res="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$res"
cp Resources/Info.plist "$app/Contents/"
cp Resources/{AppIcon.icns,Mark.png,Grand.png,Piano-Credits.txt,Salamander-Credits.txt} "$res/"
if [[ "$mode" == full ]]; then
    cp Resources/Banks.json "$res/"
    # Copy exactly the files listed in the manifest. Never bundle a user's
    # entire library, its extra files or symbolic links.
    python3 - "$pianos" "$res/Pianos" <<'PY'
from pathlib import Path
import json, sys, shutil
source, target = map(Path, sys.argv[1:])
banks = json.loads(Path("Resources/Banks.json").read_bytes())
for name in sorted({f["path"] for b in banks.values() for f in b["files"]}):
    p = Path(name)
    if p.is_absolute() or '..' in p.parts or p.suffix != '.flac':
        raise SystemExit("Invalid instrument path")
    (target / p).parent.mkdir(exist_ok=True, parents=True)
    shutil.copyfile(source / p, target / p)
PY
fi
scratch="$(mktemp -d "${TMPDIR:-/tmp}/PianoLog-Build.XXXXXX")"
arch="$(uname -m)"
xcrun clang -arch "$arch" -std=c11 -O3 -Wall -Wextra -Werror -mmacosx-version-min=14.0 -c DSP/Grand.c -o "$scratch/Grand.o"
xcrun swiftc -import-objc-header DSP/Grand.h "$scratch/Grand.o" -swift-version 5 -O -parse-as-library -target "$arch-apple-macosx14.0" Sources/*.swift -o "$app/Contents/MacOS/PianoLog"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict --verbose=2 "$app"
echo "已生成 $app ($mode)"
