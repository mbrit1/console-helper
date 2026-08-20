#!/bin/bash

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$SCRIPT_DIR/import_sdcard.sh"
TEST_ROOT=$(mktemp -d -t sdimport-test.XXXXXX)

cleanup() {
  rm -rf "$TEST_ROOT"
}
trap cleanup EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  [[ "$haystack" == *"$needle"* ]] || fail "expected output to contain: $needle"
}

assert_not_contains() {
  local haystack="$1"
  local needle="$2"
  [[ "$haystack" != *"$needle"* ]] || fail "did not expect output to contain: $needle"
}

assert_equals() {
  local actual="$1"
  local expected="$2"
  [[ "$actual" = "$expected" ]] || fail "expected: $expected; actual: $actual"
}

test_reports_new_folder_with_copied_files() {
  local volumes_root="$TEST_ROOT/volumes"
  local home_root="$TEST_ROOT/home"
  local fake_bin="$TEST_ROOT/bin"
  local target_date
  local output
  local status

  mkdir -p "$volumes_root/SDCARD1" "$fake_bin"
  printf 'photo' > "$volumes_root/SDCARD1/first.jpg"
  printf '%s\n' \
    '#!/bin/bash' \
    'sleep 0.2' \
    'exec /bin/cp "$@"' > "$fake_bin/cp"
  chmod +x "$fake_bin/cp"
  target_date=$(date +%Y%m%d)

  if output=$(HOME="$home_root" VOLUMES_ROOT="$volumes_root" PATH="$fake_bin:$PATH" bash "$SCRIPT" 2>&1); then status=0; else status=$?; fi

  assert_equals "$status" "0"
  assert_contains "$output" "Copied : 1"
  assert_contains "$output" "New folders:"
  assert_contains "$output" "$target_date — 1 files"
  assert_contains "$output" "Scanning media files..."
  assert_contains "$output" "Progress: 1 / 1 files • 1 copied, 0 skipped, 0 errors"
  assert_not_contains "$output" $'\033['
  [[ -f "$home_root/{PATH_TO_DESTINATION_FOLDER}/$target_date/first.jpg" ]] || fail "expected copied image"
}

test_reports_existing_folder_updates_without_counting_duplicates() {
  local volumes_root="$TEST_ROOT/existing/volumes"
  local home_root="$TEST_ROOT/existing/home"
  local destination="$home_root/{PATH_TO_DESTINATION_FOLDER}"
  local target_date
  local output
  local status

  target_date=$(date +%Y%m%d)
  mkdir -p "$volumes_root/SDCARD1" "$destination/$target_date"
  printf 'duplicate' > "$volumes_root/SDCARD1/duplicate.jpg"
  printf 'duplicate' > "$destination/$target_date/duplicate.jpg"
  printf 'new photo' > "$volumes_root/SDCARD1/second.jpg"

  if output=$(HOME="$home_root" VOLUMES_ROOT="$volumes_root" bash "$SCRIPT" 2>&1); then status=0; else status=$?; fi

  assert_equals "$status" "0"
  assert_contains "$output" "Copied : 1"
  assert_contains "$output" "Skipped: 1 (already existed)"
  assert_contains "$output" "Existing folders updated:"
  assert_contains "$output" "$target_date — 1 files"
  assert_contains "$output" "Progress: 2 / 2 files • 1 copied, 1 skipped, 0 errors"
  assert_not_contains "$output" $'\033['
  assert_not_contains "$output" "New folders:"
}

