#!/usr/bin/env bash
# Tests ubuntu_editor_target_platforms.sh. Run: .github/workflows/scripts/ubuntu_editor_target_platforms.test.sh
set -euo pipefail

script="$(dirname "$0")/ubuntu_editor_target_platforms.sh"
failures=0

expect_target_platforms() {
  local version="$1" expected="$2" actual
  actual=$("$script" "$version")
  if [ "$actual" = "$expected" ]; then
    echo "ok: $version"
  else
    echo "FAIL: $version"
    echo "  expected: $expected"
    echo "  actual:   $actual"
    failures=$((failures + 1))
  fi
}

expect_failure() {
  local description="$1"
  shift
  if "$script" "$@" > /dev/null 2>&1; then
    echo "FAIL: $description succeeded"
    failures=$((failures + 1))
  else
    echo "ok: $description fails"
  fi
}

without_coreclr='["base","linux-il2cpp","windows-mono","mac-mono","ios","android","webgl"]'
with_coreclr='["base","linux-il2cpp","windows-mono","mac-mono","ios","android","webgl","linux-coreclr","windows-coreclr","mac-coreclr"]'

expect_target_platforms 2022.3.62f1 "$without_coreclr"
expect_target_platforms 2023.2.20f1 "$without_coreclr"
expect_target_platforms 6000.0.61f1 "$without_coreclr"
expect_target_platforms 6000.6.12f1 "$without_coreclr"
expect_target_platforms 6000.7.0f1 "$with_coreclr"
expect_target_platforms 6000.10.1f1 "$with_coreclr"
expect_target_platforms 7000.0.0f1 "$with_coreclr"

expect_failure "no version" 
expect_failure "a version that is not one" not-a-version

if [ "$failures" -gt 0 ]; then
  echo "$failures test(s) failed"
  exit 1
fi
echo "All tests passed"
