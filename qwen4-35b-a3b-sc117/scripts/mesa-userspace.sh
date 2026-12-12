#!/usr/bin/env bash
# Optional: use a newer Mesa RADV driver without sudo, unpacked into ~/.local/vk26.
# Put the .deb files (mesa-vulkan-drivers, libllvmNN, libdrm2, libdrm-amdgpu1, libdrm-common,
# libdisplay-info1, libz3-4) from https://launchpad.net/~kisak/+archive/ubuntu/kisak-mesa
# into one directory and pass it as the first argument.
# With sudo you do not need this: add the kisak-mesa PPA and upgrade mesa-vulkan-drivers instead.
set -euo pipefail

DEBS="${1:?usage: mesa-userspace.sh <directory with .deb files>}"
DEST="${DEST:-$HOME/.local/vk26}"
mkdir -p "$DEST/root"
for f in "$DEBS"/*.deb; do
  dpkg-deb -x "$f" "$DEST/root"
done

LIB="$DEST/root/usr/lib/x86_64-linux-gnu"
[ -f "$LIB/libvulkan_radeon.so" ] || { echo "libvulkan_radeon.so missing: add mesa-vulkan-drivers"; exit 1; }

cat > "$DEST/radeon_icd.json" <<EOF
{
    "ICD": {
        "api_version": "1.4.354",
        "library_path": "$LIB/libvulkan_radeon.so"
    },
    "file_format_version": "1.0.1"
}
EOF

cat > "$DEST/env26.sh" <<EOF
export LD_LIBRARY_PATH=$LIB:\${LD_LIBRARY_PATH:-}
export VK_ICD_FILENAMES=$DEST/radeon_icd.json
export VK_DRIVER_FILES=$DEST/radeon_icd.json
export PATH=$DEST/root/usr/bin:\$PATH
EOF

echo "Done. run.sh sources $DEST/env26.sh automatically."
echo "Check: source $DEST/env26.sh && vulkaninfo --summary | grep -i driverInfo"
