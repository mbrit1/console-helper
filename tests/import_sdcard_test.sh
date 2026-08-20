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

test_reports_new_folder_with_copied_files() {
  local volumes_root="$TEST_ROOT/volumes"
  local home_root="$TEST_ROOT/home"
  local target_date
  local output

  mkdir -p "$volumes_root/SDCARD1"
  printf 'photo' > "$volumes_root/SDCARD1/first.jpg"
  target_date=$(date +%Y%m%d)

  output=$(HOME="$home_root" VOLUMES_ROOT="$volumes_root" bash "$SCRIPT" 2>&1) || fail "import failed: $output"

  assert_contains "$output" "Copied : 1"
  assert_contains "$output" "New folders:"
  assert_contains "$output" "$target_date — 1 files"
  [[ -f "$home_root/{PATH_TO_DESTINATION_FOLDER}/$target_date/first.jpg" ]] || fail "expected copied image"
}

test_reports_existing_folder_updates_without_counting_duplicates() {
  local volumes_root="$TEST_ROOT/existing/volumes"
  local home_root="$TEST_ROOT/existing/home"
  local destination="$home_root/{PATH_TO_DESTINATION_FOLDER}"
  local target_date
  local output

  target_date=$(date +%Y%m%d)
  mkdir -p "$volumes_root/SDCARD1" "$destination/$target_date"
  printf 'duplicate' > "$volumes_root/SDCARD1/duplicate.jpg"
  printf 'duplicate' > "$destination/$target_date/duplicate.jpg"
  printf 'new photo' > "$volumes_root/SDCARD1/second.jpg"

  output=$(HOME="$home_root" VOLUMES_ROOT="$volumes_root" bash "$SCRIPT" 2>&1) || fail "import failed: $output"

  assert_contains "$output" "Copied : 1"
  assert_contains "$output" "Skipped: 1 (already existed)"
  assert_contains "$output" "Existing folders updated:"
  assert_contains "$output" "$target_date — 1 files"
  assert_not_contains "$output" "New folders:"
}

test_reports_new_folder_with_copied_files
test_reports_existing_folder_updates_without_counting_duplicates
echo "PASS: import_sdcard.sh"
