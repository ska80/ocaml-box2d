# Determinism and engine integration

Determinism means that equal inputs produce equal simulation results under a stated contract. It
does not mean that all applications produce identical results.

## Replay contract

DET-01. Preserve caller operation order and native event order within each family. Do not use
unordered registry iteration to schedule native creation or destruction.

DET-02. Test repeated simulations with identical initial definitions, creation order, commands, time
steps, substeps and precision. Record the native build and compiler flags.

DET-03. Test one worker and multiple workers with the same scenario. Compare canonical state and
event sequences. Do not compare process-local binding tokens or native IDs across runs.

DET-04. Use scenario-local logical identities for replay tests. Encode numerical state as
single-precision IEEE 754 bit patterns in a defined byte order. Normalize only values that the test
contract specifies.

DET-05. Compare native and OCaml scenarios with the same inputs and native library. Use equivalent
read points and state fields. Report differences without hiding them through a broad numeric
tolerance.

DET-06. Do not claim cross-platform determinism until the same fixtures pass on each named platform
and build configuration. Do not enable fast-math or incompatible floating-point contraction flags.

DET-07. The binding does not promise rollback determinism or complete native state
serialization. Replay from initial state and ordered commands. Position and velocity do not capture
all solver state.

See the [replay fixture and its test results](31-m4-deterministic-replay.md) for the reference
comparison.

## Lamplane integration contract

The adapter belongs in Lamplane, not this repository. The proposed Dune library name is
`lamplane.physics`. It can depend on `box2d` without changing Lamplane core dependencies.

INT-01. The adapter owns a physics world for each game simulation that needs one. It creates the
world during initialization and closes it during shutdown.

INT-02. The adapter calls `World.step` inside the fixed-tick game update. It obtains the duration
from Lamplane's tick. The binding must not depend on Lamplane's runtime.

INT-03. The adapter maps Lamplane entity identities to binding body and shape tokens. It owns the
mapping and orders entity destruction with native destruction.

INT-04. Dynamic body transforms come from Box2D. The game controls kinematic targets and explicit
teleports. The adapter must not overwrite solver output with stale entity transforms.

INT-05. The adapter applies game commands before the step. It copies event buffers and synchronizes
transforms after the step. It applies event-driven structural changes at explicit boundaries.

INT-06. The adapter owns coordinate conversion, interpolation and sprite origin rules. Movement
events omit manual position changes. The adapter also updates interpolation history when bodies stop
moving.

INT-07. The adapter can use copied sensor and contact events in headless mode. Game rules determine
damage, scoring, audio and removal. The binding does not implement those rules.

INT-08. The adapter retains logical identities for destroyed shapes until their end events
arrive. It must not treat an event token as proof that the native resource is still live.

INT-09. Preserve Lamplane's existing grid and swept collision paths. Do not require rigid body
simulation for every game entity. The binding can operate independently in headless tests.

## Reference workflow

```text
Input and game rules
  -> ordered physics commands
  -> World.step
  -> copied events and transforms
  -> game state updates
  -> render interpolation (outside the binding)
```
