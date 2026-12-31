#!/bin/bash
# Builds "Band to MIDI.app" for Apple silicon and Intel Macs, and a zip of it, in dist/.
set -euo pipefail
cd "$(dirname "$0")/.."

version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
app="dist/Band to MIDI.app"
zip="dist/Band-to-MIDI-$version.zip"
rm -rf "$app" "$zip"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

# Each processor type gets its own build folder, so that both can build at the same time.
builds=()
for arch in arm64 x86_64; do
    swift build --configuration release --product BandToMIDI \
        --triple "$arch-apple-macosx13.0" --scratch-path ".build/$arch" &
    builds+=($!)
done
for build in "${builds[@]}"; do wait "$build"; done
lipo -create .build/{arm64,x86_64}/release/BandToMIDI -output "$app/Contents/MacOS/BandToMIDI"
# Without this, the app would have the name and folders of whoever built it in its debug symbols.
strip -S "$app/Contents/MacOS/BandToMIDI"

cp Resources/Info.plist "$app/Contents/"
cp Resources/AppIcon.icns "$app/Contents/Resources/"

# An ad-hoc signature is enough to run the app, but it doesn't identify a developer. That's why
# macOS asks for confirmation the first time someone opens a downloaded copy.
codesign --force --sign - "$app"

# Leaves out Finder metadata. Some unzip tools would turn it into extra files, which break the signature.
ditto -c -k --norsrc --noextattr --keepParent "$app" "$zip"
echo "Built $zip"
