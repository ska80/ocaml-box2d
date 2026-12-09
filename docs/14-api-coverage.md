# Box2D 3.2.0 API coverage

This matrix maps the first release scope to the [v3.2.0 public headers][headers]. Rows without
implementation evidence show planned coverage. An entry point listed as private does not give the
caller access to native handles or memory.

## M0: Build and version

| OCaml API or test | Tagged native entry points | Status and evidence |
| --- | --- | --- |
| `Box2d.version` | `b2GetVersion`, `b2IsDoublePrecision` in [`base.h`][base] | Implemented. [Version and loader tests](15-m0-evidence.md) cover `BUILD-04` and `ERR-01`. |
| Build probe only | `B2_VERSION_*` in [`base.h`][base], `b2Pos` in [`math_types.h`][math], `b2DefaultWorldDef` in [`types.h`][types], `b2CreateWorld` and `b2DestroyWorld` in [`box2d.h`][box2d] | Implemented. The [probe](../config/probe.c) is not an OCaml API. See `BUILD-03`. |

`Box2d.version` takes no handle and changes no native state. It copies the version fields to OCaml.
If the reported version or precision does not match, it raises `Box2d.Error` with kind
`Incompatible_native_library`.

## M1: Values and simulation

| Binding area | Tagged native entry points and types | Status and tests |
| --- | --- | --- |
| `Vec2`, `Transform` | `b2Vec2`, `b2Rot`, and `b2WorldTransform` in [`math_types.h`][math]. | Implemented. [Value tests](16-m1-worlds.md) and [body tests](17-m1-bodies-circles.md) cover finite inputs and rotation. |
| Circle | `b2Circle`, `b2ComputeCircleBounds`, `b2ComputeCircleMass` in [`collision.h`][collision], and `b2CreateCircleShape`. | Implemented. [Body and circle tests](17-m1-bodies-circles.md) cover dimensions, overflow, and contact response. |
| Capsule and segment | `b2Capsule`, `b2Segment` in [`collision.h`][collision], `b2CreateCapsuleShape`, and `b2CreateSegmentShape`. | Implemented. [Geometry tests](18-m1-geometry.md) cover short edges, capsule mass, segment attachment, and contact. |
| Box and convex polygon | `b2MakeBox`, `b2ComputeHull`, `b2ValidateHull`, `b2MakePolygon`, `B2_MAX_POLYGON_VERTICES` in [`collision.h`][collision]. Attach with `b2CreatePolygonShape`. | Implemented. Tests cover mass, overflow, invalid boundaries, and native hull simplification. |
| `Filter`, `Material` | `b2Filter`, `b2SurfaceMaterial` in [`types.h`][types]. `b2Shape_GetFilter`, `b2Shape_SetFilter`, `b2Shape_GetSurfaceMaterial`, `b2Shape_SetSurfaceMaterial`. | Implemented. [Shape property tests](19-m1-shape-properties.md) cover native defaults, 64-bit masks, group overrides, friction, and restitution. |
| World lifetime and stepping | `b2DefaultWorldDef`, `b2CreateWorld`, `b2DestroyWorld`, `b2World_IsValid`, `b2World_Step`. Domain ownership and tokens belong to the binding. | Implemented. [Lifecycle and gate tests](16-m1-worlds.md) cover empty worlds. [Body tests](17-m1-bodies-circles.md) cover stepping with registered resources. |
| World configuration | `b2WorldDef` fields `gravity`, `enableSleep`, `enableContinuous`, and `workerCount`. `B2_MAX_WORKERS` in [`constants.h`][constants]. | Implemented. Tests cover worker bounds, gravity, live steps at one and four workers, and the continuous collision switch. |
| Body lifetime and kind | `b2DefaultBodyDef`, `b2CreateBody`, `b2DestroyBody`, `b2Body_IsValid`, `b2Body_GetType`, `b2Body_SetType`, `b2StoreBodyId`. | Implemented. Tests cover creation, kind changes, identity, lookup, and cascade. |
| Body coordinates and velocity | `b2Body_GetPosition`, `b2Body_GetTransform`, `b2Body_SetTransform`, linear and angular velocity accessors. | Implemented. Tests cover teleports, static velocity no-ops, and kinematic motion. |
| Body forces and impulses | `b2Body_ApplyForce`, `b2Body_ApplyLinearImpulse`, `b2Body_ApplyTorque`, `b2Body_ApplyAngularImpulse`. | Implemented. Tests cover linear and angular response, torque clearing, and wake flags on sleeping bodies. |
| Body motion configuration | Linear and angular damping accessors, gravity scale, motion locks, and bullet accessors. | Implemented. [Body control tests](20-m1-body-controls.md) cover finite inputs, controlled motion, and continuous collision. |
| Body awake and enabled state | `b2Body_IsAwake`, `b2Body_SetAwake`, `b2Body_EnableSleeping`, `b2Body_IsSleepingEnabled`, `b2Body_IsEnabled`, `b2Body_Enable`, `b2Body_Disable`. | Implemented. Tests cover sleeping, waking, and disabling while retaining shape identity. |
| Body mass and inertia | `b2Body_GetMass`, `b2Body_GetRotationalInertia`, `b2Body_UpdateMassFromShapes`. | Implemented. Tests compare mass before and after circle changes. |
| Shape lifetime and sensor setup | `b2DefaultShapeDef`, `b2DestroyShape`, `b2Shape_IsValid`, `b2Shape_GetBody`, `b2StoreShapeId`. | Implemented. [Body and circle tests](17-m1-bodies-circles.md) cover individual destruction, cascade, lookup, and absence of sensor collision response. Other shapes use the same registry. |
| Shape density and event configuration | `b2Shape_GetDensity`, `b2Shape_SetDensity`, `b2ShapeDef` flags `enableContactEvents`, `enableHitEvents`, `enableSensorEvents`. | Density edits update and validate mass. Creation flags control the sensor, contact, and hit snapshots below. |

