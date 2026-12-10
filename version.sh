#!/bin/sh
# Versioning for GridTerm.
#
#   ./version.sh                      show the version and the notes waiting under "Unreleased"
#   ./version.sh patch|minor|major    release: turn "Unreleased" into the new version with today's date,
#                                     build the app, commit VERSION + CHANGELOG.md and tag vX.Y.Z
#
# While working, add one line per change under "## Unreleased" in CHANGELOG.md.
# NO_BUILD=1 skips the build (for trying the script).
set -e
cd "$(dirname "$0")"

CURRENT=$(cat VERSION)
unreleased() { awk '/^## /{inside = ($0 == "## Unreleased"); next} inside && /^- ./' CHANGELOG.md; }

if [ -z "$1" ]; then
  echo "GridTerm $CURRENT"
  NOTES=$(unreleased)
  if [ -n "$NOTES" ]; then echo "Unreleased:"; echo "$NOTES"; else echo "Nothing under Unreleased yet."; fi
  exit 0
fi

IFS=. read MAJOR MINOR PATCH < VERSION
case "$1" in
  major) MAJOR=$((MAJOR + 1)); MINOR=0; PATCH=0 ;;
  minor) MINOR=$((MINOR + 1)); PATCH=0 ;;
  patch) PATCH=$((PATCH + 1)) ;;
  *) echo "usage: $0 [patch|minor|major]"; exit 1 ;;
esac
NEW="$MAJOR.$MINOR.$PATCH"

# Refuse anything that would make a confusing release.
[ -n "$(unreleased)" ] || { echo "No notes under '## Unreleased' in CHANGELOG.md. Add what changed first."; exit 1; }
if git rev-parse -q --verify "refs/tags/v$NEW" >/dev/null; then echo "Tag v$NEW already exists."; exit 1; fi
DIRTY=$(git status --porcelain | grep -v -e ' CHANGELOG.md$' -e ' VERSION$' || true)
[ -z "$DIRTY" ] || { echo "Commit these changes first, so the release holds only the version bump:"; echo "$DIRTY"; exit 1; }

# "## Unreleased" becomes the new version; a fresh empty "## Unreleased" goes above it.
awk -v head="## $NEW — $(date +%Y-%m-%d)" '
  $0 == "## Unreleased" && !done { print; print ""; print head; done = 1; next }
  { print }' CHANGELOG.md > CHANGELOG.tmp && mv CHANGELOG.tmp CHANGELOG.md
echo "$NEW" > VERSION

[ -n "$NO_BUILD" ] || ./build.sh

git add VERSION CHANGELOG.md
git commit -q -m "release: v$NEW"
git tag "v$NEW"
echo "Released GridTerm $NEW (tag v$NEW)."
