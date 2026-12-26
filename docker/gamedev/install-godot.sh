#!/usr/bin/env bash
set -euo pipefail
case "$(dpkg --print-architecture)" in
  arm64) arch=arm64 ;;
  amd64) arch=x86_64 ;;
  *) echo "Unsupported Godot architecture" >&2; exit 1 ;;
esac

cd "$(dirname "$0")"
version="${GODOT_VERSION:?}-stable"
fetch() {
    local file="Godot_v${version}_$1" hash
    hash=$(awk -v name="$file" '$2 == name {print $1}' godot.sha512)
    [[ ${#hash} == 128 ]] || { echo "Missing pinned checksum: $file" >&2; exit 1; }
    curl -fLsS --retry 3 "https://github.com/godotengine/godot/releases/download/$version/$file" -o "$file"
    echo "$hash  $file" | sha512sum -c -
    unzip -q "$file"
    rm "$file"
}

apt-get update
apt-get install -y --no-install-recommends unzip
fetch "linux.$arch.zip"
install -m 0755 "Godot_v${version}_linux.$arch" /usr/local/bin/godot
rm "Godot_v${version}_linux.$arch"
case "${GODOT_TEMPLATES:-no}" in
  yes)
    fetch export_templates.tpz
    test "$(cat templates/version.txt)" = "$GODOT_VERSION.stable"
    dest=/home/coder/.local/share/godot/export_templates
    install -d -o coder -g coder "$dest"
    mv templates "$dest/$GODOT_VERSION.stable"
    chown -R coder:coder /home/coder/.local/share/godot
    ;;
  no) ;;
  *) echo "GODOT_TEMPLATES must be yes or no" >&2; exit 1 ;;
esac
apt-get purge -y unzip
rm -rf /var/lib/apt/lists/*
