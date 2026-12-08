#!/bin/sh
set -eu

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
prefix="$work/prefix"

dune build @install
dune install --prefix "$prefix" --libdir "$prefix/lib" box2d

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

cd "$work/consumer"
export OCAMLPATH="$prefix/lib"
export CAML_LD_LIBRARY_PATH="$prefix/lib/stublibs"
dune build ./version_smoke.exe ./version_smoke.bc
printf 'Installed native consumer: '
_build/default/version_smoke.exe
printf 'Installed dynamic bytecode consumer: '
ocamlrun _build/default/version_smoke.bc
