#!/bin/zsh
# usage: render.sh OUT_DIR FILE...   Renders copies of edited photos (with .xmp/.acr beside them) to FILE.EXT.jpg
set -e
here=${0:A:h}; out=${1:A}; shift; mkdir -p "$out"; log="$out/render.log"; : > "$log"
job=$(python3 -I -c 'import json,sys,os; print(json.dumps({"out":sys.argv[1],"log":sys.argv[2],"files":[os.path.abspath(f) for f in sys.argv[3:]]}))' "$out" "$log" "$@")
osascript - "var LR_JOB=$job; \$.evalFile('$here/render.jsx'); 'ok'" <<'A'
on run argv
  with timeout of 3600 seconds
    tell application "Adobe Photoshop 2027" to do javascript (item 1 of argv)
  end timeout
end run
A
cat "$log"
