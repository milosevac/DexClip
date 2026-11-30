#!/bin/bash
# Compila DexClip e crea DexClip.dmg (richiede macOS + Command Line Tools)
set -e
cd "$(dirname "$0")"
./build.sh
rm -rf dmg_staging DexClip.dmg
mkdir dmg_staging
cp -R DexClip.app dmg_staging/
ln -s /Applications dmg_staging/Applications
hdiutil create -volname "DexClip" -srcfolder dmg_staging -ov -format UDZO DexClip.dmg
rm -rf dmg_staging
echo "Creato: $(pwd)/DexClip.dmg"
