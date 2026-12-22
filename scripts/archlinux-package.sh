#!/usr/bin/env bash
# Build the checked-out commit in Arch, then install it in a fresh container.
set -euo pipefail

cd "$(dirname "$0")/.."
version=$(git show HEAD:package.json | jq -er .version)
if [[ ! $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Expected a numeric X.Y.Z package version" >&2
  exit 1
fi
if [[ ${GITHUB_REF:-} == refs/tags/* && $GITHUB_REF != "refs/tags/v$version" ]]; then
  echo "Tag does not match the Arch package version $version" >&2
  exit 1
fi
if [[ -n ${GITHUB_SHA:-} && $(git rev-parse HEAD) != "$GITHUB_SHA" ]]; then
  echo "Unexpected Arch source revision" >&2
  exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
git archive --prefix=where-to-study/ HEAD > "$work/where-to-study.tar"
digest=$(sha256sum "$work/where-to-study.tar" | cut -d' ' -f1)
git show HEAD:packaging/archlinux/PKGBUILD.in |
  sed -e "s/@VERSION@/$version/g" -e "s/@SHA256@/$digest/g" > "$work/PKGBUILD"

# Run makepkg without root, repository credentials or access to the Docker socket.
image=archlinux:base-devel@sha256:754e5935939a70ad97ee24578ecab61bd0d04575d9d6ad0a4063bda57c825d36
package="where-to-study-$version-1-x86_64.pkg.tar.zst"
docker run --rm --platform linux/amd64 -i -v "$work:/input" "$image" bash -seu <<'BUILD'
pacman -Syu --needed --noconfirm git rust nodejs npm pkgconf gtk3 webkit2gtk-4.1 \
  libsoup3 librsvg libayatana-appindicator dbus
useradd --create-home builder
install -d -o builder -g builder /home/builder/pkg
install -m644 /input/{PKGBUILD,where-to-study.tar} /home/builder/pkg/
su - builder -c 'cd pkg && makepkg --noconfirm --cleanbuild'
cp /home/builder/pkg/*.pkg.tar.zst /input/
BUILD
test -s "$work/$package"
docker run --rm --platform linux/amd64 -i -v "$work:/input:ro" "$image" bash -seu -- "$package" "$version" <<'VERIFY'
pacman -Syu --needed --noconfirm desktop-file-utils file
pacman -U --noconfirm "/input/$1"
pacman -Q where-to-study | grep -Fx "where-to-study $2-1"
pacman -Qk where-to-study
desktop-file-validate /usr/share/applications/where-to-study.desktop
test -x /usr/bin/where-to-study
file /usr/bin/where-to-study | grep -E 'ELF 64-bit.*x86-64'
ldd /usr/bin/where-to-study > /tmp/deps
if grep -F 'not found' /tmp/deps; then exit 1; fi
binary=/usr/bin/where-to-study
for url in https://jwglweixin.bupt.edu.cn https://where-to-study.cn/api/contest-events \
    https://where-to-study.cn/contest-ddl/data/competitions.json \
    https://where-to-study.cn/api/contest-notices https://where-to-study.cn/api/shuttle-bus; do
  LC_ALL=C grep -aFq "$url" "$binary"
done
printf -v retired '%s.%s.%s.%s' 101 201 29 29
if LC_ALL=C grep -aFq -e /home/builder/ -e 'http://jwglweixin.bupt.edu.cn' -e "$retired" "$binary"; then
  echo 'Unexpected build path or retired endpoint in Arch executable' >&2
  exit 1
fi
for size in 32 128 256 512; do
  test -s "/usr/share/icons/hicolor/${size}x$size/apps/where-to-study.png"
done
for name in LICENSE THIRD_PARTY_LICENSES.html THIRD_PARTY_NOTICES.md; do
  bsdtar -xOf /input/where-to-study.tar "where-to-study/$name" | cmp - "/usr/share/licenses/where-to-study/$name"
done
VERIFY

output="${LINUX_RELEASE_OUTPUT_DIR:-release-artifacts}"
mkdir -p "$output"
install -m644 "$work/$package" "$output/$package"
(cd "$output" && sha256sum "$package" > "$package.sha256")
