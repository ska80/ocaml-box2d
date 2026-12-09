#!/bin/sh
set -eu

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
prefix="$work/prefix"

dune build @install
# Dune 3.25 requires --pkg=disabled for the install copy, not the build.
dune exec -- dune install --pkg=disabled --prefix "$prefix" --libdir "$prefix/lib" box2d

test -f "$prefix/lib/stublibs/dllbox2d_stubs.so"
mkdir "$work/consumer"
cp test/version_smoke.ml "$work/consumer/"
printf '(lang dune 3.25)\n' >"$work/consumer/dune-project"
cat >"$work/consumer/dune" <<'EOF'
(executable
 (name version_smoke)
 (libraries box2d)
 (modes native byte))
EOF

# Reuse the locked compiler, but find box2d only in the temporary prefix.
dune exec -- sh -eu -s -- "$work/consumer" "$prefix" <<'EOF'
cd "$1"
unset DUNE_BUILD_DIR DUNE_ROOT DUNE_SOURCEROOT DUNE_WORKSPACE INSIDE_DUNE
export OCAMLPATH="$2/lib"
export CAML_LD_LIBRARY_PATH="$2/lib/stublibs"
dune build --pkg=disabled ./version_smoke.exe ./version_smoke.bc
printf 'Installed native consumer: '
_build/default/version_smoke.exe
printf 'Installed dynamic bytecode consumer: '
ocamlrun _build/default/version_smoke.bc
EOF
