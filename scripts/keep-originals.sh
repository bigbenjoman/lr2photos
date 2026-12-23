#!/bin/zsh
# usage: keep-originals.sh LIGHTROOM_ORIGINALS_DIR DEST
# Copies the non-RAW originals out of Lightroom's cache before it is cleared. Camera RAW exports are already exact; DNGs are not, as Lightroom writes into them.
# Uses APFS clones where possible. Never overwrites or removes anything, so it is safe to run again.
set -e
src=${1:A}; dest=$2; mkdir -p "$dest"; dest=${dest:A}; n=0
cd "$src"
find . -type f ! -name '.*' ! -iname '*.arw' ! -iname '*.nef' ! -iname '*.cr2' ! -iname '*.cr3' ! -iname '*.raf' -print0 |
while IFS= read -r -d '' f; do
  [[ -e "$dest/$f" ]] && continue
  mkdir -p "$dest/${f:h}"; tmp="$dest/$f.partial"
  { cp -c -p "$f" "$tmp" 2>/dev/null || cp -p "$f" "$tmp" } && mv -n "$tmp" "$dest/$f"
done
echo "kept: $(find "$dest" -type f ! -name '*.partial' | wc -l | tr -d ' ') files"
