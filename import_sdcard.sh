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

sanitize_for_display() {
  LC_ALL=C printf '%s' "$1" | LC_ALL=C tr '\000-\037\177' '?'
}

# --- foreground status display ---
spinner() {
  local pid=$1
  local label=$2
  local spin='|/-\'
  local i=0
  tput civis 2>/dev/null || true   # hide cursor
  while true; do
    i=$(( (i+1) % 4 ))
    printf "\r[%c] %s" "${spin:$i:1}" "$label"
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.1
  done
  printf "\r\033[K"                # clear line
  tput cnorm 2>/dev/null || true   # restore cursor
}

write_progress() {
  local processed=$1 copied=$2 skipped=$3 errors=$4 filename=$5
  local progress_tmp="$PROGRESS_FILE.tmp"

  printf '%s\n%s\n%s\n%s\n%s\n' \
    "$processed" "$copied" "$skipped" "$errors" "$filename" > "$progress_tmp"
  mv "$progress_tmp" "$PROGRESS_FILE"
}

render_progress() {
  local total=$1
  local processed copied skipped errors filename columns max_filename percent filled empty bar i

  [ -f "$PROGRESS_FILE" ] || return
  exec 3< "$PROGRESS_FILE"
  IFS= read -r processed <&3 || processed=0
  IFS= read -r copied <&3 || copied=0
  IFS= read -r skipped <&3 || skipped=0
  IFS= read -r errors <&3 || errors=0
  IFS= read -r filename <&3 || filename=""
  exec 3<&-
  filename=$(sanitize_for_display "$filename")

  percent=$((processed * 100 / total))
  filled=$((processed * 20 / total))
  empty=$((20 - filled))
  bar=""
  for ((i = 0; i < filled; i++)); do bar="${bar}█"; done
  for ((i = 0; i < empty; i++)); do bar="${bar}░"; done

  columns=$(tput cols 2>/dev/null || echo 80)
  max_filename=$((columns - 68))
  [ "$max_filename" -lt 12 ] && max_filename=12
  if [ "${#filename}" -gt "$max_filename" ]; then
    filename="${filename:0:$((max_filename - 3))}..."
  fi

  printf "\r[%s] %3d%%  %d / %d files  •  %d copied, %d skipped, %d %s  •  %s" \
    "$bar" "$percent" "$processed" "$total" "$copied" "$skipped" "$errors" \
    "$([ "$errors" -eq 1 ] && echo error || echo errors)" "$filename"
}

progress_bar() {
  local pid=$1 total=$2

  tput civis 2>/dev/null || true
  while kill -0 "$pid" 2>/dev/null; do
    render_progress "$total"
    sleep 0.1
  done
  render_progress "$total"
  sleep 0.1
  printf "\r\033[K"
  tput cnorm 2>/dev/null || true
}

print_plain_progress() {
  local total=$1
  local processed copied skipped errors

  [ -f "$PROGRESS_FILE" ] || return
  exec 3< "$PROGRESS_FILE"
  IFS= read -r processed <&3 || processed=0
  IFS= read -r copied <&3 || copied=0
  IFS= read -r skipped <&3 || skipped=0
  IFS= read -r errors <&3 || errors=0
  exec 3<&-

  printf "Progress: %d / %d files • %d copied, %d skipped, %d %s\n" \
    "$processed" "$total" "$copied" "$skipped" "$errors" \
    "$([ "$errors" -eq 1 ] && echo error || echo errors)"
}

build_media_manifest() {
  find "$SRC" -type f \( \
      -iname "*.jpg"  -o -iname "*.jpeg" -o -iname "*.png"  -o -iname "*.heic" -o -iname "*.heif" -o \
      -iname "*.tif"  -o -iname "*.tiff" -o -iname "*.dng"  -o -iname "*.cr2"  -o -iname "*.nef"  -o -iname "*.arw" -o -iname "*.raf" -o -iname "*.rw2" -o \
      -iname "*.mov"  -o -iname "*.mp4"  -o -iname "*.m4v"  -o -iname "*.avi"  -o -iname "*.mts"  -o -iname "*.3gp" \
    \) -print0 > "$MANIFEST_FILE"
}

count_manifest_files() {
  local count=0 file
  while IFS= read -r -d '' file; do
    count=$((count + 1))
  done < "$MANIFEST_FILE"
  printf '%d\n' "$count"
}

