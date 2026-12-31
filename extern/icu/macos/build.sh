#!/usr/bin/env bash
# Build extern/icu/icu_macos.zip on Linux with the ASV osx cross toolchain.
# usage: build.sh <new empty work directory>
set -euo pipefail

work=$(realpath "${1:?usage: build.sh <new empty work directory>}")
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
osx_root=${OSX_ROOT:-/i/t/osx}
llvm=${OSX_LLVM_BIN:-/usr/lib/llvm-22/bin}
jobs=${JOBS:-16}
url=https://github.com/unicode-org/icu/releases/download/release-63-1/icu4c-63_1-src.tgz
sha256=05c490b69454fce5860b7e8e2821231674af0a11d7ef2febea9a32512998cb9d

[[ -d $work && -z $(ls -A "$work") ]] || { echo "not an empty directory: $work" >&2; exit 1; }
sdks=("$osx_root"/current/sysroot/MacOSX*.sdk)
sdk=${sdks[-1]}
[[ -d $sdk/usr/lib ]] || { echo "no macOS SDK: $sdk" >&2; exit 1; }

cd "$work"
curl -fsSL -o icu.tgz "$url"
echo "$sha256  icu.tgz" | sha256sum -c -
tar xzf icu.tgz
source=$work/icu/source

# The libraries sit in one directory and find each other there, by the full
# version in their file names. ICU's own choice, the major version, is a symlink
# that packaging would turn into a second copy of the library.
# pkgdata links libicudata with SO_TARGET unset and appends the name itself.
sed -i 's#-install_name $(notdir $(MIDDLE_SO_TARGET))#-install_name @loader_path/$(if $(SO_TARGET),$(notdir $(FINAL_SO_TARGET)))#' \
    "$source/config/mh-darwin"
grep -q '@loader_path/$(if $(SO_TARGET)' "$source/config/mh-darwin"

options=(--disable-tests --disable-samples --disable-extras)
mkdir host mac stage

# ICU builds its data with tools that run on the build machine.
(
    cd host
    CC=clang CXX=clang++ CXXFLAGS="-O1 -std=c++11" "$source/configure" "${options[@]}"
    make -j"$jobs"
)
(
    cd mac
    target="--target=arm64-apple-darwin -isysroot $sdk -mmacosx-version-min=14.0"
    CC="$osx_root/compiler-rt/clang-osx $target" \
    CXX="$osx_root/compiler-rt/clang++-osx $target" \
    CFLAGS=-O2 CXXFLAGS="-O2 -std=c++11" \
    LDFLAGS="-fuse-ld=lld -L$sdk/usr/lib" \
    AR=$llvm/llvm-ar RANLIB=$llvm/llvm-ranlib \
        "$source/configure" --host=aarch64-apple-darwin --with-cross-build="$work/host" "${options[@]}"
    make -j"$jobs"
)

mkdir stage/lib
for lib in icudata icui18n icuuc; do
    install -m 755 "mac/lib/lib$lib.63.1.dylib" stage/lib/
    # Refuse a library that would load anything but its siblings and macOS. The
    # line naming the library itself is not a load; libicudata keeps ICU's name.
    if "$llvm/llvm-otool" -L "stage/lib/lib$lib.63.1.dylib" | tail -n +3 |
        grep -vE '^\s(@loader_path/libicu(data|i18n|uc)\.63\.1\.dylib|/usr/lib/)'; then
        echo "unexpected dependency in lib$lib" >&2
        exit 1
    fi
done
cp icu/LICENSE stage/LICENSE
(cd stage && zip -qr ../icu_macos.zip LICENSE lib)
mv icu_macos.zip "$here/../icu_macos.zip"
