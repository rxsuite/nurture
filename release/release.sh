#!/bin/sh
# Makes the notarised app and download using the Apple account signed in to Xcode (no passwords here).
# Output: release/out/Nurture.app and release/out/Nurture.zip. Run release/tools.sh first.
# Step 1: "sh release/release.sh" builds and uploads. Step 2: "sh release/release.sh fetch" once Apple has finished.
set -eu
cd "$(dirname "$0")/.."
W=release/out/work
TEAM=N4A6492FF4
options() {
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>method</key><string>developer-id</string><key>teamID</key><string>%s</string><key>signingStyle</key><string>automatic</string><key>destination</key><string>%s</string></dict></plist>\n' $TEAM "$1" > $W/$1.plist
}
if [ "${1:-}" = fetch ]; then
  rm -rf release/out/Nurture.app release/out/Nurture.zip
  xcodebuild -exportNotarizedApp -archivePath $W/N.xcarchive -exportPath release/out
  xcrun stapler validate release/out/Nurture.app
  spctl -a -t exec -vv release/out/Nurture.app
  ditto -c -k --keepParent release/out/Nurture.app release/out/Nurture.zip
  shasum -a 256 release/out/Nurture.zip
  exit 0
fi
[ -x release/cache/tools/bin/node ] || { echo "Run release/tools.sh first."; exit 1; }
sh build.sh
rm -rf release/out && mkdir -p $W/N.xcarchive/Products/Applications
APP=$W/N.xcarchive/Products/Applications/Nurture.app
cp -R dist/Nurture.app "$APP"
cp -R release/cache/tools "$APP/Contents/Resources/tools"
ID=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/{print $2; exit}')
sign() { codesign --force --options runtime --sign "$ID" "$@"; }
# Inside-out. Xcode re-signs with Developer ID on export and keeps these entitlements.
find "$APP/Contents/Resources/tools" -type f | while read -r f; do
  case "$(file -b "$f")" in
    *Mach-O*) case "$(basename "$f")" in node|workerd|vercel) sign --entitlements Resources/node.entitlements "$f";; *) sign "$f";; esac;;
  esac
done
sign --identifier com.ollie.yappi.fan "$APP/Contents/MacOS/NurtureFan"
sign --entitlements Resources/Nurture.entitlements "$APP"
codesign --verify --deep --strict "$APP"
P=$W/N.xcarchive/Info.plist
for c in "Add :ArchiveVersion integer 2" "Add :Name string Nurture" "Add :SchemeName string Nurture" "Add :CreationDate date $(date)" \
  "Add :ApplicationProperties dict" "Add :ApplicationProperties:ApplicationPath string Applications/Nurture.app" \
  "Add :ApplicationProperties:CFBundleIdentifier string com.ollie.yappi" "Add :ApplicationProperties:CFBundleShortVersionString string 0.1.0" \
  "Add :ApplicationProperties:CFBundleVersion string 1" "Add :ApplicationProperties:SigningIdentity string '$ID'" "Add :ApplicationProperties:Team string $TEAM"; do
  /usr/libexec/PlistBuddy -c "$c" $P >/dev/null
done
options export; options upload
# A local export first, to check every binary got a Developer ID signature before anything is uploaded.
xcodebuild -exportArchive -archivePath $W/N.xcarchive -exportPath $W/export -exportOptionsPlist $W/export.plist -allowProvisioningUpdates
find $W/export/Nurture.app -type f | while read -r f; do
  case "$(file -b "$f")" in
    *Mach-O*) codesign -dvv "$f" 2>&1 | grep -q "Authority=Developer ID Application" || { echo "Not Developer ID signed: $f"; exit 1; };;
  esac
done
[ "${1:-}" = check ] && exit 0
xcodebuild -exportArchive -archivePath $W/N.xcarchive -exportPath $W/upload -exportOptionsPlist $W/upload.plist -allowProvisioningUpdates
echo "Uploaded. Run: sh release/release.sh fetch"
