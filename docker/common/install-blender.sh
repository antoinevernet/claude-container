#!/usr/bin/env bash
# Debian supplies native Linux ARM64. The upstream Linux archive is x64 only.
set -euo pipefail
arch=$(dpkg --print-architecture)
source_kind=${BLENDER_SOURCE:-auto}
if [[ "$source_kind" == auto ]]; then
    case "$arch" in
        arm64) source_kind=debian ;;
        amd64) source_kind=upstream ;;
        *) echo "Unsupported Blender architecture: $arch" >&2; exit 1 ;;
    esac
fi
case "$source_kind" in
    debian)
        apt-get update
        apt-get install -y --no-install-recommends blender
        rm -rf /var/lib/apt/lists/*
        ;;
    upstream)
        [[ "$arch" == amd64 ]] || { echo "The upstream tarball needs amd64" >&2; exit 1; }
        version=${BLENDER_VERSION:-4.2.3}
        series=${BLENDER_SERIES:-${version%.*}}
        archive="blender-$version-linux-x64"
        url="https://download.blender.org/release/Blender$series"
        apt-get update
        apt-get install -y --no-install-recommends xz-utils libgl1 libegl1 libx11-6 \
            libxi6 libxrender1 libxfixes3 libxxf86vm1 libxkbcommon0 libsm6 \
            libxext6 libxrandr2 libxinerama1 libxcursor1 libxkbcommon-x11-0 libdbus-1-3
        rm -rf /var/lib/apt/lists/*
        cd /tmp
        curl -fsSL --retry 3 "$url/$archive.tar.xz" -o "$archive.tar.xz"
        curl -fsSL --retry 3 "$url/blender-$version.sha256" -o blender.sha256
        awk -v file="$archive.tar.xz" '$2 == file {print $0}' blender.sha256 | sha256sum -c -
        tar -xJf "$archive.tar.xz" -C /opt
        ln -s "/opt/$archive/blender" /usr/local/bin/blender
        rm "$archive.tar.xz" blender.sha256
        ;;
    *) echo "BLENDER_SOURCE must be auto, debian or upstream" >&2; exit 1 ;;
esac
blender --version
