#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
fonts=Sources/Viper/Fonts
faces=(Regular Medium Semibold Bold)
verify() {
    (cd "$1" && test -s FFL.txt && shasum -a 256 -c --quiet <<'CHECKSUMS'
6208450253b06898c2b58b38d8dab5f6a35059b3fd9b25ab98c5f25cfeeebee7  Switzer-Regular.otf
dc1000a1cfd8e9269bd4c26630966e67f9bbb3abe6689aac3d913e99927c6825  Switzer-Medium.otf
0b1652d8384fcd5038dc19317ab0e0c4f4b7317e6a9729d8ef38fba375b01921  Switzer-Semibold.otf
b15598c52907497ac7a014658c335e10f8f6b878ea82c79decd117e926a74b02  Switzer-Bold.otf
CHECKSUMS
    )
}
if verify "$fonts"; then exit 0; fi
scratch="$(mktemp -d)"
trap 'rm -r "$scratch"' EXIT
archive="${1:-$scratch/switzer.zip}"
if [[ $# == 0 ]]; then
    curl --fail --silent --show-error --location --retry 2 \
        https://api.fontshare.com/v2/fonts/download/switzer -o "$archive"
fi
for face in "${faces[@]}"; do
    unzip -p "$archive" "Switzer_Complete/Fonts/OTF/Switzer-$face.otf" > "$scratch/Switzer-$face.otf"
done
unzip -p "$archive" Switzer_Complete/License/FFL.txt > "$scratch/FFL.txt"
verify "$scratch"
cp "$scratch"/*.otf "$scratch/FFL.txt" "$fonts/"
