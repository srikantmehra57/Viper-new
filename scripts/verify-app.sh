#!/bin/bash
set -euo pipefail

contents="${1:?Pass the path to Viper.app}/Contents"
plist="$contents/Info.plist"
plutil -lint "$plist"
if [[ "$(plutil -extract CFBundleExecutable raw "$plist")" != Viper ||
      "$(plutil -extract CFBundleIconFile raw "$plist")" != Viper ||
      ! -x "$contents/MacOS/Viper" ]]; then
    echo "Invalid Viper executable or icon configuration in $contents" >&2
    exit 1
fi
icons="$contents/Resources/CatalogIcons"
images=("$icons"/*.png)
fonts="$contents/Resources/Fonts"
for resource in "$fonts/FFL.txt" "$fonts"/Switzer-{Regular,Medium,Semibold,Bold}.otf "$contents/Resources/Viper.icns" "$icons/SOURCES.json" "${images[@]}"; do
    if [[ ! -s "$resource" ]]; then
        echo "Missing or empty resource: $resource" >&2
        exit 1
    fi
done
codesign --verify --deep --strict --verbose=2 "$1"
