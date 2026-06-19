#!/bin/bash
# Установите ImageMagick: brew install imagemagick

SOURCE="icon-1024.png"

# Генерация всех размеров
convert $SOURCE -resize 40x40 icon-20@2x.png
convert $SOURCE -resize 60x60 icon-20@3x.png
convert $SOURCE -resize 58x58 icon-29@2x.png
convert $SOURCE -resize 87x87 icon-29@3x.png
convert $SOURCE -resize 80x80 icon-40@2x.png
convert $SOURCE -resize 120x120 icon-40@3x.png
convert $SOURCE -resize 120x120 icon-60@2x.png
convert $SOURCE -resize 180x180 icon-60@3x.png
convert $SOURCE -resize 152x152 icon-76@2x.png
convert $SOURCE -resize 167x167 icon-83.5@2x.png