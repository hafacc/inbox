#!/bin/sh
# regenerate the iPhone app icon from AppIcon.svg: the light icon as drawn there, a dark one and a tinted
# (grayscale) one with its colors swapped, each a 1024 px full-bleed square with no alpha (iOS rounds the
# corners; the App Store refuses an icon with an alpha channel). Writes them and their Contents.json into
# App/Resources/Assets.xcassets/AppIcon.appiconset.
# Needs rsvg-convert and sips. Run from anywhere: sh apple/Config/make-icons.sh
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
source="$here/Config/AppIcon.svg"
out="$here/App/Resources/Assets.xcassets/AppIcon.appiconset"
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
mkdir -p "$out"

# the dark theme's paper, Fern green and snooze amber, lit more faintly
dark='s/#fcfaf5/#2b2824/; s/#e9e3d6/#141311/; s/"0.55"/"0.07"/;
  s/#3b8463/#8fd0ae/; s/#235640/#5ea882/; s/#e0aa52/#efc781/; s/#b47e22/#c9953f/;
  s/"0.22"/"0.12"/; s/#3a2f1c/#000000/; s/"0.24"/"0.5"/'
# grayscale on black, which iOS tints; the dot stays darker than the ring, as in Android's themed icon
tinted='s/#fcfaf5/#000000/; s/#e9e3d6/#000000/; s/"0.55"/"0"/;
  s/#3b8463/#ffffff/; s/#235640/#d6d6d6/; s/#e0aa52/#9e9e9e/; s/#b47e22/#858585/;
  s/"0.22"/"0"/; s/"0.24"/"0"/'

render() { # name sed-script
  sed -e "$2" "$source" > "$work/$1.svg"
  rsvg-convert -w 1024 -h 1024 "$work/$1.svg" -o "$work/$1.png"
  # through JPEG and back to drop the alpha channel
  sips -s format jpeg -s formatOptions 100 "$work/$1.png" --out "$work/$1.jpg" > /dev/null
  sips -s format png "$work/$1.jpg" --out "$out/$1.png" > /dev/null
}

render icon-1024 ''
render icon-1024-dark "$dark"
render icon-1024-tinted "$tinted"

cat > "$out/Contents.json" <<'EOF'
{
  "images" : [
    {
      "filename" : "icon-1024.png",
      "idiom" : "universal",
      "platform" : "ios",
      "size" : "1024x1024"
    },
    {
      "appearances" : [ { "appearance" : "luminosity", "value" : "dark" } ],
      "filename" : "icon-1024-dark.png",
      "idiom" : "universal",
      "platform" : "ios",
      "size" : "1024x1024"
    },
    {
      "appearances" : [ { "appearance" : "luminosity", "value" : "tinted" } ],
      "filename" : "icon-1024-tinted.png",
      "idiom" : "universal",
      "platform" : "ios",
      "size" : "1024x1024"
    }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
EOF
