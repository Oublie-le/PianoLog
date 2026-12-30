#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
scratch="${1:-$TMPDIR/PianoLog-Tests}"
mkdir -p "$scratch"
scratch="$(mktemp -d "$scratch/run.XXXXXX")"
edition="${2:-system}"
unset PIANOLOG_INSTRUMENTS PIANOLOG_BANK
xcrun clang -std=c11 -O3 -Wall -Wextra -Werror -mmacosx-version-min=14.0 -c DSP/Grand.c -o "$scratch/Grand.o"
case "$edition" in
    full)
        resources="${PIANOLOG_RESOURCES:-$PWD/build/PianoLog.app/Contents/Resources}"
        if [[ ! -f "$resources/Banks.json" || ! -d "$resources/Pianos" ]]; then
            echo "请先构建完整版，或指定 PIANOLOG_RESOURCES 指向完整版的 Contents/Resources。" >&2
            exit 1
        fi
        xcrun swiftc -swift-version 5 -O -parse-as-library -warnings-as-errors -target "$(uname -m)-apple-macosx14.0" Sources/BankCache.swift Tests/RestoreTest.swift -o "$scratch/RestoreTest"
        "$scratch/RestoreTest" "$resources" "$scratch/cache"
        export PIANOLOG_BANK="$scratch/cache/Salamander.bank" ;;
    packs)
        : "${PIANOLOG_PACKS:?请设置 PIANOLOG_PACKS 指向六个独立音色包的目录}"
        export PIANOLOG_INSTRUMENTS="$scratch/instruments"
        cp Resources/{Banks,Packs}.json "$scratch/"
        xcrun swiftc -import-objc-header DSP/Grand.h "$scratch/Grand.o" -swift-version 5 -O -parse-as-library -warnings-as-errors -target "$(uname -m)-apple-macosx14.0" Sources/{PianoEvent,PianoAudio,BankCache}.swift Tests/PackTest.swift -o "$scratch/PackTest"
        "$scratch/PackTest" "$scratch" ;;
    system) ;;
    *) echo "请选择 system、packs 或 full" >&2; exit 1 ;;
esac
base=(Sources/{PianoEvent,MIDIFile,Performance,PianoAudio,TakeStore}.swift)
function piano_test {
    local name="$1"
    shift
    xcrun swiftc -import-objc-header DSP/Grand.h "$scratch/Grand.o" -swift-version 5 -warnings-as-errors -target "$(uname -m)-apple-macosx14.0" -parse-as-library "$@" "Tests/$name.swift" -o "$scratch/$name"
    "$scratch/$name" "$scratch"
}
piano_test FileTest Sources/{PianoEvent,MIDIFile}.swift
piano_test SignatureTest Sources/{PianoEvent,MIDIFile,Performance}.swift
piano_test AudioTest Sources/{PianoEvent,PianoAudio}.swift
if [[ "$edition" != system ]]; then
    piano_test ToneTest Sources/{PianoEvent,PianoAudio}.swift
fi
piano_test StoreTest "${base[@]}"
if [[ "${PIANOLOG_SKIP_VIRTUAL_MIDI:-0}" != 1 ]]; then
    piano_test InputTest Sources/MIDIInput.swift
fi
piano_test MetronomeTest Sources/Metronome.swift
piano_test StudioTest "${base[@]}" Sources/{MIDIInput,Metronome,BankCache,Studio}.swift
setopt EXTENDED_GLOB
piano_test WindowTest Sources/*.swift~Sources/Application.swift
piano_test ExportDemo "${base[@]}"
echo "全部完成。测试文件位于 $scratch"
