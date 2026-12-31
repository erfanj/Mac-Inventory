#!/bin/sh
# Prints what's new in the version that's set in the Xcode project, for its page on GitHub.
#
#     Scripts/release-notes.sh             What's new, from CHANGELOG.md
#     Scripts/release-notes.sh --version   Only the number of the version
#     Scripts/release-notes.sh --check     Nothing, but fails if this version can't be published
set -eu
cd "$(dirname "$0")/.."

version=$(sed -n 's/.*MARKETING_VERSION = \(.*\);/\1/p' MacInventory.xcodeproj/project.pbxproj | sort -u)
# On GitHub, a new line in the notes would be a new line on the page. So each point has to be on a line of its own.
notes=$(awk -v title="## $version" '
    /^## / { isWanted = ($0 == title); next }
    isWanted && /^ / { sub(/^ */, " "); text = text $0; next }
    isWanted { text = text "\n" $0 }
    END { gsub(/^\n+|\n+$/, "", text); print text }' CHANGELOG.md)

fail() {
    echo "$1" >&2
    exit 1
}

case "${1:-}" in
--version) echo "$version" ;;
--check)
    # GitHub only lets a workflow publish what's on the main branch.
    [ "${GITHUB_REF:-}" = refs/heads/main ] || fail "Only the main branch can be published. Merge the changes first."
    [ -n "$notes" ] || fail "CHANGELOG.md doesn't say what's new in version $version."
    ! git ls-remote --exit-code origin "refs/tags/v$version" > /dev/null || fail "Version $version is already published."
    ;;
*)
    echo "$notes"
    echo
    echo "For Macs with Apple silicon and macOS 15 or later. This app isn't notarized by Apple yet, so macOS stops it when" \
        "you open it for the first time. [Here's how to let it in.](https://erfanj.github.io/mac-inventory/#first-time)"
    ;;
esac
