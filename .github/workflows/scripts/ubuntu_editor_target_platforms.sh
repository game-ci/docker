#!/usr/bin/env bash
# Prints, as a JSON array, the target platforms that get an Ubuntu editor image for a Unity editor version.
# Usage: ubuntu_editor_target_platforms.sh <editorVersion>
set -euo pipefail

version="${1:?Usage: ubuntu_editor_target_platforms.sh <editorVersion>}"

if ! [[ "$version" =~ ^([0-9]+)\.([0-9]+)\. ]]; then
  echo "Not a Unity editor version: $version" >&2
  exit 1
fi
major="${BASH_REMATCH[1]}"
minor="${BASH_REMATCH[2]}"

# "base" installs no modules: the Linux editor builds Linux (Mono) players by itself.
targetPlatforms=(base linux-il2cpp windows-mono mac-mono ios android webgl)

# Unity ships the CoreCLR (Experimental) build support modules from 6000.7.
if ((major > 6000 || (major == 6000 && minor >= 7))); then
  targetPlatforms+=(linux-coreclr windows-coreclr mac-coreclr)
fi

printf '%s\n' "${targetPlatforms[@]}" | jq -R . | jq -sc .
