#!/usr/bin/env bash
set -euo pipefail
preset="${1:?usage: tools/build.sh <preset name from game/export_presets.cfg> [release|debug]}"
mode="${2:-release}"
[[ "$mode" == release || "$mode" == debug ]] || { echo "Mode must be release or debug" >&2; exit 1; }
root="$(cd "$(dirname "$0")/.." && pwd)"
path="$(awk -v p="$preset" '
  /^\[preset\.[0-9]+\]$/ {inp=0}
  $0=="name=\"" p "\"" {inp=1}
  inp && /^export_path=/ {gsub(/^export_path="|"$/, ""); print; exit}
' "$root/game/export_presets.cfg")"
[[ -n "$path" ]] || { echo "Unknown preset: $preset" >&2; exit 1; }
if [[ "$preset" == Android && "$mode" == release && -z "${GODOT_ANDROID_KEYSTORE_RELEASE_PATH:-}" ]]; then
  echo "Android release builds need a keystore: set GODOT_ANDROID_KEYSTORE_RELEASE_PATH," >&2
  echo "GODOT_ANDROID_KEYSTORE_RELEASE_USER and GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD (or use 'debug')." >&2
  exit 1
fi
if [[ "$mode" == release && -n "$(git -C "$root" status --porcelain)" ]]; then
  echo "Release builds need a clean work tree (commit or discard changes first, or use 'debug')." >&2
  exit 1
fi

# The version comes from git (tools/version.sh). It ships as res://version.txt, which Net compares
# on join; the Android version name and code and the Windows file version (numbers only) are
# stamped into the presets for this export only.
# Debug builds join as "dev", like editor runs, so every test copy can play together
# (NET_VERSION overrides it, so a test build of another variant only meets its own copies).
version="$("$root/tools/version.sh")"
code="$("$root/tools/version.sh" code)"
net_version="$version"
[[ "$mode" == release ]] || net_version="${NET_VERSION:-dev}"
presets="$root/game/export_presets.cfg"
backup="$(mktemp)"
cp "$presets" "$backup"
restore() {
  cp "$backup" "$presets"
  rm -f "$backup" "$root/game/version.txt"
}
trap restore EXIT
printf '%s' "$net_version" >"$root/game/version.txt"
sed -i -e "s/^version\/code=.*/version\/code=$code/" -e "s/^version\/name=.*/version\/name=\"$version\"/" \
  -e "s/^application\/\(file\|product\)_version=.*/application\/\1_version=\"${version%%-*}.$code\"/" "$presets"
# The Android preset is the dev app (package id, name and icon), so editor deploys and debug APKs
# install beside the release app. Release builds switch to the release id, name and icon.
if [[ "$mode" == release ]]; then
  sed -i -e 's/^package\/unique_name="\(.*\)\.dev"$/package\/unique_name="\1"/' \
    -e 's/^package\/name="\(.*\) Dev"$/package\/name="\1"/' \
    -e 's/^\(launcher_icons\/[a-z_0-9]*="res:\/\/icon\)_dev\(.*\)"$/\1\2"/' \
    "$presets"
fi

mkdir -p "$(dirname "$root/game/$path")"
godot --headless --path "$root/game" --export-"$mode" "$preset"
echo "Built $version (code $code, joins as $net_version): $(realpath "$root/game/$path")"
