#!/usr/bin/env bash
# Builds this fork's FFmpeg (with the aeval filter) for every Apple platform on a Mac and
# releases its XCFrameworks here: what .github/workflows/aeval.yml does, for when no hosted
# macOS runner takes that job.
#
# Needs Xcode, Homebrew, python3 and an authenticated `gh`. Run from the repository root on
# the commit to build, with a clean tree:
#
#     scripts/build_aeval_ffmpeg.sh            # build, merge, check
#     scripts/build_aeval_ffmpeg.sh --release  # and upload to the ffmpeg-aeval-<commit> release
#
# The merged XCFrameworks and checksums.txt are left in dist/release.
set -euo pipefail

cd "$(dirname "$0")/.."
release=false
[ "${1:-}" = "--release" ] && release=true

if [ -n "$(git status --porcelain)" ]; then
  echo "the working tree has changes; commit or stash them first" >&2
  exit 1
fi
sha="$(git rev-parse HEAD)"

brew install autoconf automake libtool ninja rustup
python3 -m pip install --user meson==1.4.2 || python3 -m pip install --user --break-system-packages meson==1.4.2
export PATH="$(python3 -m site --user-base)/bin:$PATH"

rust_version="$(sed -n 's/^rust=//p' toolchain/apple.txt)"
test -n "$rust_version"
rustup toolchain install "$rust_version" --profile minimal --no-self-update \
  --component rustc,cargo,rust-std \
  --target aarch64-apple-ios,aarch64-apple-ios-sim,x86_64-apple-ios,aarch64-apple-tvos,aarch64-apple-tvos-sim

partials="$(mktemp -d)"
for leg in macos:macos maccatalyst:maccatalyst iphoneos:ios-device iphonesimulator:ios-simulator tvos:tvos-device tvsimulator:tvos-simulator; do
  name="${leg%%:*}"
  platform="${leg##*:}"
  echo "== ${name}"
  rm -rf dist
  make build use-prebuilt libs=FFmpeg platform="${platform}"
  mkdir -p "${partials}/apple-${name}"
  cp dist/release/*.zip "${partials}/apple-${name}/"
done
rm -rf dist
python3 scripts/merge_xcframeworks.py "${partials}" dist/release

check="$(mktemp -d)"
unzip -q dist/release/Libavfilter.xcframework.zip -d "${check}"
count=0
while IFS= read -r binary; do
  strings -a "${binary}" | grep -c "Filter audio signal according to a specified expression" > /dev/null \
    || { echo "no aeval in ${binary}" >&2; exit 1; }
  count=$((count + 1))
done < <(find "${check}" -type f -name Libavfilter)
test "${count}" -ge 6
echo "aeval is in all ${count} slices of Libavfilter"

cd dist/release
files=()
for name in Libavcodec Libavdevice Libavfilter Libavformat Libavutil Libswresample Libswscale; do
  test -f "${name}.xcframework.zip"
  files+=("${name}.xcframework.zip")
done
shasum -a 256 "${files[@]}" | tee checksums.txt

if $release; then
  tag="ffmpeg-aeval-${sha:0:12}"
  gh release create "${tag}" --target "${sha}" --title "FFmpeg with aeval (${sha:0:12})" \
    --notes "FFmpeg's Apple XCFrameworks built from ${sha} with the aeval filter enabled. Every other library is upstream's (edde746/mpv-build)." \
    "${files[@]}" checksums.txt
  echo "released ${tag}"
fi
