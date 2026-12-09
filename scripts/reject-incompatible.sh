#!/bin/sh
set -eu

double_prefix=${1:?Pass the prefix of the double-precision Box2D 3.2.0 installation.}
pkg_config=${PKG_CONFIG:-pkg-config}
includedir=$("$pkg_config" --variable=includedir box2d)
libdir=$("$pkg_config" --variable=libdir box2d)

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/empty" "$work/pkgconfig" "$work/include" "$work/replacement"

expect_config_failure() {
    if PKG_CONFIG_PATH="$1" PKG_CONFIG_LIBDIR="$1" \
        dune build config/c_flags.sexp >"$work/log" 2>&1; then
        printf 'Configuration accepted an input that must fail: %s\n' "$2" >&2
        exit 1
    fi
    if ! grep -F -- "$2" "$work/log"; then
        cat "$work/log" >&2
        exit 1
    fi
}

write_pc() {
    cat >"$work/pkgconfig/box2d.pc" <<EOF
Name: box2d
Description: Box2D configuration test fixture
Version: $1
Cflags: -I$2
Libs: -L$3 -lbox2d
EOF
}

expect_config_failure "$work/empty" 'pkg-config --modversion box2d failed.'

# A successful probe must not hide a later change to the same .pc file.
write_pc 3.2.0 "$includedir" "$libdir"
PKG_CONFIG_PATH="$work/pkgconfig" PKG_CONFIG_LIBDIR="$work/pkgconfig" \
    dune build config/c_flags.sexp
write_pc 3.2.1 "$includedir" "$libdir"
expect_config_failure "$work/pkgconfig" 'pkg-config reports Box2D 3.2.1, but 3.2.0 is required.'

cp -R "$includedir/box2d" "$work/include/"
awk '$1 == "#define" && $2 == "B2_VERSION_MINOR" {$3 = 1} {print}' \
    "$includedir/box2d/base.h" >"$work/include/box2d/base.h"
write_pc 3.2.0 "$work/include" "$libdir"
expect_config_failure "$work/pkgconfig" 'Box2D ABI probe failed.'
grep -E 'error:.*Box2D headers must be version 3\.2\.0' "$work/log"

expect_config_failure "$double_prefix/lib/pkgconfig" 'Box2D ABI probe failed.'
grep -E 'error:.*Box2D double precision is not supported' "$work/log"

# Deliberately hide the double-precision macro and use the single-precision headers.
write_pc 3.2.0 "$includedir" "$double_prefix/lib"
expect_config_failure "$work/pkgconfig" 'Box2D ABI probe failed.'
grep -E 'undefined (reference|symbol).*b2CreateWorld' "$work/log"

build_runtime_override() {
    output=$1
    shift
    "${CC:-cc}" -std=c17 -Wall -Wextra -Wpedantic -I"$includedir" -fPIC -shared \
        -o "$work/replacement/$output" "$@" test/wrong_runtime_version.c
}

build_runtime_override wrong-version.so -DTEST_WRONG_VERSION
build_runtime_override guard-creation.so

# Build against the valid library and resolve the locked interpreter before
# changing the loader environment. The replacements are used only at runtime.
dune build test/version_smoke.exe test/version_smoke.bc
ocamlrun=$(dune exec -- sh -ec 'command -v ocamlrun')
build_dir=${DUNE_BUILD_DIR:-_build}/default

expect_runtime_failure() {
    printf 'Native runtime: '
    LD_LIBRARY_PATH="$1${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" LD_PRELOAD="$work/replacement/$2" \
        "$build_dir/test/version_smoke.exe" --expect-incompatible "$3"
    printf 'Dynamic bytecode runtime: '
    LD_LIBRARY_PATH="$1${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" LD_PRELOAD="$work/replacement/$2" \
        "$ocamlrun" -I "$build_dir/src" "$build_dir/test/version_smoke.bc" --expect-incompatible "$3"
}

expect_runtime_failure "$libdir" wrong-version.so 'Loaded Box2D 3.2.1, but 3.2.0 is required.'
expect_runtime_failure "$double_prefix/lib" guard-creation.so 'Loaded double-precision Box2D, but single precision is required.'
