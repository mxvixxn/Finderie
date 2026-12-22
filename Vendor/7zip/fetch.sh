#!/bin/zsh
# 7-Zip(7zz)을 받아 Vendor/7zip/7zz에 둔다. 이미 있으면 그대로 둔다.
# 7z · RAR 암호 풀기에 쓴다. 공식 배포(https://www.7-zip.org/download.html → github.com/ip7z/7zip)이고
# 받은 파일의 SHA-256을 확인한다. 버전을 올릴 때는 VERSION과 SHA256을 함께 바꾼다.
set -euo pipefail
cd "$(dirname "$0")"
VERSION=2606
SHA256=b6f17920b4240940461dac8ef4009891881ac44d2a5ead625ede2ec8472185dd
[[ -x 7zz ]] && exit 0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -sfL -o "$tmp/7z.tar.xz" "https://github.com/ip7z/7zip/releases/download/${VERSION:0:2}.${VERSION:2:2}/7z${VERSION}-mac.tar.xz"
echo "$SHA256  $tmp/7z.tar.xz" | shasum -a 256 -c - >/dev/null
tar -xJf "$tmp/7z.tar.xz" -C "$tmp" 7zz
mv "$tmp/7zz" 7zz
chmod +x 7zz
