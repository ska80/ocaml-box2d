# Events and reusable buffers

An event snapshot is a copy of the events from one simulation step. It belongs to the binding, not
Box2D.

## Event contract

EVT-01. Capture native movement, contact begin, contact end, contact hit, sensor begin and sensor
end events. Add joint threshold events in M3.

EVT-02. Copy native arrays before any operation that can invalidate them. Never expose their
addresses, borrowed slices or Bigarray views of native memory.

EVT-03. Keep one complete snapshot per world. It is empty before the first step. Publish all
implemented event families together after successful capture. If any family fails, do not replace
the previous snapshot. Destroy the snapshot with the world.

EVT-04. Preserve native order within each event family. Do not claim that separate families
establish a common chronology. Do not deduplicate or omit events.

EVT-05. Convert native resource IDs to binding tokens during capture. Resolve end events through
live entries or tombstones. Never query a destroyed shape for its body or material.

EVT-06. If a required identity cannot be resolved, fail the capture and mark the world failed. Do
not fabricate tokens. Preserve the step sequence for diagnostics.

EVT-07. Contact IDs are native references that can expire after a step or mutation. Do not query,
store or expose them. Copy the shape tokens and the documented hit fields. A begin event does not
imply that a hit event exists. A hit can report an impulse from a speculative contact, which Box2D
creates before the shapes touch.

EVT-08. Event snapshots must remain readable after ordinary world mutations. They describe the
completed step, not the current live state. Event tokens can refer to destroyed resources.

For a joint threshold event, copy only the joint token. Box2D does not return the measured force,
measured torque, or the threshold that caused the event. Resolve the joint through its live registry
at capture time. If the caller later destroys the joint, the token stays in the snapshot.  A joint
threshold event does not need a tombstone.

## Bulk buffer layout

The following layouts define logical columns. Each family has its own buffer and capacity. All
columns use one-dimensional Bigarrays with C layout.

| Family | `int64` columns | `float32` columns | `int32` columns |
| --- | --- | --- | --- |
| Movement | body | x, y, cosine, sine | fell asleep (0 or 1) |
| Contact begin | shape A, shape B | None | None |
| Contact end | shape A, shape B | None | None |
| Contact hit | shape A, shape B | point x, point y, normal x, normal y, approach speed | None |
| Sensor begin/end (separate) | sensor, visitor | None | None |
| Joint threshold | joint | None | None |
| Transform reads | body | x, y, cosine, sine | None |

BUF-01. Allocate buffers through typed constructors. Store capacity separately from the valid row
count. Use native-endian columns. Do not expose native padding or native struct layouts.

BUF-02. Provide count accessors and a bulk copy operation for each event family. Associate copied
rows with the source world token and step sequence. Do not require one foreign call per row.

BUF-03. On insufficient capacity, return the required count without changing the destination or its
metadata. Allow the caller to resize and retry without another simulation step.

BUF-04. On success, replace valid rows and metadata. Ignore unused rows. The caller owns copies
independently of the world and subsequent steps.

BUF-05. Validate buffer kind, dimension, layout and size before a native write. Reject overlapping
input and output storage where the implementation accepts caller-supplied arrays. Use checked
multiplication for byte sizes.

BUF-06. Buffer access and mutation must not overlap across domains or system threads. The caller
must not modify or read a buffer during a native write. Document this as a caller obligation.

BUF-07. Reuse snapshot storage and caller buffers after capacity growth. Record allocation and
copying costs separately. Do not allocate an OCaml record for each row on the bulk path.

BUF-08. Provide optional allocating convenience readers. Their results must contain the same fields,
order and tokens as the bulk operation.

## Proposed API

```ocaml
type copy_result = Copied of int | Need_capacity of int

module Event : sig
  module Movement : sig
    type buffer
    val create : capacity:int -> buffer
    val count : World.t -> int
    val copy_into : World.t -> buffer -> copy_result
    val length : buffer -> int
    val step_sequence : buffer -> int64 option
  end
end
```

The final interface must expose typed column accessors and the world token. A new buffer has zero
valid rows and no world or step metadata. A successful copy records the source world even if the
snapshot is empty. Before the first step, the copied step sequence is absent. A completed step with
no events still has a sequence.

## Bulk transform reads

Transform reads use the buffer rules above and `SIM-16`. Unlike event copies, they read live state.
The step sequence records the last advance, not when a transform changed. A manual pose change can
occur without a new sequence. The input length determines the row count, so no separate count call
is needed. To read a prefix, pass a Bigarray slice.

Reject input storage that overlaps the destination, even if only a subrange overlaps. A buffer that
is too small returns the required count without looking up tokens. Do not access the destination or
modify the input tokens while a read is active. The binding uses private storage to complete the
read before replacing any output. If this storage cannot grow, the read raises `Out_of_memory`
without changing the world or destination.

## Snapshot allocation failure

BUF-09. The native step cannot be undone. If snapshot allocation fails after advancement, mark the
world failed. Report the failure without presenting an incomplete snapshot as a successful step.

BUF-10. A buffer capacity failure during a read is recoverable. It does not fail the world or
advance time.
