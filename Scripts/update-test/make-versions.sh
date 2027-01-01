#!/bin/bash
# Makes pairs of versions for testing updates, with keys that are thrown away afterwards. Runs in the workflow.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
out=build/update-test
rm -rf "$out"; mkdir -p "$out"

# Certificates that nobody has to pay for, in a keychain of their own.
keychain=$work/test.keychain-db
security create-keychain -p test "$keychain"
security set-keychain-settings "$keychain"
security unlock-keychain -p test "$keychain"
security list-keychains -d user -s "$keychain" $(security list-keychains -d user | tr -d '"')
cat > "$work/certificate.cnf" <<'CNF'
[req]
distinguished_name = name
x509_extensions = extensions
prompt = no
[name]
CN = Mac Inventory Update Test
[extensions]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF
certificate() {
    /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$work/certificate.cnf" \
        -keyout "$work/$1.key" -out "$work/$1.crt" 2>/dev/null
    /usr/bin/openssl pkcs12 -export -inkey "$work/$1.key" -in "$work/$1.crt" -out "$work/$1.p12" -passout pass:test
    security import "$work/$1.p12" -k "$keychain" -P test -T /usr/bin/codesign >&2
    security set-key-partition-list -S apple-tool:,apple: -s -k test "$keychain" > /dev/null
    /usr/bin/openssl x509 -in "$work/$1.crt" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g'
}
first=$(certificate first)
second=$(certificate second)

UPDATE_KEY=$(/usr/bin/openssl rand -base64 32)
export UPDATE_KEY
cat > "$work/public.swift" <<'SWIFT'
import CryptoKit
import Foundation
let key = Data(base64Encoded: ProcessInfo.processInfo.environment["UPDATE_KEY"]!)!
print(try Curve25519.Signing.PrivateKey(rawRepresentation: key).publicKey.rawRepresentation.base64EncodedString())
SWIFT
public=$(swift "$work/public.swift")

# make <app to start from> <folder> <name> <identifier> <number> <certificate> <address of the folder>
make() {
    app="$out/$2/$5/$3.app"
    mkdir -p "$out/$2/$5"
    ditto "$1" "$app"
    plist="$app/Contents/Info.plist"
    plutil -replace CFBundleIdentifier -string "$4" "$plist"
    plutil -replace CFBundleName -string "$3" "$plist"
    plutil -replace CFBundleDisplayName -string "$3" "$plist"
    plutil -replace CFBundleVersion -string "$5" "$plist"
    plutil -replace CFBundleShortVersionString -string "Test $5" "$plist"
    plutil -replace SUPublicEDKey -string "$public" "$plist"
    plutil -replace SUFeedURL -string "$7/appcast.xml" "$plist"
    # On a real Mac, allowing Full Disk Access can quit the app. That shouldn't install the update yet.
    [ "$2/$5" = real/1 ] && plutil -replace SUEnableAutomaticChecks -bool NO "$plist"
    case $7 in http:*) plutil -replace NSAppTransportSecurity -json '{"NSAllowsLocalNetworking": true}' "$plist" ;; esac
    Scripts/sign-app.sh "$app" "$6"
    codesign -d -r- "$app" 2>/dev/null
}
# pair <folder> <certificate of version 1> <certificate of version 2>
pair() {
    name="Updates $1"
    id="io.github.erfanj.MacInventoryUpdates.$1"
    address="http://localhost:8123/$1"
    make "build/Probe.app" "$1" "$name" "$id" 1 "$2" "$address"
    make "build/Probe.app" "$1" "$name" "$id" 2 "$3" "$address"
    hdiutil create -quiet -volname "$name" -srcfolder "$out/$1/2" -format ULMO "$out/$1/update.dmg"
    Scripts/make-appcast.sh "$out/$1/2/$name.app" "$out/$1/update.dmg" "$address/update.dmg" > "$out/$1/appcast.xml"
    rm -rf "$out/$1/2"
}

pair certificate "$first" "$first"   # How it's meant to be.
pair adhoc - -                       # How it is today. The permission should get lost.
pair switched "$first" "$second"     # Another certificate, such as one from Apple later on.
pair off "$first" "$first"           # Automatic updates are switched off.
pair tampered "$first" "$first"      # Someone has changed the download.
printf x | dd of="$out/tampered/update.dmg" bs=1 seek=2000 conv=notrunc 2>/dev/null

# The same for a real Mac, without the probe. Version 2 comes from GitHub.
name="Mac Inventory Test"
address=https://raw.githubusercontent.com/$GITHUB_REPOSITORY/$GITHUB_REF_NAME/update-test
for number in 1 2; do
    make "build/Mac Inventory.app" real "$name" io.github.erfanj.MacInventoryTest $number "$first" "$address"
done
Scripts/make-disk-image.sh "$out/real/1/$name.app" "$out/real/Mac-Inventory-Test-1.dmg"
Scripts/make-disk-image.sh "$out/real/2/$name.app" "$out/real/Mac-Inventory-Test-2.dmg"
Scripts/make-appcast.sh "$out/real/2/$name.app" "$out/real/Mac-Inventory-Test-2.dmg" "$address/Mac-Inventory-Test-2.dmg" \
    > "$out/real/appcast.xml"
rm -rf "$out/real/1" "$out/real/2"

security delete-keychain "$keychain"
rm -rf "$work"
# Packed, because uploads don't keep links and permissions.
tar -C build -cf build/update-test.tar update-test
