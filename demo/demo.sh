#!/bin/sh
# Plays the demo on screen with invented windows. Run demo/build.sh first.
#
# Before you start:
#   - Quit the real Constellations (both would claim the same hotkeys).
#   - Have at least two desktops (Spaces) and start on the first one.
#   - Keep your hands off the keyboard while it runs.
#   - Give your terminal (or Claude) Accessibility permission, and the demo app
#     its own Accessibility permission on first launch.
#
# RECORD=1 sh demo/demo.sh   also records build/demo.mov
# REGION=x,y,w,h             screen region to record, in points (default below)
set -eu
cd "$(dirname "$0")/.."

DATA="$PWD/build/demo-data"
FIFO="$PWD/build/overlay.fifo"
STOP="$PWD/build/recorder.fifo"
REGION="${REGION:-0,0,1280,720}"

# ---- invented data ---------------------------------------------------------

make_data() {
  rm -rf "$DATA"
  mkdir -p "$DATA/Field Notes" "$DATA/Sources"

  cat > "$DATA/Chapter 3 draft.txt" <<'EOF'
Chapter 3: The Lighthouse Keeper's Garden

The wind had dropped by the time Marguerite reached the gate. Beyond it,
the garden climbed in uneven terraces toward the lamp room, every bed
edged with white-painted stones.

She counted the stones out of habit. Forty-one on the left, forty-one on
the right. Somebody had been here since the storm.
EOF

  cat > "$DATA/Outline.txt" <<'EOF'
Outline

1. Arrival at the island
2. The empty keeper's cottage
3. The garden (in progress)
4. The logbook
5. Leaving on the evening tide
EOF

  cat > "$DATA/Reading list.txt" <<'EOF'
Reading list

- A Short History of Lighthouses
- Tide Tables for Small Boats
- The Gardener's Year (1931 edition)
- Coastal Weather, Explained
EOF

  for name in "Tide pool survey.pdf" "Harbour map 1902.pdf" "Garden plan.pdf" "Weather log.csv"; do
    : > "$DATA/Sources/$name"
  done
  for name in "Sketch 1.png" "Sketch 2.png" "Notes.md"; do
    : > "$DATA/Field Notes/$name"
  done
}

# ---- driving the desktop ---------------------------------------------------

chord() { # key code with the Constellations modifiers
  osascript -e "tell application \"System Events\" to key code $1 using {control down, option down, command down}"
}

press() { # plain key code, optionally with a modifier list, e.g. press 124 "{control down}"
  osascript -e "tell application \"System Events\" to key code $1${2:+ using $2}"
}

type_slowly() {
  printf '%s\n' "$1" | fold -w1 | while IFS= read -r ch; do
    osascript -e "tell application \"System Events\" to keystroke \"$ch\""
    sleep 0.09
  done
}

caption() { printf '%s\n' "$1" >&3; }

place() { # app, window-name fragment, x1 y1 x2 y2
  osascript -e "tell application \"$1\" to set bounds of (first window whose name contains \"$2\") to {$3, $4, $5, $6}"
}

add_to_group() { # group name
  caption "⌃⌥⌘ G"
  chord 5
  sleep 0.9
  type_slowly "$1"
  sleep 0.5
  caption "↩"
  press 36
  sleep 1.6
}

cleanup() { # runs on every exit, so a failed run leaves nothing behind
  if [ -n "${RECORDER:-}" ]; then
    printf '\n' >&4 2>/dev/null || true
    wait "$RECORDER" 2>/dev/null || true
    exec 4>&- 2>/dev/null || true
  fi
  rm -f "$STOP"
  exec 3>&- 2>/dev/null || true
  osascript -e 'tell application "TextEdit" to close (every window whose name contains "Chapter 3" or name contains "Outline" or name contains "Reading list")' 2>/dev/null || true
  osascript -e 'tell application "Finder" to repeat with w in (get every Finder window whose name is "Sources")' -e 'close w' -e 'end repeat' 2>/dev/null || true
  pkill -f ConstellationsDemo.app || true
  pkill -f build/overlay || true
  rm -f "$FIFO"
}
trap cleanup EXIT
trap 'exit 1' INT TERM

# START_DELAY=5 gives you time to switch to the first desktop.
sleep "${START_DELAY:-0}"

# ---- the show --------------------------------------------------------------

make_data

rm -f "$FIFO"
mkfifo "$FIFO"
build/overlay "$REGION" < "$FIFO" &
OVERLAY=$!
exec 3> "$FIFO"

# Start with no saved groups. The demo app has its own bundle ID, so this
# never touches the real app's groups.
defaults delete local.constellations.demo 2>/dev/null || true

open build/ConstellationsDemo.app
sleep 2

if [ "${RECORD:-}" = 1 ]; then
  # screencapture -v stops when it reads a character, so it needs a stdin that
  # stays open. A fifo gives us one, and a newline on it ends the recording.
  rm -f "$STOP" build/demo.mov
  mkfifo "$STOP"
  screencapture -v -R "$REGION" "$PWD/build/demo.mov" < "$STOP" &
  RECORDER=$!
  exec 4> "$STOP"
  sleep 2
fi

open -a TextEdit "$DATA/Chapter 3 draft.txt"
sleep 1
place TextEdit "Chapter 3" 60 80 560 420
open -a TextEdit "$DATA/Outline.txt"
sleep 1
place TextEdit "Outline" 600 80 1080 340
open -a TextEdit "$DATA/Reading list.txt"
sleep 1
place TextEdit "Reading list" 640 380 1100 640
osascript -e "tell application \"Finder\"
  activate
  set w to make new Finder window to POSIX file \"$DATA/Sources\"
  set bounds of w to {120, 300, 600, 600}
  set sidebar width of w to 0
end tell"
sleep 1

# Group the windows. Each add acts on whichever window has focus.
osascript -e 'tell application "TextEdit" to activate' -e 'tell application "TextEdit" to set index of (first window whose name contains "Chapter 3") to 1'
sleep 0.6
add_to_group "Writing"
osascript -e 'tell application "TextEdit" to set index of (first window whose name contains "Outline") to 1'
sleep 0.6
add_to_group "Writing"
osascript -e 'tell application "TextEdit" to set index of (first window whose name contains "Reading list") to 1'
sleep 0.6
add_to_group "Research"
osascript -e 'tell application "Finder" to activate'
sleep 0.6
add_to_group "Research"

# Go to another desktop and summon.
caption "⌃ →"
press 124 "{control down}"
sleep 1.4
caption "⌃⌥⌘ P"
chord 35
sleep 1
type_slowly "Wri"
sleep 0.8
caption "↩"
press 36
sleep 3

caption "⌃⌥⌘ P"
chord 35
sleep 1
type_slowly "Res"
sleep 0.8
caption "↩"
press 36
sleep 3

sleep 1
