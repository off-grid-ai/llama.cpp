#!/bin/zsh -l
# The one core on iPhone: this repo's ggml (Metal), with the text, speech and picture/video engines on it, inside one
# unsigned test app. Each engine program is linked as a library, so the app can call its main(): iPhone apps can't start
# other programs. Usage: WHISPER_SRC=… SD_SRC=… ogai/ios/build.sh <out dir>, then sign.sh.
set -euo pipefail
H=${0:A:h}; R=${H:h:h}; mkdir -p $1; O=${1:A}; P=$O/prefix; cd $O
F="-DGGML_MAX_NAME=160"; E="$F -I$P/include"; N=$(sysctl -n hw.ncpu)
D=(-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 -DCMAKE_MACOSX_BUNDLE=OFF
   -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON -DCMAKE_PREFIX_PATH=$P -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=BOTH -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=BOTH -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH
   -DCMAKE_INSTALL_NAME_DIR=@rpath -DCMAKE_BUILD_WITH_INSTALL_NAME_DIR=ON -DCMAKE_EXE_LINKER_FLAGS=-dynamiclib)
step(){ local n=$1; shift; "$@" > $n.log 2>&1 || { echo "FAILED $n"; grep -E "error|Error" -A3 $n.log | head -40; tail -n 15 $n.log; return 1; }; echo "ok $n $(date +%T)"; }
engine(){ local n=$1 src=$2 target=$3; shift 3; step $n-cfg cmake -S $src -B $n $D "-DCMAKE_C_FLAGS=$E" "-DCMAKE_CXX_FLAGS=$E" "$@" && step $n cmake --build $n --target $target -j $N; }
step core-cfg cmake -S $R/ggml -B core $D "-DCMAKE_C_FLAGS=$F" "-DCMAKE_CXX_FLAGS=$F" -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DGGML_BUILD_TESTS=OFF -DGGML_BUILD_EXAMPLES=OFF -DCMAKE_INSTALL_PREFIX=$P
step core cmake --build core -j $N; step core-install cmake --install core
bad=0
engine whisper $WHISPER_SRC whisper-cli -DWHISPER_USE_SYSTEM_GGML=ON -DWHISPER_BUILD_TESTS=OFF || bad=1
engine sd $SD_SRC sd-cli -DSD_USE_SYSTEM_GGML=ON -DSD_USE_UPSTREAM_GGML=ON -DSD_BUILD_SHARED_LIBS=ON || bad=1
engine llama $R llama-server -DLLAMA_USE_SYSTEM_GGML=ON -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_UI=OFF -DLLAMA_OPENSSL=OFF || bad=1
[ $bad = 0 ]
A=$O/ogaiebench.app; rm -rf $A; mkdir -p $A/Frameworks; cp $H/Info.plist $A/
xcrun -sdk iphoneos clang++ -std=c++17 -fobjc-arc -O2 -arch arm64 -miphoneos-version-min=17.0 $H/main.mm -o $A/ogaiebench -framework UIKit -framework Foundation -framework CoreGraphics -Wl,-rpath,@executable_path/Frameworks
# Every library once, under the name the others ask for.
find core whisper sd llama -name "*.dylib" -type f | while read f; do cp $f $A/Frameworks/$(basename "$(otool -D $f | tail -1)"); done
cp whisper/bin/whisper-cli sd/bin/sd-cli llama/bin/llama-server $A/Frameworks/
ls -la $A/Frameworks; otool -L $A/Frameworks/{llama-server,sd-cli,whisper-cli} | grep -E "rpath|:$"
zip -qry ogaiebench-unsigned.zip ogaiebench.app; ls -la ogaiebench-unsigned.zip
