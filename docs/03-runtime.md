# Runtime and C interface

An OCaml domain is an execution unit that can operate in parallel. Native workers are Box2D threads,
not OCaml domains.

## Concurrency contract

RT-01. A world belongs to the OCaml domain that creates it. Reject calls from other domains,
including destruction. Do not support ownership transfer in the first release.

RT-02. The first release must serialize native binding calls across all worlds. Use a process-wide
nonblocking gate. Reject concurrent entry instead of waiting. Pure value operations do not require
the gate.

The cleanup in `World.with_world` is the only exception to nonblocking entry. It releases the OCaml
runtime if it must wait for a native call to finish. It closes the world before returning or passing
on the caller's exception, so a busy gate cannot leave an open world behind. The scope does not hold
the gate while it runs the caller's function.

RT-03. The gate must also prevent reentry from system threads on the same domain. Hold it across
validation, native work, event capture and registry updates. Release it on all normal and
exceptional paths.

RT-04. Use the native Box2D 3.2 scheduler. Default to one worker. Accept worker counts from 1
through `B2_MAX_WORKERS`. Set no external task callbacks.

RT-05. The C stub for `World.step` must release the OCaml runtime system during native
simulation. Keep the gate held. Reacquire the runtime before OCaml allocation, error reporting or
access to OCaml data.

RT-06. Do not invoke OCaml code from any Box2D callback. Native query and debug collectors can use C
callbacks. They must not call OCaml or raise OCaml exceptions.

RT-07. Do not change global Box2D settings, allocators, assertion handlers or length
units. Applications must not mix this binding with another Box2D user in the same process without
separate qualification.

## C safety

RT-08. Use the OCaml C interface rooting rules for every live OCaml value. Use `CAMLparam`,
`CAMLlocal` and `CAMLreturn` where required. Never store an unregistered OCaml heap pointer in
native memory.

RT-09. Before runtime release, copy all scalar inputs into native values. Keep any required OCaml
owner values rooted. Do not access OCaml values or heap fields until runtime reacquisition.

RT-10. Only use a `noalloc` primitive after an audit proves that it cannot allocate, raise, release
the runtime or call OCaml. Treat general operations as allocating until that audit passes.

RT-11. Use checked native allocation sizes and buffer offsets. Validate integer conversions before
narrowing. Do not cast OCaml numeric arrays to Box2D structs.

RT-12. Preallocate result handles before ownership changes where possible. Finish native cleanup
before raising an OCaml exception. Preserve the registry if an allocation fails.

RT-13. Use stable native storage for registry state. If a custom block stores a pointer, its
finalizer must release only binding-owned memory that no active call uses.

RT-14. Use C17 and compile with warnings enabled. Do not rely on undefined behavior, unchecked
aliasing or compiler-specific struct packing.

## Later work

Parallel calls on independent worlds, domain transfer and custom task systems are deferred. Their
implementation requires a new concurrency contract and tests. Native workers in a single step do not
violate the current gate rule.
