#!/bin/zsh -l
# The one core on iPhone: this repo's ggml (Metal), with the text, speech and picture/video engines on it, inside one
# unsigned test app. Each engine program is linked as a library, so the app can call its main(): iPhone apps can't start
# other programs. Usage: WHISPER_SRC=… SD_SRC=… ogai/ios/build.sh <out dir> [speech|pictures|text …], then
# pack.sh <out dir>, then sign.sh. No names: all three. WHISPER_SRC needs whisper.patch and whisper-stop.patch, SD_SRC needs sd-stop.patch.
set -euo pipefail
H=${0:A:h}; R=${H:h:h}; mkdir -p $1; O=${1:A}; P=$O/prefix; cd $O; shift; W=(${@:-speech pictures text}); W=(${=W})
F="-DGGML_MAX_NAME=160"; E="$F -I$P/include"; N=$(sysctl -n hw.ncpu)
D=(-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 -DCMAKE_MACOSX_BUNDLE=OFF
   -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON -DCMAKE_PREFIX_PATH=$P -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=BOTH -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=BOTH -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH
   -DCMAKE_INSTALL_NAME_DIR=@rpath -DCMAKE_BUILD_WITH_INSTALL_NAME_DIR=ON -DCMAKE_EXE_LINKER_FLAGS=-dynamiclib)
# With ccache, a second build only compiles what changed.
(( $+commands[ccache] )) && { for l in C CXX OBJC OBJCXX; do D+=(-DCMAKE_${l}_COMPILER_LAUNCHER=ccache); done; export CCACHE_SLOPPINESS=pch_defines,time_macros; } || true
step(){ local n=$1; shift; "$@" > $n.log 2>&1 || { echo "FAILED $n"; grep -E "error:|Undefined symbols|referenced from" -A3 $n.log | cut -c1-240 | head -60; tail -n 15 $n.log; return 1; }; echo "ok $n $(date +%T)"; }
engine(){ local n=$1 src=$2 target=$3; shift 3; step $n-cfg cmake -S $src -B $n $D "-DCMAKE_C_FLAGS=$E" "-DCMAKE_CXX_FLAGS=$E" "$@" && step $n cmake --build $n --target ${=target} -j $N; }
step core-cfg cmake -S $R/ggml -B core $D "-DCMAKE_C_FLAGS=$F" "-DCMAKE_CXX_FLAGS=$F" -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DGGML_BUILD_TESTS=OFF -DGGML_BUILD_EXAMPLES=OFF -DCMAKE_INSTALL_PREFIX=$P
step core cmake --build core -j $N; step core-install cmake --install core
bad=0
(( ! ${W[(Ie)speech]} )) || engine whisper $WHISPER_SRC 'whisper-cli whisper-server' -DWHISPER_USE_SYSTEM_GGML=ON -DWHISPER_BUILD_TESTS=OFF -DWHISPER_COREML=ON || bad=1
# No OpenSSL on iPhone: it only serves the program's own model downloads. A precompiled header would defeat ccache.
(( ! ${W[(Ie)pictures]} )) || engine sd $SD_SRC 'sd-cli sd-server' -DSD_USE_SYSTEM_GGML=ON -DSD_USE_UPSTREAM_GGML=ON -DSD_BUILD_SHARED_LIBS=ON -DSD_OPENSSL=OFF -DSD_BUILD_PCH=OFF || bad=1
(( ! ${W[(Ie)text]} )) || engine llama $R llama-server -DLLAMA_USE_SYSTEM_GGML=ON -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_UI=OFF -DLLAMA_OPENSSL=OFF || bad=1
[ $bad = 0 ]
# Every library once, under the name the others ask for.
rm -rf libs; mkdir libs
find core whisper sd llama -name "*.dylib" -type f 2>/dev/null | while read f; do cp $f libs/$(basename "$(otool -D $f | tail -1)"); done || true
# The servers are what the one API (lemond) starts; the one-shot tools serve the test app's own jobs.
for f in whisper/bin/whisper-cli whisper/bin/whisper-server sd/bin/sd-cli sd/bin/sd-server llama/bin/llama-server; do [ ! -f $f ] || cp $f libs/; done; ls -la libs
