#!/bin/zsh -l
# pack.sh <out dir> : the unsigned test app around the libraries in <out dir>/libs.
set -euo pipefail
H=${0:A:h}; O=${1:A}; cd $O; A=$O/ogaiebench.app; rm -rf $A; mkdir -p $A/Frameworks; cp $H/Info.plist $A/
for f in whisper-cli sd-cli llama-server; do [ -f libs/$f ] || { echo "FAILED: $f is missing"; exit 1; }; done
xcrun -sdk iphoneos clang++ -std=c++17 -fobjc-arc -O2 -arch arm64 -miphoneos-version-min=17.0 $H/main.mm -o $A/ogaiebench -framework UIKit -framework Foundation -framework CoreGraphics -Wl,-rpath,@executable_path/Frameworks
cp libs/* $A/Frameworks/
# The one API (lemond for iPhone, built from off-grid-ai/lemonade), when given: the api job runs all seven types through it.
[ -z "${LEMOND:-}" ] || { cp $LEMOND $A/Frameworks/lemond; mkdir -p $A/lemonade; cp -R ${LEMOND:h}/resources $A/lemonade/resources; }
# Every library the engines ask for must be in the app.
for f in $A/Frameworks/*; do otool -L $f | awk '/@rpath/{print substr($1,8)}'; done | sort -u | while read l; do [ -f $A/Frameworks/$l ] || { echo "FAILED: $l is missing"; exit 1; }; done
rm -f ogaiebench-unsigned.zip; zip -qry ogaiebench-unsigned.zip ogaiebench.app; ls -la ogaiebench-unsigned.zip
