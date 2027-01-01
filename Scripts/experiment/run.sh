#!/bin/bash
# Temporary: finds out how macOS behaves. Usage: run.sh <folder for the results>
mkdir -p "$1"; results="$(cd "$1" && pwd)"; here="$(cd "$(dirname "$0")" && pwd)"
say() { echo; echo "=== $*"; }
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }

say "Opening thousands of folders in an outline view"
swiftc -O -swift-version 5 -o "$results/outline" "$here/outline.swift" 2>&1 | grep error
limit 110 "$results/outline"
rm -f "$results/outline"

exit 0
