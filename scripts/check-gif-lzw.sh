#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
[[ $# -gt 0 ]] || set -- dmd ldc2
for compiler do
    "$compiler" --version | sed -n '1,2p'
    "$compiler" -preview=dip1000 -w -unittest -main -Isource \
        source/compression/{core,bitstream,lzw}.d tests/{lzw_tests,gif_lzw_tests}.d \
        -of="$build/gif-lzw-tests"
    "$build/gif-lzw-tests"
    "$compiler" -preview=dip1000 -w -O -Isource source/compression/{core,bitstream,lzw}.d \
        scripts/gif-lzw-oracle.d -of="$build/gif-lzw-oracle"
    python3 scripts/check-gif-lzw.py "$build/gif-lzw-oracle"
done
