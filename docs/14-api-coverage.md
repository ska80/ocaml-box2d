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
| `Vec2`, `Transform` | `b2Vec2` in [`math_types.h`][math] for world gravity. `b2Rot` and `b2WorldTransform` conversion will follow with bodies. | Pure value types implemented. [Boundary and rotation tests](16-m1-worlds.md) cover the value part of `TEST-01`. |
| Circle, capsule, segment | `b2Circle`, `b2Capsule`, `b2Segment` in [`collision.h`][collision]. Attach them with `b2CreateCircleShape`, `b2CreateCapsuleShape`, `b2CreateSegmentShape`. | `TEST-01`, `TEST-05`: validate dimensions and body type. |
| Box and convex polygon | `b2MakeBox`, `b2ComputeHull`, `b2ValidateHull`, `b2MakePolygon`, `B2_MAX_POLYGON_VERTICES` in [`collision.h`][collision]. Attach with `b2CreatePolygonShape`. | `TEST-01`, `TEST-05`: reject degenerate or invalid geometry. |
| `Filter`, `Material` | `b2DefaultFilter`, `b2DefaultSurfaceMaterial` in [`types.h`][types]. `b2Shape_GetFilter`, `b2Shape_SetFilter`, `b2Shape_GetSurfaceMaterial`, `b2Shape_SetSurfaceMaterial`. | `TEST-01`, `TEST-05`: preserve 64 bits and test collision filtering. |
| World lifetime and stepping | `b2DefaultWorldDef`, `b2CreateWorld`, `b2DestroyWorld`, `b2World_IsValid`, `b2World_Step`. Domain ownership and tokens belong to the binding. | Implemented for empty worlds. [Lifecycle and gate tests](16-m1-worlds.md) cover part of `TEST-02` through `TEST-04`. |
| World configuration | `b2WorldDef` fields `gravity`, `enableSleep`, `enableContinuous`, and `workerCount`. `B2_MAX_WORKERS` in [`constants.h`][constants]. | Implemented. Worker bounds are tested. `TEST-05` behavior needs bodies and shapes. |
| Body lifetime and kind | `b2DefaultBodyDef`, `b2CreateBody`, `b2DestroyBody`, `b2BodyType` with `b2_staticBody`, `b2_kinematicBody`, and `b2_dynamicBody`. | `TEST-02`, `TEST-05`: destroy orders, free fall, kinematic movement. |
| Body coordinates and velocity | `b2Body_GetPosition`, `b2Body_GetTransform`, `b2Body_SetTransform`, linear and angular velocity accessors. | `TEST-01`, `TEST-05`: finite values and native motion. |
| Body forces and impulses | `b2Body_ApplyForce`, `b2Body_ApplyTorque`, `b2Body_ApplyLinearImpulse`, `b2Body_ApplyAngularImpulse`. | `TEST-05`: forces, impulses, wake behavior. |
| Body motion configuration | Linear and angular damping accessors, `b2Body_SetGravityScale`, `b2Body_SetMotionLocks`, `b2Body_SetBullet`. | `TEST-01`, `TEST-05`: inputs and controlled motion. |
| Body awake and enabled state | `b2Body_IsAwake`, `b2Body_SetAwake`, `b2Body_EnableSleeping`, `b2Body_IsEnabled`, `b2Body_Enable`, `b2Body_Disable`. | `TEST-05`: sleeping and disabled bodies. |
| Body mass and inertia | `b2Body_GetMass`, `b2Body_GetRotationalInertia`, `b2Body_UpdateMassFromShapes`. | `TEST-05`: compare mass before and after shape changes. |
| Shape lifetime and sensor setup | `b2DefaultShapeDef`, shape constructors above, `b2DestroyShape`, `b2Shape_GetBody`, `b2Shape_IsSensor`. | `TEST-02`, `TEST-05`: cleanup and sensor response. |
| Shape density and event configuration | `b2Shape_GetDensity`, `b2Shape_SetDensity`, `b2ShapeDef` flags `enableContactEvents`, `enableHitEvents`, `enableSensorEvents`. | `TEST-01`, `TEST-05`; check event flags with `TEST-06` in M2. |

