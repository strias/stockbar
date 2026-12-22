#!/bin/zsh
# Makes dist/veostocks.dmg with a designed window: the background from art/dmg-background.tiff,
# the app on the left and Applications on the right, no toolbar. Finder writes the layout, so
# macOS can ask once to let the terminal control Finder.
set -e
cd "$(dirname "$0")/.."
[[ -e /Volumes/VeoStocks ]] && { echo "eject the disk named VeoStocks first: Finder finds the disk by its name"; exit 1; }
rm -rf dist/dmg dist/rw.dmg dist/veostocks.dmg
mkdir -p dist/dmg/.background
cp -R dist/VeoStocks.app dist/dmg/
ln -s /Applications dist/dmg/Applications
cp art/dmg-background.tiff dist/dmg/.background/background.tiff
cp art/AppIcon.icns dist/dmg/.VolumeIcon.icns
hdiutil create -quiet -volname VeoStocks -srcfolder dist/dmg -fs HFS+ -format UDRW -size 20m dist/rw.dmg
hdiutil attach -quiet -noautoopen dist/rw.dmg
xcrun SetFile -a C /Volumes/VeoStocks  # use .VolumeIcon.icns as the disk icon
osascript <<'OSA'
tell application "Finder"
    tell disk "VeoStocks"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set bounds of container window to {200, 120, 860, 520}
        set o to icon view options of container window
        set arrangement of o to not arranged
        set icon size of o to 112
        set text size of o to 13
        set background picture of o to file ".background:background.tiff"
        set position of item "VeoStocks.app" of container window to {165, 190}
        set position of item "Applications" of container window to {495, 190}
        close
        open
        update without registering applications
        delay 2
        close
    end tell
end tell
OSA
sync
hdiutil detach -quiet /Volumes/VeoStocks
hdiutil convert -quiet dist/rw.dmg -format UDZO -o dist/veostocks.dmg
rm -rf dist/rw.dmg dist/dmg
