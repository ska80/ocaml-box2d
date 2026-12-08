# References and decisions

## Primary references

Use the tagged source as the authority for API details. The online manual can change after this
specification date.

- [Box2D v3.2.0 release](https://github.com/erincatto/box2d/releases/tag/v3.2.0)
- [Box2D v3.2.0 public headers](https://github.com/erincatto/box2d/tree/v3.2.0/include/box2d)
- [Box2D v3.2.0 CMake configuration](https://github.com/erincatto/box2d/blob/v3.2.0/CMakeLists.txt)
- [Box2D v3.2 release notes](https://box2d.org/documentation/md_release__notes__v320.html)
- [Box2D simulation manual](https://box2d.org/documentation/md_simulation.html)
- [Box2D FAQ](https://box2d.org/documentation/md_questions.html)
- [OCaml 5.5 C interface](https://ocaml.org/manual/5.5/intfc.html)
- [Dune foreign stubs](https://dune.readthedocs.io/en/stable/reference/foreign-stubs.html)
- [OCaml SDL3](https://github.com/ska80/ocaml-sdl3)
- [Lamplane](https://github.com/ska80/lamplane)

## Proposed decisions

| Decision | Rationale |
| --- | --- |
| Pin 3.2.0 | Stable release and a defined native API baseline |
| Single precision | One ABI and compact numeric buffers |
| Explicit destruction | Predictable native lifetime independent of GC |
| Process-wide call gate | Conservative first-release concurrency model |
| Native worker scheduler | Parallel solver without OCaml callbacks |
| Copied event snapshots | Safe lifetime across native mutations |
| Binding tokens | Prevent stale native ID reuse from changing identity |
| System library discovery | No hidden downloads during Dune builds |
| Separate Lamplane adapter | Independent physics and game engine releases |

## Open decisions

- Review availability of the planned opam package name `box2d`.
- Qualify additional operating systems and OCaml versions before advertising support.
- Confirm the MIT license with the project owner.
- Select reference hardware and adjust provisional performance targets from measurements.
- Derive exact preconditions and signatures from the tagged headers as each wrapper is implemented.
  Use the [coverage matrix](14-api-coverage.md) to track the implementation and tests.

See the [M0 evidence](15-m0-evidence.md) for the build and version tests. API fragments for later
milestones remain proposals.
