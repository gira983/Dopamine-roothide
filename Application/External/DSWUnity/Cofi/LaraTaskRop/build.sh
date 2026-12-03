#!/bin/sh
set -eu
SDK="${1:?sdk path}"
ROOT="$(cd "$(dirname "$0")/../../../../.." && pwd)"
COFI="$ROOT/Application/External/DSWUnity/Cofi"
LARA="$ROOT/Application/Dopamine/LaraPersistence"
OUT="${2:-$ROOT/out/Frameworks}"
mkdir -p "$OUT"
CC="${CC:-clang}"
"$CC" -dynamiclib -target arm64-apple-ios15.0 -isysroot "$SDK" \
  -fobjc-arc -fblocks -fmodules -fuse-ld="${LD:-lld-19}" -Wno-everything \
  -I "$COFI" -I "$COFI/kexploit" -I "$COFI/LaraTaskRop" \
  -I "$LARA" -I "$LARA/TaskRop" \
  -I "$ROOT/BaseBin/.include" -I "$ROOT/BaseBin/.include/libjailbreak" \
  "$COFI/LaraTaskRop/LaraBridge.m" \
  "$COFI/LaraTaskRop/LaraRW.m" \
  "$LARA/TaskRop/RemoteCall.m" \
  "$LARA/TaskRop/thread.m" \
  "$LARA/TaskRop/vm.m" \
  "$LARA/TaskRop/exc.m" \
  "$LARA/TaskRop/pac.m" \
  -undefined dynamic_lookup \
  -Wl,-install_name,@rpath/LaraTaskRop.dylib \
  -o "$OUT/LaraTaskRop.dylib"

if command -v ldid >/dev/null 2>&1; then ldid -S "$OUT/LaraTaskRop.dylib"; fi
