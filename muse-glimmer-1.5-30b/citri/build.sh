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
fetch https://codeload.github.com/kazuho/citri-museglimmer15-rx7900xtx/tar.gz/f7a581b753d9cb679cadb94314a5ae425e43608d engine.tar.gz 24caeda9d4ab01e1638fbb0aa5d962198cc2ca3e1b5d4c25e52787927fe48d75
fetch https://codeload.github.com/kazuho/llama.cpp/tar.gz/385e30ae52aa22bfaa56e6f10773e60801e3027b llama.tar.gz 8997b9b433fe93a4dfa65e624a27a0d29bb6ab188dbafb448d13def2fe59a323
fetch https://codeload.github.com/kazuho/citri/tar.gz/5169e4b08 core-5169e4b08.tar.gz a9bd787c800bb677d388288214f4753077846557b90d6cbb3604b9bfa5d3e27b
mkdir -p engine/deps/llama.cpp core deps
tar -xzf engine.tar.gz --strip-components=1 -C engine
tar -xzf llama.tar.gz --strip-components=1 -C engine/deps/llama.cpp
tar -xzf core-5169e4b08.tar.gz --strip-components=2 -C core --wildcards '*/lib/*'
patch --batch --fuzz=0 -d core -p2 < "$root/live-fork.patch"
gem_lib() {
    fetch "https://rubygems.org/gems/$1.gem" "$1.gem" "$2"
    tar -xOf "$1.gem" data.tar.gz | tar -xzf - -C deps lib
}
gem_lib rack-3.2.9 8235c1d08f0c461bedcff4413bbeba888173e5b09e1332ae951c98f0ee460dcc
gem_lib rackup-2.3.1 6c79c26753778e90983761d677a48937ee3192b3ffef6bc963c0950f94688868
gem_lib webrick-1.9.2 beb4a15fc474defed24a3bda4ffd88a490d517c9e4e6118c3edce59e45864131
cd engine
for file in unsloth lean; do patch --batch --fuzz=0 -p1 < "$root/$file.patch"; done
JOBS=${JOBS:-2} rake compile
for shader in build/*.spv; do spirv-val --target-env vulkan1.3 "$shader"; done
ruby --disable-gems -Ilib -I../core -I../deps/lib -rrack -rrackup -rwebrick -rcitri/engine/museglimmer15/rx7900xtx -e 'puts Citri::Engine::MuseGlimmer15::RX7900XTX'
