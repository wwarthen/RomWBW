#!/bin/sh
#
# Build tpc.exe on Linux with the Open Watcom cross compiler (the same
# compiler Build-OW.cmd uses on Windows).  The output goes in this directory.
#
#   WATCOM=/path/to/open-watcom ./build-cross.sh
#
# WATCOM is the unpacked ow-snapshot.tar.xz from the Open Watcom v2 releases.
set -e

: "${WATCOM:?set WATCOM to the Open Watcom directory}"
HERE=$(cd "$(dirname "$0")" && pwd)
export WATCOM
export INCLUDE="$WATCOM/h:$WATCOM/h/nt"
export PATH="$WATCOM/binl64:$WATCOM/binl:$PATH"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

(cd "$work" && wcl386 -bt=nt -l=nt -zq -za99 -fe=tpc.exe "$HERE/../unix/tpc/tpc.c")
cp "$work/tpc.exe" "$HERE/"
ls -l "$HERE/tpc.exe"
