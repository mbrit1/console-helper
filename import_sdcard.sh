#!/bin/bash

# ---- config ----
SDCARDS=("SDCARD1" "SDCARD2")     # <-- put your two SD card names here
DEST="$HOME/{PATH_TO_DESTINATION_FOLDER}"  # <-- shared destination for both cards
VOLUME_ROOT="${VOLUMES_ROOT:-/Volumes}"
# ----------------

# Pick the mounted SD card
SRC=""
for CARD in "${SDCARDS[@]}"; do
  if [ -d "$VOLUME_ROOT/$CARD" ]; then
    SRC="$VOLUME_ROOT/$CARD"
    echo "Found SD card: $CARD ($SRC)"
    break
  fi
done

if [ -z "$SRC" ]; then
  echo "No SD card found. Exiting."
  exit 1
fi

mkdir -p "$DEST"

# Helper: get YYYYMMDD from file's creation (birth) time; fallback to mtime
get_date_for_file() {
  local f="$1"
  local birth
  birth=$(stat -f "%B" "$f" 2>/dev/null || echo 0)
  if [ "$birth" -gt 0 ] 2>/dev/null; then
    date -r "$birth" "+%Y%m%d"
  else
    local mod
    mod=$(stat -f "%m" "$f" 2>/dev/null || echo 0)
    date -r "$mod" "+%Y%m%d"
  fi
}

# --- spinner (foreground) ---
spinner() {
  local pid=$1
  local spin='|/-\'
  local i=0
  tput civis 2>/dev/null || true   # hide cursor
  while kill -0 "$pid" 2>/dev/null; do
    i=$(( (i+1) % 4 ))
    printf "\r[%c] Importing..." "${spin:$i:1}"
    sleep 0.1
  done
  printf "\r\033[K"                # clear line
  tput cnorm 2>/dev/null || true   # restore cursor
}

# Temp directory to pass counters and per-folder results back from the background process
RESULTS_DIR=$(mktemp -d -t sdimport.XXXXXX)
RESULTS_FILE="$RESULTS_DIR/counters"
NEW_FOLDER_COUNTS="$RESULTS_DIR/new-folder-counts"
EXISTING_FOLDER_COUNTS="$RESULTS_DIR/existing-folder-counts"
mkdir -p "$NEW_FOLDER_COUNTS"
mkdir -p "$EXISTING_FOLDER_COUNTS"
cleanup() { rm -rf "$RESULTS_DIR"; tput cnorm 2>/dev/null || true; }
trap cleanup EXIT

# --- the actual import work (background) ---
do_import() {
  local copied=0 skipped=0 errors=0

  while IFS= read -r -d '' FILE; do
    local CREATION_DATE TARGET BASENAME DESTFILE TARGET_WAS_CREATED COUNT_FILE COUNT
    CREATION_DATE=$(get_date_for_file "$FILE")
    TARGET="$DEST/$CREATION_DATE"
    TARGET_WAS_CREATED=0
    COUNT_FILE="$NEW_FOLDER_COUNTS/$CREATION_DATE"

    if [ ! -d "$TARGET" ]; then
      mkdir -p "$TARGET"
      TARGET_WAS_CREATED=1
      : > "$COUNT_FILE"
    elif [ ! -f "$COUNT_FILE" ]; then
      COUNT_FILE="$EXISTING_FOLDER_COUNTS/$CREATION_DATE"
      [ -f "$COUNT_FILE" ] || : > "$COUNT_FILE"
    fi

    BASENAME=$(basename "$FILE")
    DESTFILE="$TARGET/$BASENAME"

    if [ -e "$DESTFILE" ]; then
      skipped=$((skipped + 1))
      continue
    fi

    if cp -p "$FILE" "$DESTFILE"; then
      copied=$((copied + 1))
      if [ -f "$COUNT_FILE" ]; then
        COUNT=$(cat "$COUNT_FILE")
        printf '%d\n' "$((COUNT + 1))" > "$COUNT_FILE"
      fi
    else
      errors=$((errors + 1))
      if [ "$TARGET_WAS_CREATED" -eq 1 ] && [ -z "$(ls -A "$TARGET")" ]; then
        rmdir "$TARGET"
        rm -f "$COUNT_FILE"
      fi
    fi
  done < <(
    # Add/remove extensions as needed
    find "$SRC" -type f \( \
        -iname "*.jpg"  -o -iname "*.jpeg" -o -iname "*.png"  -o -iname "*.heic" -o -iname "*.heif" -o \
        -iname "*.tif"  -o -iname "*.tiff" -o -iname "*.dng"  -o -iname "*.cr2"  -o -iname "*.nef"  -o -iname "*.arw" -o -iname "*.raf" -o -iname "*.rw2" -o \
        -iname "*.mov"  -o -iname "*.mp4"  -o -iname "*.m4v"  -o -iname "*.avi"  -o -iname "*.mts"  -o -iname "*.3gp" \
      \) -print0
  )

  printf "COPIED=%d\nSKIPPED=%d\nERRORS=%d\n" "$copied" "$skipped" "$errors" > "$RESULTS_FILE"
}

# Run: import in background, spinner in foreground
do_import &
IMPORT_PID=$!
spinner "$IMPORT_PID"
wait "$IMPORT_PID"

# Read counters from the background job
# shellcheck disable=SC1090
. "$RESULTS_FILE"

echo "✅ Import complete!"
echo "   Copied : ${COPIED:-0}"
echo "   Skipped: ${SKIPPED:-0} (already existed)"
echo "   Errors : ${ERRORS:-0}"
if [ -n "$(find "$NEW_FOLDER_COUNTS" -type f -maxdepth 1 -size +0c)" ]; then
  echo
  echo "   New folders:"
  for COUNT_FILE in "$NEW_FOLDER_COUNTS"/*; do
    [ -s "$COUNT_FILE" ] || continue
    printf '   • %s — %s files\n' "$(basename "$COUNT_FILE")" "$(cat "$COUNT_FILE")"
  done
fi
if [ -n "$(find "$EXISTING_FOLDER_COUNTS" -type f -maxdepth 1 -size +0c)" ]; then
  echo
  echo "   Existing folders updated:"
  for COUNT_FILE in "$EXISTING_FOLDER_COUNTS"/*; do
    [ -s "$COUNT_FILE" ] || continue
    printf '   • %s — %s files\n' "$(basename "$COUNT_FILE")" "$(cat "$COUNT_FILE")"
  done
fi
echo "   Destination: $DEST"
