# Implementation guide

Do not commit without approval. Leave changes unstaged for the owner to review and stage.

Read `docs/README.md` and `docs/12-roadmap.md` before you change the project. Read the
specifications that apply to each change. Treat requirement IDs as acceptance criteria.

- Implement one milestone at a time. Keep the public `.mli` files and tests in the same change.
- Use the Dune executable on `PATH`. Manage the project toolchain and dependencies with `dune.lock`,
  not Opam.
- Use OCaml 5 and native C17 stubs. Use only the Box2D 3.2.0 public API.
- Keep native handles abstract. Enforce ownership, lifetime and domain rules before native calls.
- Do not use OCaml callbacks from Box2D. Do not expose borrowed native memory.
- Keep C field and constructor order in sync with OCaml types.
- Keep explicit cleanup and bulk operations. Do not introduce SDL and Lamplane dependencies.
- Run `dune build @all` and `dune runtest` after M0. Run the applicable native tests and benchmarks
  before a milestone closes.
- Record actual test results and measurements. Do not claim that a requirement passes without
  evidence.
- Update the specification first if an implementation decision changes a contract. Record the reason
  and affected requirements.
- After implementing changes, format all new or modified project source files, including tests,
  examples, and benchmarks, before running final checks or committing. Use `ocamlformat --inplace`
  for `.ml` and `.mli` files and `clang-format -i` for C source and header files, with the
  repository's `.ocamlformat` and `.clang-format` configurations. Use the appropriate formatter for
  other source languages. Do not format generated files or vendored sources.
