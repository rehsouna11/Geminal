#!/bin/sh
# Raises the version: ./version.sh patch|minor|major
# Writes VERSION and opens a new section at the top of CHANGELOG.md for the notes.
set -e
cd "$(dirname "$0")"
IFS=. read MAJOR MINOR PATCH < VERSION
case "$1" in
  major) MAJOR=$((MAJOR + 1)); MINOR=0; PATCH=0 ;;
  minor) MINOR=$((MINOR + 1)); PATCH=0 ;;
  patch) PATCH=$((PATCH + 1)) ;;
  *) echo "usage: $0 patch|minor|major"; exit 1 ;;
esac
NEW="$MAJOR.$MINOR.$PATCH"
echo "$NEW" > VERSION
awk -v head="## $NEW — $(date +%Y-%m-%d)" 'BEGIN{done=0} /^## / && !done {print head; print "- "; print ""; done=1} {print}' CHANGELOG.md > CHANGELOG.tmp && mv CHANGELOG.tmp CHANGELOG.md
echo "Version $NEW. Add the notes under its heading in CHANGELOG.md, then run ./build.sh"
