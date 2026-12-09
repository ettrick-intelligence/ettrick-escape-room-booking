#!/usr/bin/env bash
# Publish Escape Room Booking (Lite) to WordPress.org: replaces SVN trunk with the built plugin files and creates
# tags/<version>. Normally run by the "Publish to WordPress.org" GitHub workflow, never by hand.
#
# Environment:
#   VERSION        required. Must equal "Stable tag" in readme.txt (a typing check).
#   DRY_RUN        "true" (default) shows what would change and commits NOTHING. "false" commits.
#   SVN_USERNAME / SVN_PASSWORD   WordPress.org login, only needed when DRY_RUN=false (GitHub secrets).
#   SVN_URL        defaults to the real plugin; tests point it at a local file:// repository.
set -euo pipefail
cd "$(dirname "$0")/.."

SVN_URL="${SVN_URL:-https://plugins.svn.wordpress.org/ettrick-escape-room-booking}"
VERSION="${VERSION:?VERSION is required}"
DRY_RUN="${DRY_RUN:-true}"

fail() { echo "ERROR: $*" >&2; exit 1; }

stable_ver=$(grep -m1 -E '^Stable tag:' readme.txt | sed -E 's/Stable tag:[[:space:]]*//; s/[[:space:]]+$//')
[ "$VERSION" = "$stable_ver" ] || fail "You asked to publish '$VERSION' but readme.txt Stable tag is '$stable_ver'."
if [ "$DRY_RUN" != "true" ] && { [ -z "${SVN_USERNAME:-}" ] || [ -z "${SVN_PASSWORD:-}" ]; }; then
  fail "SVN_USERNAME and SVN_PASSWORD are not set (add the GitHub secrets), so a real publish is not possible."
fi

# Build the zip. build.sh also checks that the header, EERB_VERSION and Stable tag all agree.
tools/build.sh
zip="dist/ettrick-escape-room-booking-${VERSION}.zip"
[ -f "$zip" ] || fail "Expected $zip was not built."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
unzip -q "$zip" -d "$work/stage"
src="$work/stage/ettrick-escape-room-booking"

auth=(--non-interactive --no-auth-cache)
[ -n "${SVN_USERNAME:-}" ] && auth+=(--username "$SVN_USERNAME")
[ -n "${SVN_PASSWORD:-}" ] && auth+=(--password "$SVN_PASSWORD")

svn checkout --quiet "${auth[@]}" --depth immediates "$SVN_URL" "$work/svn"
svn update --quiet "${auth[@]}" --set-depth infinity "$work/svn/trunk"
if svn ls "${auth[@]}" "$SVN_URL/tags/$VERSION" >/dev/null 2>&1; then
  fail "tags/$VERSION already exists on WordPress.org. Bump the version number, then run again."
fi

# Make trunk match the built plugin exactly: copy in, add new files, remove files that no longer exist.
rsync -a --delete --exclude='.svn' "$src/" "$work/svn/trunk/"
svn add --force --quiet "$work/svn/trunk"
svn status "$work/svn/trunk" | sed -n 's/^![[:space:]]*//p' | while IFS= read -r f; do
  svn rm --force --quiet "$f" 2>/dev/null || true
done
if svn status "$work/svn/trunk" | grep -q '^!'; then fail "Some removed files could not be scheduled for deletion."; fi

changes=$(svn status "$work/svn/trunk" | wc -l | tr -d ' ')
echo "=== Changes to trunk ($changes) ==="
svn status "$work/svn/trunk" | sed "s#$work/svn/##"
echo "=== Will create tags/$VERSION from trunk ==="

if [ "$DRY_RUN" = "true" ]; then
  echo "DRY RUN: nothing was committed to WordPress.org."
  exit 0
fi

sha=$(git rev-parse --short HEAD 2>/dev/null || echo unknown)
if [ "$changes" -gt 0 ]; then
  svn commit "${auth[@]}" -m "Release $VERSION: plugin files built from GitHub commit $sha" "$work/svn/trunk"
fi
svn copy "${auth[@]}" -m "Tag $VERSION" "$SVN_URL/trunk" "$SVN_URL/tags/$VERSION"
echo "Published $VERSION to WordPress.org (trunk and tags/$VERSION)."
