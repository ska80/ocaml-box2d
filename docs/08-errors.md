# Errors and validation

## Error classes

| Condition | Public behavior |
| --- | --- |
| Invalid numeric value, range or geometry | `Invalid_argument` |
| Closed, stale or foreign handle | `Invalid_argument` |
| Wrong domain or concurrent binding entry | `Invalid_argument` |
| Insufficient caller buffer capacity | `Need_capacity` |
| No matching live token or query hit | `None` |
| Reported native creation failure | `Box2d.Error` |
| Reported native version or precision mismatch | `Box2d.Error` with kind `Incompatible_native_library` |
| Resource token exhaustion | `Box2d.Error` with kind `Token_exhausted` |
| Step sequence exhaustion | `Box2d.Error` with kind `Step_sequence_exhausted` |
| Detected registry inconsistency or failed world | `Box2d.Error` |
| Allocation failure | `Out_of_memory` after safe cleanup or failure marking |

ERR-01. Define a structured exception for native failures and binding invariants. Include the
operation, a stable error category and a diagnostic message. Do not invent native error text if
Box2D returns none.

ERR-02. Validate each documented native precondition before the corresponding call. Use the tagged
public headers and tests as the source for native constraints. Reject invalid input before mutation.

ERR-03. Native functions can have no error return. Do not claim to detect every native failure. Do
not intercept native assertions and continue simulation.

ERR-04. If an unexpected native state makes a world unsafe to use, mark it failed. Permit explicit
destruction. Do not continue simulation with inconsistent identity data.

ERR-05. Keep error messages actionable. Include the parameter or resource type and the violated
rule. Never include raw native addresses as public identities.

ERR-06. Validate stale handles through the registry before native validity calls. Idempotent
destruction is the documented exception to stale-handle rejection.

ERR-07. A creation failure must not expose a partial handle. If native creation succeeds but binding
registration fails, clean up or fail the world as specified by LIFE-16.

ERR-08. A native abort, fatal assertion or operating system failure can terminate the process. The
binding does not provide process isolation or crash recovery.

## Validation coverage

Maintain a table of wrapped functions with input constraints, ownership checks and failure
behavior. Add boundary tests for each constraint. Keep the table with the public API reference.