## M2: Events and bulk reads

| Binding area | Tagged native entry points and types | Status and tests |
| --- | --- | --- |
| Movement | `b2World_GetBodyEvents`, `b2BodyMoveEvent`, `b2StoreBodyId`. | Implemented. [Movement tests](21-m2-movement.md) cover native order, sleep flags, copy boundaries, and capture failures. |
| Contacts | `b2World_GetContactEvents`, `b2ContactBeginTouchEvent`, `b2ContactEndTouchEvent`, `b2ContactHitEvent`. | Implemented. [Contact tests](23-m2-contact-events.md) cover native order and hit payload, destruction, capacity, and failed capture. The binding ignores native contact IDs. |
| Sensors | `b2World_GetSensorEvents`, `b2SensorBeginTouchEvent`, `b2SensorEndTouchEvent`. | Implemented. [Sensor tests](22-m2-sensor-events.md) cover native order, destruction, capacity, and capture failures. |
| Retained shape identity | `b2StoreShapeId` in [`id.h`][id], used privately. | Implemented for sensor and contact end snapshots. Tests cover expiry, direct and cascade destruction, and a retained-ID collision. |
| Transform reads | `b2Body_IsValid`, `b2Body_GetTransform`, `b2IsValidWorldTransform`. | Implemented. [Bulk transform tests](24-m2-transform-reads.md) cover token order, scalar agreement, capacity, aliasing, and failure before publication. |
| Reusable buffers | Copied event fields and batched transform reads. No borrowed storage. | All M2 layouts are implemented and tested. |

## M3: Joints, queries and debug data

