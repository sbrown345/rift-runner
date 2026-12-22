#!/bin/bash
# Build Rift Runner for the fenix 9 Pro 51mm.
#   ./build.sh            release build  -> bin/RiftRunner.prg
#   ./build.sh run        build and push to a running Connect IQ simulator
#   ./build.sh trace      draw-call trace build -> bin/RiftTrace.prg
# The signing key comes from $CIQ_KEY (default: ./developer_key.der).
set -euo pipefail
cd "$(dirname "$0")"
CONFIG="$HOME/Library/Application Support/Garmin/ConnectIQ"
[ -d "$CONFIG" ] || CONFIG="$HOME/.Garmin/ConnectIQ"
SDK="${CIQ_SDK:-$(cat "$CONFIG/current-sdk.cfg")}"
SDK="${SDK%/}"
KEY="${CIQ_KEY:-developer_key.der}"
DEVICE=fenix9pro51mm
mkdir -p bin
case "${1:-build}" in
    trace)
        "$SDK/bin/monkeyc" -f trace.jungle -d "$DEVICE" -o bin/RiftTrace.prg -y "$KEY" -O 3p -w
        ;;
    *)
        "$SDK/bin/monkeyc" -f release.jungle -d "$DEVICE" -o bin/RiftRunner.prg -y "$KEY" -O 3p -r -w
        if [ "${1:-}" = run ]; then
            "$SDK/bin/monkeydo" bin/RiftRunner.prg "$DEVICE"
        fi
        ;;
esac