test_reports_copy_error_details_and_removes_empty_new_folder() {
  local volumes_root="$TEST_ROOT/error/volumes"
  local home_root="$TEST_ROOT/error/home"
  local destination="$home_root/{PATH_TO_DESTINATION_FOLDER}"
  local fake_bin="$TEST_ROOT/error/bin"
  local source_file="$volumes_root/SDCARD1/broken.jpg"
  local target_date
  local output
  local status

  target_date=$(date +%Y%m%d)
  mkdir -p "$volumes_root/SDCARD1" "$fake_bin"
  printf 'photo' > "$source_file"
  printf '%s\n' \
    '#!/bin/bash' \
    'if [ "$2" = "$FAIL_SOURCE" ]; then' \
    '  echo "forced copy failure" >&2' \
    '  exit 1' \
    'fi' \
    'exec /bin/cp "$@"' > "$fake_bin/cp"
  chmod +x "$fake_bin/cp"

  if output=$(HOME="$home_root" VOLUMES_ROOT="$volumes_root" FAIL_SOURCE="$source_file" PATH="$fake_bin:$PATH" bash "$SCRIPT" 2>&1); then status=0; else status=$?; fi

  assert_equals "$status" "1"
  assert_contains "$output" "Errors : 1"
  assert_contains "$output" "Error details:"
  assert_contains "$output" "$source_file"
  assert_contains "$output" "forced copy failure"
  assert_contains "$output" "Progress: 1 / 1 files • 0 copied, 0 skipped, 1 error"
  assert_not_contains "$output" $'\033['
  [[ ! -d "$destination/$target_date" ]] || fail "expected empty failed-import folder to be removed"
}

test_removes_partial_file_after_copy_failure() {
  local volumes_root="$TEST_ROOT/partial/volumes"
  local home_root="$TEST_ROOT/partial/home"
  local destination="$home_root/{PATH_TO_DESTINATION_FOLDER}"
  local fake_bin="$TEST_ROOT/partial/bin"
  local source_file="$volumes_root/SDCARD1/partial.jpg"
  local target_date
  local output

  target_date=$(date +%Y%m%d)
  mkdir -p "$volumes_root/SDCARD1" "$fake_bin"
  printf 'complete photo' > "$source_file"
  printf '%s\n' \
    '#!/bin/bash' \
    'printf partial > "$3"' \
    'echo "forced partial copy" >&2' \
    'exit 1' > "$fake_bin/cp"
  chmod +x "$fake_bin/cp"

  output=$(HOME="$home_root" VOLUMES_ROOT="$volumes_root" PATH="$fake_bin:$PATH" bash "$SCRIPT" 2>&1) || true

  assert_contains "$output" "forced partial copy"
  [[ ! -e "$destination/$target_date/partial.jpg" ]] || fail "expected partial destination file to be removed"
}

test_escapes_control_characters_in_error_paths() {
  local volumes_root="$TEST_ROOT/control/volumes"
  local home_root="$TEST_ROOT/control/home"
  local fake_bin="$TEST_ROOT/control/bin"
  local filename=$'unsafe\033[2J.jpg'
  local output

  mkdir -p "$volumes_root/SDCARD1" "$fake_bin"
  printf 'photo' > "$volumes_root/SDCARD1/$filename"
  printf '%s\n' \
    '#!/bin/bash' \
    'echo "forced copy failure" >&2' \
    'exit 1' > "$fake_bin/cp"
  chmod +x "$fake_bin/cp"

  output=$(HOME="$home_root" VOLUMES_ROOT="$volumes_root" PATH="$fake_bin:$PATH" bash "$SCRIPT" 2>&1) || true

  assert_contains "$output" "unsafe?[2J.jpg"
  assert_not_contains "$output" $'\033[2J'
}

test_fails_when_media_scan_fails() {
  local volumes_root="$TEST_ROOT/scan-error/volumes"
  local home_root="$TEST_ROOT/scan-error/home"
  local fake_bin="$TEST_ROOT/scan-error/bin"
  local output
  local status

  mkdir -p "$volumes_root/SDCARD1" "$fake_bin"
  printf '%s\n' \
    '#!/bin/bash' \
    'echo "forced scanner failure" >&2' \
    'exit 23' > "$fake_bin/find"
  chmod +x "$fake_bin/find"

  if output=$(HOME="$home_root" VOLUMES_ROOT="$volumes_root" PATH="$fake_bin:$PATH" bash "$SCRIPT" 2>&1); then status=0; else status=$?; fi

  [[ "$status" -ne 0 ]] || fail "expected failed media scan to return a failure status"
  assert_contains "$output" "forced scanner failure"
  assert_not_contains "$output" "Import complete!"
}

