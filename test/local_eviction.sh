#!/bin/sh
# Run from the repository root with the project's libtorrent on PKG_CONFIG_PATH.
set -eu
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir "$dir/seed" "$dir/client"
${CXX:-g++} -std=c++14 -pthread -I. test/integration/local_eviction.cpp \
    $(pkg-config --static --cflags --libs libtorrent-rasterbar) -o "$dir/test"
(cd "$dir" && timeout 50 ./test)