## M2: Events and bulk reads

| Binding area | Tagged native entry points and types | Planned tests |
| --- | --- | --- |
| Movement | `b2World_GetBodyEvents`, `b2BodyMoveEvent`. | `TEST-06`, `TEST-07`: order, sleep flag, copy boundaries. |
| Contacts | `b2World_GetContactEvents`, `b2ContactBeginTouchEvent`, `b2ContactEndTouchEvent`, `b2ContactHitEvent`. | `TEST-06`, `TEST-07`: begin, end, hit, and destruction. |
| Sensors | `b2World_GetSensorEvents`, `b2SensorBeginTouchEvent`, `b2SensorEndTouchEvent`. | `TEST-06`, `TEST-07`: begin, end, and destruction. |
| Retained shape identity | `b2StoreShapeId` in [`id.h`][id], used privately. | `TEST-03`, `TEST-06`: ID reuse and destruction. |
| Reusable buffers | Copied event fields and batched `b2Body_GetTransform` results. No borrowed storage. | `TEST-06`, `TEST-07`, `TEST-12`: compare scalar and bulk results and exercise failures. |

## M3: Joints, queries and debug data

| Binding area | Tagged native entry points and types | Planned tests |
| --- | --- | --- |
| Joint lifetime and local frames | `b2JointDef`, `b2DestroyJoint`, `b2Joint_GetBodyA`, `b2Joint_GetBodyB`, local-frame and collision accessors. | `TEST-02`, `TEST-05`: validate bodies and destruction order. |
| Distance joint | `b2DefaultDistanceJointDef`, `b2CreateDistanceJoint`, `b2DistanceJoint_*` configuration and read operations. | `TEST-05`: rest length, limits, spring and motor. |
| Revolute joint | `b2DefaultRevoluteJointDef`, `b2CreateRevoluteJoint`, `b2RevoluteJoint_*` configuration and read operations. | `TEST-05`: angle, limits, spring and motor. |
| Prismatic joint | `b2DefaultPrismaticJointDef`, `b2CreatePrismaticJoint`, `b2PrismaticJoint_*` configuration and read operations. | `TEST-05`: axis, limits, spring and motor. |
| Weld joint | `b2DefaultWeldJointDef`, `b2CreateWeldJoint`, `b2WeldJoint_*` configuration and read operations. | `TEST-05`: constrain translation and rotation. |
| Wheel joint | `b2DefaultWheelJointDef`, `b2CreateWheelJoint`, `b2WheelJoint_*` configuration and read operations. | `TEST-05`: limits, suspension and motor. |
| Motor joint | `b2DefaultMotorJointDef`, `b2CreateMotorJoint`, `b2MotorJoint_*` configuration and read operations. | `TEST-05`: velocity targets and force limits. |
| Joint threshold events | `b2Joint_SetForceThreshold`, `b2Joint_SetTorqueThreshold`, `b2World_GetJointEvents`. | `TEST-06`: threshold events leave the joint live. |
| Closest and all-hit ray casts | `b2World_CastRayClosest`, `b2World_CastRay`, `b2DefaultQueryFilter`. | `TEST-08`: hits, initial overlap, ordering. |
| AABB overlaps | `b2World_OverlapAABB`. Copy candidate tokens, not exact intersections. | `TEST-07`, `TEST-08`: capacity and candidates. |
| Shape casts | `b2MakeProxy`, `b2World_CastShape`. | `TEST-07`, `TEST-08`: capacity, hits, ordering. |
| Debug geometry | `b2DefaultDebugDraw`, `b2World_Draw`. The callbacks stay in C. | `TEST-08`, `TEST-12`: copied geometry and collector failure. |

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
