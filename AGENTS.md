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

## Pre-stable API

- Remove redundant APIs before the first stable release instead of keeping deprecation wrappers.
  Update in-tree callers, examples, tests, and documentation in the same change.
- Make copies and other expensive operations explicit in their names and contracts. Do not hide a
  snapshot in a routine getter.
- Keep distinct ownership and lifetime choices when both are useful.

## Issue Tracking

Use Beads (`bd`) for durable task tracking. Use the `beads` skill for Beads workflow guidance, then
use the `bd` CLI for issue operations.

Run `bd prime` for workflow context, or install hooks (`bd hooks install`) for auto-injection.

### Quick Reference

```bash
bd ready                # Find available work
bd show <id>            # View issue details
bd update <id> --claim  # Claim work
bd close <id>           # Complete work
bd prime                # Refresh Beads context
```

### Rules

- Use `bd` for all task tracking; do not create markdown TODO lists.
- Run `bd prime` when Beads context is missing or stale.
- Keep persistent project memory in Beads via `bd remember`; do not create ad hoc memory files.

**Architecture in one line:** issues live in a local Dolt DB; sync uses `refs/dolt/data` on your git
remote; `.beads/issues.jsonl` is a passive export. See
https://github.com/gastownhall/beads/blob/main/docs/core-concepts/sync-concepts.md for details and
anti-patterns.
