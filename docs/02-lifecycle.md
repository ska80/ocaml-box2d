# Resource ownership and identity

A handle is a typed reference to a native resource. A token is a unique binding identity. It never
repeats during the process lifetime.

## Ownership

```text
World
  Body
    Shape
  Joint (references two bodies in the same world)
```

LIFE-01. `World.create` returns an open world. `World.destroy` closes it and all its
children. `Body.destroy` invalidates its shapes and attached joints. Use the native cascade once,
not separate destruction calls for resources that Box2D already destroys.

LIFE-02. `Shape.destroy` and `Joint.destroy` invalidate the selected resource only. A closed handle
must never reach a native resource operation. Destruction is idempotent for an already closed handle
on its owner domain.

LIFE-03. `World.with_world` must use exception-safe cleanup. Cleanup must also work for a failed
world. Do not use finalizers to destroy native worlds or their children.

LIFE-04. Child handles retain their world control object. Remove dead registry entries after their
tombstone lifetime ends. Native control memory must remain valid while any handle refers to it. The
binding must release that memory when it has no references. A finalizer can release binding-only
memory but must not call Box2D.

LIFE-05. An abandoned open world is a resource leak and a caller error. Document the rule. Provide a
test-only live-world count to detect leaks.

## Registry and tokens

LIFE-06. Every world, body, shape and joint must receive a unique positive 64-bit binding
token. Reserve zero for absence. Reject token exhaustion before native creation. Tokens are not
native IDs or persistent game identities.

LIFE-07. The private registry must record type, world ownership, native ID, token and live
state. Body entries must track child shapes and attached joints. Keep reverse lookup tables for
events and queries.

LIFE-08. Resolve an operation through the live registry and validate its native ID where
applicable. Native generation counters alone do not establish identity. Never reconstruct a public
handle from unchecked bits.

LIFE-09. Use the tagged header helpers for native ID storage and comparison. Do not inspect ID
fields or depend on their layout. Registry keys must include native object type and world identity.

LIFE-10. A destroyed shape can appear in a later end event. Keep its reverse mapping as a tombstone,
a record of a removed resource. Remove its token from live lookup immediately. Keep the reverse
mapping until the next successful capture of all implemented event families. Only end events can use
this mapping. Existing copied events retain binding tokens, not native IDs.

LIFE-11. If a new native ID conflicts with a retained tombstone, do not associate it with either
identity. Mark the world failed and report the conflict. Destroy the world during cleanup. Test this
case with an injected registry collision.

LIFE-12. Invalidate all affected registry entries before an operation returns. A retained handle to
a deleted body, shape or joint must not refer to a replacement resource. Verify this under repeated
creation and destruction.

## Public identity

LIFE-13. Provide explicit `equal` and `token` operations for handles. Compare binding tokens for
equality. The owner domain can use these operations even after destruction. They do not call Box2D.
Do not support polymorphic comparison or marshaling as public contracts. Do not reconstruct handles
from serialized tokens.

LIFE-14. Provide typed token resolution through an open world on its owner domain. Return `None` for
a destroyed or foreign resource. A token from an event does not grant access to a destroyed native
object.

LIFE-15. Reject a joint that references bodies from different worlds. Reject a batch that contains
foreign or stale handles before a native operation starts.

## Allocation failures

LIFE-16. Reserve registry capacity and allocate result storage before native creation where
possible. If a later operation fails, destroy an uncommitted native resource or mark its world
failed. Do not leave a live resource without an owner.

LIFE-17. A failed world permits destruction and binding-only diagnostics. It rejects all other
simulation operations. A failure must not prevent cleanup of its native world.