test_escapes_control_characters_in_progress_filename() {
  local volumes_root="$TEST_ROOT/progress-control/volumes"
  local home_root="$TEST_ROOT/progress-control/home"
  local fake_bin="$TEST_ROOT/progress-control/bin"
  local filename=$'unsafe\033[2J.jpg'
  local output

  mkdir -p "$volumes_root/SDCARD1" "$fake_bin"
  printf 'photo' > "$volumes_root/SDCARD1/$filename"
  printf '%s\n' \
    '#!/bin/bash' \
    'sleep 0.2' \
    'exec /bin/cp "$@"' > "$fake_bin/cp"
  chmod +x "$fake_bin/cp"

  output=$(HOME="$home_root" VOLUMES_ROOT="$volumes_root" PATH="$fake_bin:$PATH" /usr/bin/script -q /dev/null bash "$SCRIPT" 2>&1) || fail "import failed: $output"

  assert_contains "$output" "unsafe?"
  assert_not_contains "$output" $'unsafe\033[2J.jpg'
}

test_omits_conditional_sections_when_no_folder_is_updated() {
  local volumes_root="$TEST_ROOT/skipped/volumes"
  local home_root="$TEST_ROOT/skipped/home"
  local destination="$home_root/{PATH_TO_DESTINATION_FOLDER}"
  local target_date
  local output
  local status

  target_date=$(date +%Y%m%d)
  mkdir -p "$volumes_root/SDCARD1" "$destination/$target_date"
  printf 'duplicate' > "$volumes_root/SDCARD1/duplicate.jpg"
  printf 'duplicate' > "$destination/$target_date/duplicate.jpg"

  if output=$(HOME="$home_root" VOLUMES_ROOT="$volumes_root" bash "$SCRIPT" 2>&1); then status=0; else status=$?; fi

  assert_equals "$status" "0"
  assert_contains "$output" "Copied : 0"
  assert_contains "$output" "Skipped: 1 (already existed)"
  assert_not_contains "$output" "New folders:"
  assert_not_contains "$output" "Existing folders updated:"
  assert_not_contains "$output" "Error details:"
  assert_contains "$output" "Scanning media files..."
  assert_contains "$output" "Progress: 1 / 1 files • 0 copied, 1 skipped, 0 errors"
  assert_not_contains "$output" $'\033['
}

test_reports_empty_import_successfully() {
  local volumes_root="$TEST_ROOT/empty/volumes"
  local home_root="$TEST_ROOT/empty/home"
  local output
  local status

  mkdir -p "$volumes_root/SDCARD1"

  if output=$(HOME="$home_root" VOLUMES_ROOT="$volumes_root" bash "$SCRIPT" 2>&1); then status=0; else status=$?; fi

  assert_equals "$status" "0"
  assert_contains "$output" "Copied : 0"
  assert_contains "$output" "Skipped: 0 (already existed)"
  assert_contains "$output" "Errors : 0"
  assert_contains "$output" "Progress: 0 / 0 files • 0 copied, 0 skipped, 0 errors"
  assert_not_contains "$output" $'\033['
}

test_renders_progress_bar_in_a_terminal() {
  local volumes_root="$TEST_ROOT/terminal/volumes"
  local home_root="$TEST_ROOT/terminal/home"
  local fake_bin="$TEST_ROOT/terminal/bin"
  local output
  local status

  mkdir -p "$volumes_root/SDCARD1" "$fake_bin"
  printf 'photo' > "$volumes_root/SDCARD1/terminal.jpg"
  printf '%s\n' \
    '#!/bin/bash' \
    'sleep 0.2' \
    'exec /bin/cp "$@"' > "$fake_bin/cp"
  chmod +x "$fake_bin/cp"

  if output=$(HOME="$home_root" VOLUMES_ROOT="$volumes_root" PATH="$fake_bin:$PATH" /usr/bin/script -q /dev/null bash "$SCRIPT" 2>&1); then status=0; else status=$?; fi

  assert_equals "$status" "0"
  assert_contains "$output" "100%  1 / 1 files"
  assert_contains "$output" "terminal.jpg"
}

test_reports_new_folder_with_copied_files
test_reports_existing_folder_updates_without_counting_duplicates
test_reports_copy_error_details_and_removes_empty_new_folder
test_removes_partial_file_after_copy_failure
test_escapes_control_characters_in_error_paths
test_fails_when_media_scan_fails
test_escapes_control_characters_in_progress_filename
test_omits_conditional_sections_when_no_folder_is_updated
test_reports_empty_import_successfully
test_renders_progress_bar_in_a_terminal
echo "PASS: import_sdcard.sh"
