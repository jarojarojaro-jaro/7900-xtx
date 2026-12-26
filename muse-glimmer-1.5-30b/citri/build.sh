#!/usr/bin/env bash
# Keep the server gems and both source trees inside this checkout.
set -euo pipefail
cd "$(dirname "$0")"
root=$PWD
mkdir -p build
cd build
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
fetch https://codeload.github.com/kazuho/citri-museglimmer15-rx7900xtx/tar.gz/986a3d5 engine-986a3d5.tar.gz 5f28c3975ace4282bcca748cf5a8bd69c17517370e5efe0fc46e6c4f95623f1a
fetch https://codeload.github.com/kazuho/llama.cpp/tar.gz/385e30ae52aa22bfaa56e6f10773e60801e3027b llama.tar.gz 8997b9b433fe93a4dfa65e624a27a0d29bb6ab188dbafb448d13def2fe59a323
fetch https://codeload.github.com/kazuho/citri/tar.gz/30c9da622 core-30c9da622.tar.gz d2fbdaaf26ad1962f393164eca6741f2526b1262ebfc9bf2674d612beb87954b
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
# An older version of this recipe unpacked other sources here.
rm -rf engine core
mkdir -p engine/deps/llama.cpp core deps
tar -xzf engine-986a3d5.tar.gz --strip-components=1 -C engine
tar -xzf llama.tar.gz --strip-components=1 -C engine/deps/llama.cpp
tar -xzf core-30c9da622.tar.gz --strip-components=2 -C core --wildcards '*/lib/*'
patch --batch --fuzz=0 -d core -p2 < "$root/live-fork.patch"
gem_lib() {
    fetch "https://rubygems.org/gems/$1.gem" "$1.gem" "$2"
    tar -xOf "$1.gem" data.tar.gz | tar -xzf - -C deps lib
}
gem_lib rack-3.2.9 8235c1d08f0c461bedcff4413bbeba888173e5b09e1332ae951c98f0ee460dcc
gem_lib rackup-2.3.1 6c79c26753778e90983761d677a48937ee3192b3ffef6bc963c0950f94688868
gem_lib webrick-1.9.2 beb4a15fc474defed24a3bda4ffd88a490d517c9e4e6118c3edce59e45864131
cd engine
patch --batch --fuzz=0 -p1 < "$root/draft-tree.patch"
JOBS=${JOBS:-2} rake compile
for shader in build/*.spv; do spirv-val --target-env vulkan1.3 "$shader"; done
ruby --disable-gems -Ilib -I../core -I../deps/lib -rrack -rrackup -rwebrick -rcitri/engine/museglimmer15/rx7900xtx -e 'puts Citri::Engine::MuseGlimmer15::RX7900XTX'
