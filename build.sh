#!/bin/sh
# Builds "Tissue Manager.app" into ./build.
#   --install   also puts it in /Applications
#   --dmg       also makes a disk image to hand out
set -e
cd "$(dirname "$0")"
# Xcode's Swift, not whichever toolchain is first on PATH: some development snapshots crash on SwiftTerm.
xcrun swift build -c release
app="build/Tissue Manager.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
xcrun actool Resources/AppIcon.icon --compile "$app/Contents/Resources" --app-icon AppIcon --platform macosx \
  --minimum-deployment-target 26.0 --output-partial-info-plist build/icon.plist >/dev/null
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
cp Vendor/SwiftTerm/LICENSE "$app/Contents/Resources/SwiftTerm-LICENSE.txt"
cp .build/release/TissueManager "$app/Contents/MacOS/"
strip -x "$app/Contents/MacOS/TissueManager"

# macOS ties Accessibility and Screen Recording to the signature. With a certificate of your own, named in .signing or
# $SIGNING_IDENTITY, they last across builds. Without one, each build has to be allowed again.
identity="${SIGNING_IDENTITY:-$(cat .signing 2>/dev/null || echo -)}"
codesign --force --options runtime --sign "$identity" "$app"

case "$1" in
--install)
  if pgrep -xq TissueManager; then echo "Quit Tissue Manager first, then run this again." >&2; exit 1; fi
  rm -rf "/Applications/Tissue Manager.app"
  cp -R "$app" /Applications/
  echo "Installed /Applications/Tissue Manager.app"
  ;;
--dmg)
  version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
  image="build/Tissue-Manager-$version.dmg"
  rm -rf build/image "$image"
  mkdir build/image
  cp -R "$app" build/image/
  ln -s /Applications build/image/Applications
  hdiutil create -quiet -volname "Tissue Manager" -srcfolder build/image -format UDZO "$image"
  rm -rf build/image
  echo "Made $image"
  ;;
esac