# Temp directory to pass counters and per-folder results back from the background process
RESULTS_DIR=$(mktemp -d -t sdimport.XXXXXX)
RESULTS_FILE="$RESULTS_DIR/counters"
MANIFEST_FILE="$RESULTS_DIR/media-files"
PROGRESS_FILE="$RESULTS_DIR/progress"
NEW_FOLDER_COUNTS="$RESULTS_DIR/new-folder-counts"
EXISTING_FOLDER_COUNTS="$RESULTS_DIR/existing-folder-counts"
ERROR_DETAILS_DIR="$RESULTS_DIR/error-details"
mkdir -p "$NEW_FOLDER_COUNTS"
mkdir -p "$EXISTING_FOLDER_COUNTS"
mkdir -p "$ERROR_DETAILS_DIR"
cleanup() { rm -rf "$RESULTS_DIR"; tput cnorm 2>/dev/null || true; }
trap cleanup EXIT

# --- the actual import work (background) ---
do_import() {
  local copied=0 skipped=0 errors=0 processed=0 error_index=0

  write_progress "$processed" "$copied" "$skipped" "$errors" ""

  while IFS= read -r -d '' FILE; do
    local CREATION_DATE TARGET BASENAME DESTFILE TARGET_WAS_CREATED COUNT_FILE COUNT COPY_ERROR_FILE ERROR_SOURCE_FILE ERROR_REASON_FILE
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
    else
      COPY_ERROR_FILE="$RESULTS_DIR/copy-error"
      if cp -p "$FILE" "$DESTFILE" 2>"$COPY_ERROR_FILE"; then
        copied=$((copied + 1))
        rm -f "$COPY_ERROR_FILE"
        if [ -f "$COUNT_FILE" ]; then
          COUNT=$(cat "$COUNT_FILE")
          printf '%d\n' "$((COUNT + 1))" > "$COUNT_FILE"
        fi
      else
        errors=$((errors + 1))
        error_index=$((error_index + 1))
        ERROR_SOURCE_FILE="$ERROR_DETAILS_DIR/$error_index.source"
        ERROR_REASON_FILE="$ERROR_DETAILS_DIR/$error_index.reason"
        printf '%s\n' "$FILE" > "$ERROR_SOURCE_FILE"
        mv "$COPY_ERROR_FILE" "$ERROR_REASON_FILE"
        rm -f "$DESTFILE"
        if [ "$TARGET_WAS_CREATED" -eq 1 ] && [ -z "$(ls -A "$TARGET")" ]; then
          rmdir "$TARGET"
          rm -f "$COUNT_FILE"
        fi
      fi
    fi

    processed=$((processed + 1))
    write_progress "$processed" "$copied" "$skipped" "$errors" "$(basename "$FILE")"
  done < "$MANIFEST_FILE"

  printf "COPIED=%d\nSKIPPED=%d\nERRORS=%d\n" "$copied" "$skipped" "$errors" > "$RESULTS_FILE"
}

# Build the import manifest in the background, then use it for both total and import work.
build_media_manifest &
SCAN_PID=$!
if [ -t 1 ]; then
  spinner "$SCAN_PID" "Scanning media files..."
else
  echo "Scanning media files..."
fi
if ! wait "$SCAN_PID"; then
  echo "Media scan failed. Import aborted." >&2
  exit 1
fi

TOTAL_FILES=$(count_manifest_files)
if [ "$TOTAL_FILES" -gt 0 ]; then
  do_import &
  IMPORT_PID=$!
  if [ -t 1 ]; then
    progress_bar "$IMPORT_PID" "$TOTAL_FILES"
    wait "$IMPORT_PID"
  else
    wait "$IMPORT_PID"
    print_plain_progress "$TOTAL_FILES"
  fi
else
  do_import
  if [ ! -t 1 ]; then
    print_plain_progress "$TOTAL_FILES"
  fi
fi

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
if [ "${ERRORS:-0}" -gt 0 ]; then
  echo
  echo "   Error details:"
  for ERROR_SOURCE_FILE in "$ERROR_DETAILS_DIR"/*.source; do
    [ -f "$ERROR_SOURCE_FILE" ] || continue
    ERROR_REASON_FILE="${ERROR_SOURCE_FILE%.source}.reason"
    printf '   • %s\n' "$(sanitize_for_display "$(cat "$ERROR_SOURCE_FILE")")"
    if [ -s "$ERROR_REASON_FILE" ]; then
      sed 's/^/     /' "$ERROR_REASON_FILE"
    else
      echo "     Copy failed without an error message."
    fi
  done
fi
echo "   Destination: $DEST"

if [ "${ERRORS:-0}" -gt 0 ]; then
  exit 1
fi
