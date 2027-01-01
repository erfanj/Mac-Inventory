#!/bin/sh
# Writes the list of versions that the app looks for updates in. It only has the newest one. Needs a build of the app, as
# Sparkle's tools come with it, and the private key for updates in UPDATE_KEY.
#
#     UPDATE_KEY=… Scripts/make-appcast.sh <app> <its disk image> <address of the disk image> > appcast.xml
set -eu
app=$1
image=$2
address=$3
tools="$(cd "$(dirname "$0")/.." && pwd)/build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin"

info() { plutil -extract "$1" raw "$app/Contents/Info.plist"; }

signature=$(printf %s "$UPDATE_KEY" | "$tools/sign_update" --ed-key-file - "$image")
cat <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Mac Inventory</title>
    <item>
      <title>$(info CFBundleShortVersionString)</title>
      <sparkle:version>$(info CFBundleVersion)</sparkle:version>
      <sparkle:shortVersionString>$(info CFBundleShortVersionString)</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$(info LSMinimumSystemVersion)</sparkle:minimumSystemVersion>
      <enclosure url="$address" type="application/octet-stream" $signature/>
    </item>
  </channel>
</rss>
XML
