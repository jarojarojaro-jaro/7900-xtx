#!/usr/bin/env bash
# CPU only. Pinned Citri sources, our patches and the server gems, all inside this folder.
set -euo pipefail
cd "$(dirname "$0")"
root=$PWD
mkdir -p build && cd build
fetch() {
    local url=$1 file=$2 sha=$3
    if [[ ! -f $file ]]; then
        curl --proto '=https' -fsSL --retry 3 "$url" -o "$file.part"
        printf '%s  %s.part\n' "$sha" "$file" | sha256sum -c -
        mv "$file.part" "$file"
    else
        printf '%s  %s\n' "$sha" "$file" | sha256sum -c -
    fi
}
gh=https://codeload.github.com/kazuho
fetch $gh/citri-qwen4-rx7900xtx/tar.gz/c0b2cf2 engine-c0b2cf2.tar.gz dff7c50daea2478564dff644a90adcad83b4de6525beb5f71ec26067da97a410
fetch $gh/llama.cpp/tar.gz/60fe89e00b99728ff0d25c3cf578043313f35a4d llama-60fe89e.tar.gz e5cd4fc8b43fbc24ca68504897ee5dfc3278f2ea79cbed92ba9a7738e02e4a03
fetch $gh/citri/tar.gz/30c9da622 core-30c9da622.tar.gz d2fbdaaf26ad1962f393164eca6741f2526b1262ebfc9bf2674d612beb87954b
# The shaders need glslc from shaderc 2025.2 or later. Ubuntu 24.04 ships 2023.8, so take it from the Vulkan SDK (367 MB).
have=$(glslc --version 2>/dev/null | sed -n 's/^shaderc v\{0,1\}\([0-9]*\)\.\([0-9]*\).*/\1 \2/p' || true)
read -r year minor <<< "${have:-0 0}"
if (( year * 100 + minor < 202502 )); then
    sdk=1.4.363.0
    fetch https://sdk.lunarg.com/sdk/download/$sdk/linux/vulkansdk-linux-x86_64-$sdk.tar.xz vulkansdk-$sdk.tar.xz 197962f5cbf80baf2775a03336a01cee7c8745686c65aaa70d3f751ade4d7e43
    mkdir -p bin
    [[ -x bin/glslc ]] || tar -xJf vulkansdk-$sdk.tar.xz --strip-components=3 -C bin $sdk/x86_64/bin/glslc $sdk/x86_64/bin/spirv-val
    export PATH=$PWD/bin:$PATH
fi
mkdir -p engine/deps/llama.cpp engine/deps/qwen4-langfix engine/build core deps
tar -xzf engine-c0b2cf2.tar.gz --strip-components=1 -C engine
tar -xzf llama-60fe89e.tar.gz --strip-components=1 -C engine/deps/llama.cpp
tar -xzf core-30c9da622.tar.gz --strip-components=2 -C core --wildcards '*/lib/*'
patch --batch --fuzz=0 -d core -p2 < "$root/live-fork.patch"
patch --batch --fuzz=0 -d engine/deps/llama.cpp -p1 < "$root/ngram-loader.patch"
for p in ngram-shard sampled-window block-cutoff load-ahead prompt-kernels context-copy poll-short-runs cheaper-rounds; do patch --batch --fuzz=0 -d engine -p1 < "$root/$p.patch"; done
patch --batch --fuzz=0 -p1 < "$root/system-checkpoint.patch"
gem_lib() {
    fetch "https://rubygems.org/gems/$1.gem" "$1.gem" "$2"
    tar -xOf "$1.gem" data.tar.gz | tar -xzf - -C deps lib
}
gem_lib rack-3.2.9 8235c1d08f0c461bedcff4413bbeba888173e5b09e1332ae951c98f0ee460dcc
gem_lib rackup-2.3.1 6c79c26753778e90983761d677a48937ee3192b3ffef6bc963c0950f94688868
gem_lib webrick-1.9.2 beb4a15fc474defed24a3bda4ffd88a490d517c9e4e6118c3edce59e45864131
cd engine
# LangFix is an optional answer filter that we leave out: its weights are not needed.
touch -d 2000-01-01 deps/qwen4-langfix/langfix_v4.pt
touch build/langfix.bin
JOBS=${JOBS:-2} rake compile
for shader in build/*.spv; do spirv-val --target-env vulkan1.3 "$shader"; done
ruby --disable-gems -Ilib -I../core -I../deps/lib -rrack -rrackup -rwebrick -rcitri/engine/qwen4/rx7900xtx -e 'puts Citri::Engine::Qwen4::RX7900XTX'
