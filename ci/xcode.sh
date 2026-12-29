#!/bin/bash
# Picks the newest finished Xcode on this Mac, without sudo, for the steps that follow.
#   ci/xcode.sh        the newest one
#   ci/xcode.sh 27     the newest 27.x, or a clear message if there is none
set -euo pipefail
# shellcheck source=ci/common.sh
. "$(dirname "$0")/common.sh"

want="${1:-}" best='' best_version='' found=''
for app in "${CI_APPLICATIONS:-/Applications}"/Xcode*.app; do
  [ -d "$app/Contents/Developer" ] || continue
  real="$(cd "$app" && pwd -P)"
  version="$(plutil -extract CFBundleShortVersionString raw "$real/Contents/version.plist" 2>/dev/null)" || continue
  case "${real##*/}" in *[Bb]eta* | *[Cc]andidate*) continue ;; esac
  case "$found " in *" $version "*) ;; *) found="$found $version" ;; esac
  if [ -n "$want" ] && [ "${version%%.*}" != "$want" ]; then continue; fi
  newest="$(printf '%s\n%s\n' "$best_version" "$version" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)"
  if [ "$newest" != "$best_version" ]; then best="$real" best_version="$version"; fi
done

if [ -z "$best" ]; then
  stop "There's no Xcode${want:+ $want} on this Mac" "On it now:${found:- none}.
On GitHub Actions, Xcode 27 is on the \`xcode-27\` runner. On your own Mac, install it from https://developer.apple.com/download/applications/ and open it once."
fi
tell DEVELOPER_DIR "$best/Contents/Developer"
echo "Xcode $best_version, $best"
