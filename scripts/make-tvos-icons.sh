#!/bin/bash
# Builds the tvOS brand assets (layered app icon + Top Shelf) and the README banner
# from the exports in Design/logo/. Requires ImageMagick 7 (`magick`).
#
# Sources (made in PhotoCraft, see Design/logo/*.psd):
#   icon-back.png    1280x768, opaque   background
#   icon-middle.png  1280x768, alpha    navy parts (signal arcs, TV)
#   icon-front.png   1280x768, alpha    lime symbols
#   topshelf-4640.png 4640x1440         symbols + "chiaki tv" wordmark, content centred
#   logo-wordmark-4640.png 4640x1440    same, transparent background (welcome screen)
#
# Run from the repo root:  scripts/make-tvos-icons.sh
set -euo pipefail
cd "$(dirname "$0")/.."

SRC=Design/logo
OUT="tvOS/Assets.xcassets/App Icon & Top Shelf Image.brandassets"
INFO='"info" : { "author" : "xcode", "version" : 1 }'

rm -rf "$OUT"
mkdir -p "$OUT"

# imagestack NAME "SCALE:WxH ..."
imagestack() {
    local stack="$OUT/$1.imagestack" sizes=$2 layer lower scale size images
    for layer in Front Middle Back; do
        lower=$(echo "$layer" | tr '[:upper:]' '[:lower:]')
        local iset="$stack/$layer.imagestacklayer/Content.imageset"
        mkdir -p "$iset"
        images=""
        for entry in $sizes; do
            scale=${entry%%:*}; size=${entry#*:}
            magick "$SRC/icon-$lower.png" -resize "${size}!" "$iset/$lower@$scale.png"
            images+="${images:+,}{ \"filename\" : \"$lower@$scale.png\", \"idiom\" : \"tv\", \"scale\" : \"$scale\" }"
        done
        echo "{ \"images\" : [ $images ], $INFO }" > "$iset/Contents.json"
        echo "{ $INFO }" > "$stack/$layer.imagestacklayer/Contents.json"
    done
    echo "{ $INFO, \"layers\" : [ { \"filename\" : \"Front.imagestacklayer\" }, { \"filename\" : \"Middle.imagestacklayer\" }, { \"filename\" : \"Back.imagestacklayer\" } ] }" \
        > "$stack/Contents.json"
}

# Top Shelf: crop the centre of the 4640x1440 master to the wanted aspect, then scale.
imageset() {
    local name=$1 file=$2 w1=$3 iset="$OUT/$1.imageset"
    mkdir -p "$iset"
    local cropw=$(( w1 * 2 ))
    magick "$SRC/topshelf-4640.png" -gravity center -crop "${cropw}x1440+0+0" +repage "$iset/$file@2x.png"
    magick "$iset/$file@2x.png" -resize 50% "$iset/$file@1x.png"
    echo "{ \"images\" : [ { \"filename\" : \"$file@1x.png\", \"idiom\" : \"tv\", \"scale\" : \"1x\" }, { \"filename\" : \"$file@2x.png\", \"idiom\" : \"tv\", \"scale\" : \"2x\" } ], $INFO }" \
        > "$iset/Contents.json"
}

imagestack "App Icon" "1x:400x240 2x:800x480"
imagestack "App Icon - App Store" "1x:1280x768"
imageset "Top Shelf Image" top-shelf-image 1920
imageset "Top Shelf Image Wide" top-shelf-image-wide 2320

cat > "$OUT/Contents.json" << EOF
{
  "assets" : [
    { "filename" : "App Icon - App Store.imagestack", "idiom" : "tv", "role" : "primary-app-icon", "size" : "1280x768" },
    { "filename" : "App Icon.imagestack", "idiom" : "tv", "role" : "primary-app-icon", "size" : "400x240" },
    { "filename" : "Top Shelf Image Wide.imageset", "idiom" : "tv", "role" : "top-shelf-image-wide", "size" : "2320x720" },
    { "filename" : "Top Shelf Image.imageset", "idiom" : "tv", "role" : "top-shelf-image", "size" : "1920x720" }
  ],
  $INFO
}
EOF

# Logo + wordmark on transparent, for the welcome screen (tvOS and iOS/macOS catalogs)
for cat in tvOS/Assets.xcassets Shared/Assets.xcassets; do
    iset="$cat/WelcomeLogo.imageset"
    rm -rf "$iset"; mkdir -p "$iset"
    magick "$SRC/logo-wordmark-4640.png" -trim +repage "$iset/welcome-logo@2x.png"
    magick "$iset/welcome-logo@2x.png" -resize 50% "$iset/welcome-logo@1x.png"
    echo "{ \"images\" : [ { \"filename\" : \"welcome-logo@1x.png\", \"idiom\" : \"universal\", \"scale\" : \"1x\" }, { \"filename\" : \"welcome-logo@2x.png\", \"idiom\" : \"universal\", \"scale\" : \"2x\" } ], $INFO }" \
        > "$iset/Contents.json"
done

# README banner (GitHub page)
magick "$SRC/topshelf-4640.png" -resize 2320x720 Design/banner.png

echo "OK: $OUT + Design/banner.png"
