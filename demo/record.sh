#!/bin/zsh
# Records the README GIFs into docs/: ./demo/record.sh [grid autocomplete themes]
set -e
cd ${0:A:h}/..
D=$(./demo/setup.sh)
NO_INSTALL=1 ./build.sh >/dev/null
defaults delete local.geminal.test >/dev/null 2>&1 || true
defaults write local.geminal.test font.size -float 14
mkdir -p docs
if (( $# )); then list=($@); else list=(grid autocomplete themes); fi
for s in $list; do
  GEMINAL_DEMO=$s GEMINAL_DEMO_OUT=$PWD/docs/$s.gif GEMINAL_DEMO_ZDOTDIR=$D/zdotdir GEMINAL_DEMO_DIR=$D/acme-web \
    ./Geminal.app/Contents/MacOS/Geminal
  echo "docs/$s.gif  $(du -h docs/$s.gif | cut -f1)"
done
