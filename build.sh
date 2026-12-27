set -e
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
APP=Payload/TempClock.app
mkdir -p $APP
xcrun --sdk iphoneos clang -target arm64-apple-ios17.0 -isysroot "$SDK" -O2 -c Sensors.c -o Sensors.o
xcrun --sdk iphoneos swiftc -target arm64-apple-ios17.0 -sdk "$SDK" -swift-version 5 -O -parse-as-library -import-objc-header Sensors.h App.swift Sensors.o -o $APP/TempClock
cp Info.plist $APP/
for i in "120 AppIcon60x60@2x" "180 AppIcon60x60@3x" "152 AppIcon76x76@2x~ipad" "167 AppIcon83.5x83.5@2x~ipad"; do
  set -- $i
  sips -z $1 $1 icon.png --out "$APP/$2.png"
done
zip -qr TempClock-unsigned.ipa Payload