| Binding area | Tagged native entry points and types | Status and tests |
| --- | --- | --- |
| Joint lifetime and local frames | `b2JointDef`, `b2Joint_IsValid`, `b2StoreJointId`, `b2DestroyJoint`, `b2Joint_GetBodyA`, `b2Joint_GetBodyB`, local frame and collision accessors. | Implemented for all six joint types. [Joint tests](25-m3-distance-joints.md) cover ownership, cascade, validation, and frame changes. Mixed joint tests cover kind checks. |
| Distance joint | `b2DefaultDistanceJointDef`, `b2CreateDistanceJoint`, `b2DistanceJoint_*` rest length, limits, spring and motor settings. | Implemented. [Distance tests](25-m3-distance-joints.md) cover spring settling and both motor limits. |
| Revolute joint | `b2DefaultRevoluteJointDef`, `b2CreateRevoluteJoint`, `b2RevoluteJoint_*` settings and reads. | Implemented. [Hinge tests](26-m3-axis-joints.md) cover relative angle, motor torque, angular limits, and spring target. |
| Prismatic joint | `b2DefaultPrismaticJointDef`, `b2CreatePrismaticJoint`, `b2PrismaticJoint_*` settings and reads. | Implemented. [Slider tests](26-m3-axis-joints.md) cover the local axis, motor force, translation limits, and spring target. |
| Weld joint | `b2DefaultWeldJointDef`, `b2CreateWeldJoint`, `b2WeldJoint_*` settings and reads. | Implemented. [Weld tests](27-m3-weld-wheel-motor.md) cover rigid and damped constraints. |
| Wheel joint | `b2DefaultWheelJointDef`, `b2CreateWheelJoint`, `b2WheelJoint_*` settings and reads. | Implemented. [Wheel tests](27-m3-weld-wheel-motor.md) cover suspension, travel limits, and motor torque. |
| Motor joint | `b2DefaultMotorJointDef`, `b2CreateMotorJoint`, `b2MotorJoint_*` settings and reads. | Implemented. [Motor tests](27-m3-weld-wheel-motor.md) cover velocity targets in world axes and frame alignment under spring control. |
| Joint threshold events | `b2Joint_SetForceThreshold`, `b2Joint_SetTorqueThreshold`, both threshold getters, and `b2World_GetJointEvents`. | Implemented. [Joint event tests](28-m3-joint-threshold-events.md) cover force and torque reports, native order, buffer capacity, and capture failure. A report leaves the joint live. |
| Closest and all-hit ray casts | `b2World_CastRayClosest`, `b2World_CastRay`, `b2DefaultQueryFilter`. | Implemented. [Query tests](29-m3-spatial-queries.md) compare native hit data, initial overlap, and ordering. |
| AABB overlaps | `b2World_OverlapAABB`. Copy candidate tokens, not exact intersections. | Implemented. Tests cover broad-phase candidates, ordering, and capacity retry. |
| Shape casts | `b2MakeOffsetProxy`, `b2World_CastShape`. | Implemented. Tests cover geometry validation, rotation before casting, and copied native hits. |
| Debug geometry | `b2DefaultDebugDraw`, `b2World_Draw`. The callbacks stay in C. | Implemented. [Debug tests](30-m3-debug-geometry.md) cover copied lines, circles, capsules, polygons, points, transforms, and bounds. Tests also cover capacity and collector failure. Text is not collected. |

M4 adds matched native tests and benchmarks. It does not expose native replay or snapshot APIs.

## Outside this release

| Area | Tagged native entry points or types | Status |
| --- | --- | --- |
| Chains | `b2CreateChain`, `b2DestroyChain`, `b2Chain_*`, `b2CreateChainSegmentShape`. | Deferred. |
| Extra joints and character movers | `b2CreateFilterJoint`, `b2CreateMoverJoint`, `b2CreatePogoJoint`, `b2World_CastMover`, `b2World_CollideMover`. | Deferred. |
| Standalone collision and tree APIs | `b2Collide*`, `b2ComputeShapeDistance`, `b2CreateDynamicTree`, `b2DynamicTree_*` in [`collision.h`][collision]. | Deferred. |
| Native snapshot and recording | `b2World_GetSnapshot`, `b2World_RestoreFromSnapshot`, `b2Recording_*`. | Deferred. |
| Global settings, raw user data, caller-supplied callbacks | `b2SetAllocator`, `b2SetAssertCallback`, `b2World_SetPreSolveCallback`, `b2World_SetCustomFilterCallback`, native user data pointers. | Excluded by `SCOPE-05` and `RT-06` to `RT-07`. |

Other tagged operations are not part of the public contract unless a specification adds them.

[headers]: https://github.com/erincatto/box2d/tree/v3.2.0/include/box2d
[base]: https://github.com/erincatto/box2d/blob/v3.2.0/include/box2d/base.h
[box2d]: https://github.com/erincatto/box2d/blob/v3.2.0/include/box2d/box2d.h
[collision]: https://github.com/erincatto/box2d/blob/v3.2.0/include/box2d/collision.h
[constants]: https://github.com/erincatto/box2d/blob/v3.2.0/include/box2d/constants.h
[id]: https://github.com/erincatto/box2d/blob/v3.2.0/include/box2d/id.h
[math]: https://github.com/erincatto/box2d/blob/v3.2.0/include/box2d/math_types.h
[types]: https://github.com/erincatto/box2d/blob/v3.2.0/include/box2d/types.h
