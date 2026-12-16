Run `bash scripts/prepare-fonts.sh` before the first SwiftPM build to fetch
[Switzer](https://www.fontshare.com/fonts/switzer) from Indian Type Foundry.
The script checks each face against its SHA-256 digest and keeps the original
Fontshare license alongside it. Keep the raw files out of source control.
The app registers the fonts only for the running process.
