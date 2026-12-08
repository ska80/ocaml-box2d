#!/bin/sh
set -eu

prefix=${1-}
if [ "$#" -eq 0 ]; then
    root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)
    prefix="$root/.box2d"
fi
case "$prefix" in
    /*) ;;
    *)
        printf 'The installation prefix must be absolute: %s\n' "$prefix" >&2
        exit 1
        ;;
esac

build_type=Release
double_precision=OFF
sanitize=OFF
case "${2:-release}" in
    release) ;;
    double) double_precision=ON ;;
    sanitize)
        build_type=Debug
        sanitize=ON
        ;;
    *)
        printf 'Use release, double or sanitize as the build type.\n' >&2
        exit 1
        ;;
esac

tag=v3.2.0
expected_commit=178495ba35695aefe9c321e569d2277f06db3b90
mkdir -p "$prefix"
work=$(mktemp -d "$prefix/.build.XXXXXX")
trap 'rm -rf "$work"' EXIT

git clone --branch "$tag" --depth 1 https://github.com/erincatto/box2d.git "$work/source"
commit=$(git -C "$work/source" rev-parse HEAD)
printf 'Box2D %s commit %s\n' "$tag" "$commit"
if [ "$commit" != "$expected_commit" ]; then
    printf 'Expected Box2D commit %s.\n' "$expected_commit" >&2
    exit 1
fi

uname -sm
"${CC:-cc}" --version
"${CXX:-c++}" --version
linker=$("${CC:-cc}" -print-prog-name=ld)
"$linker" --version
cmake --version

cmake -S "$work/source" -B "$work/build" -G Ninja \
    -DCMAKE_BUILD_TYPE="$build_type" \
    -DCMAKE_INSTALL_PREFIX="$prefix" \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DBUILD_SHARED_LIBS=ON \
    -DBOX2D_DOUBLE_PRECISION="$double_precision" \
    -DBOX2D_SANITIZE="$sanitize" \
    -DBOX2D_SAMPLES=OFF \
    -DBOX2D_UNIT_TESTS=OFF \
    -DBOX2D_BENCHMARKS=OFF \
    -DBOX2D_DOCS=OFF
cmake --build "$work/build" --parallel 4
cmake --install "$work/build"
