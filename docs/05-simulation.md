# Simulation API

The following signatures are proposed interface fragments. They describe behavior and module
boundaries, not a complete compilable interface.

## World

```ocaml
module World : sig
  type t
  type config
  val config : ?gravity:Vec2.t -> ?workers:int ->
    ?sleep:bool -> ?continuous:bool -> unit -> config
  val create : config -> t
  val destroy : t -> unit
  val with_world : config -> (t -> 'a) -> 'a
  val token : t -> int64
  val equal : t -> t -> bool
  val step_sequence : t -> int64
  val step : t -> dt:float -> substeps:int -> unit
end
```

SIM-01. Create definitions through `b2DefaultWorldDef`. Default to native gravity, sleep and
continuous collision settings, with one worker.

SIM-02. Accept a positive finite step duration and 1 to 64 substeps. The duration must stay positive
when converted to single precision. Reject a duration if Box2D's reciprocal step or substep rate
cannot fit in single precision. These checks prevent a zero duration or an infinite solver rate.

SIM-03. Each call to `World.step` advances time once. It calls `b2World_Step` once. The binding does
not accumulate time, schedule frames or interpolate rendering.

SIM-04. Capture the event snapshot before a successful step returns. The step sequence starts at
zero and increments after native advancement, even if capture fails. The owner can read it for
diagnostics on a failed or closed world. Reject sequence exhaustion before advancing. If event
capture fails, mark the world failed.

SIM-05. Document the recommended starting configuration of 60 Hz and four substeps. Do not treat it
as a fixed API limitation.

## Bodies

```ocaml
module Body : sig
  type t
  type kind = Static | Kinematic | Dynamic
  type config
  val config : ?kind:kind -> ?position:Vec2.t ->
    ?angle:float -> unit -> config
  val create : World.t -> config -> t
  val destroy : t -> unit
  val position : t -> Vec2.t
  val transform : t -> Transform.t
  val set_transform : t -> Transform.t -> unit
  val linear_velocity : t -> Vec2.t
  val set_linear_velocity : t -> Vec2.t -> unit
  val apply_force : t -> force:Vec2.t -> point:Vec2.t -> wake:bool -> unit
  val apply_linear_impulse : t -> impulse:Vec2.t -> point:Vec2.t -> wake:bool -> unit
  val token : t -> int64
  val find : World.t -> int64 -> t option
  val equal : t -> t -> bool
end
```

SIM-06. Support body type, transform, velocity, force, impulse, torque, damping, gravity scale,
motion locks, bullet mode, awake state and enabled state. Document native behavior for each body
type. Box2D ignores velocity setters for static bodies. Kinematic bodies move at their set
velocity. A dynamic body needs positive mass to respond to gravity. Damping is finite and
nonnegative. Gravity scale is finite and can be negative. Preserve nonzero scalar controls after
conversion to single precision.

Changing body kind can remove contacts and recomputes mass without invalidating body or shape
handles. Disabling a body removes it from simulation without destroying it. Motion locks can
recompute mass properties. The bullet flag only affects continuous collision for dynamic bodies.

SIM-07. Make wake behavior explicit for forces, torque, and impulses. Distinguish local points from
world points. Torque and angular impulse act around the z-axis. Preserve native behavior for
unsupported operations only if the interface documents the behavior.

SIM-08. A manual transform change is not a native movement event. Applications must synchronize that
change separately. The binding must not synthesize undocumented native events.

SIM-09. Provide mass and inertia accessors. Use native mass recalculation rules when shapes
change. Expose explicit mass recalculation where necessary.

## Shapes

```ocaml
module Shape : sig
  type t
  type config
  val config : ?density:float -> ?material:Material.t ->
    ?filter:Filter.t -> ?sensor:bool ->
    ?contact_events:bool -> ?sensor_events:bool ->
    ?hit_events:bool -> unit -> config
  val create : Body.t -> config -> Geometry.t -> t
  val destroy : t -> unit
  val body : t -> Body.t
  val token : t -> int64
  val find : World.t -> int64 -> t option
  val equal : t -> t -> bool
end
```

SIM-10. Create shapes with native default definitions. Expose event enable flags explicitly. Default
these flags to the native values. Both shapes need sensor events enabled for sensor
notifications. Contact and hit events require an enabled flag on at least one applicable shape.

SIM-11. Support material, density and filter access and modification. Material edits do not destroy
contacts. Box2D reads the new coefficients when it updates contacts. A changed filter destroys
existing contacts. Contact creation and sensor overlaps update on the next step. Changing density
updates body mass immediately. Do not expose a deferred mass update through the density setter.

## Joints

SIM-12. Support distance, revolute, prismatic, weld, wheel and motor joints. Use distinct validated
configuration types for each kind. Hide the common native definition layout.

SIM-13. Use the 3.2 local-frame definitions. Expose collision permission, limits, motors and springs
where the joint type supports them. Provide typed access to joint-specific operations.

SIM-14. Validate both body handles, their common world and native joint constraints. Reject a joint
between a body and itself. Document reference frames and angle units.

Local joint frames are transforms in each body's coordinates, measured from its origin rather than
its center of mass. Angles use radians. Changing a frame does not move either body directly.  The
binding preserves native wake behavior. Call `Joint.wake_bodies` when a configuration change must
take effect on sleeping bodies.

For a distance joint, the local frame positions select the two anchor points. The rest length and
limit endpoints must be between `B2_LINEAR_SLOP` and `B2_HUGE` after conversion to single
precision. The binding rejects lengths that Box2D would clamp in its setters, so creation and
updates use the same range. Spring stiffness and damping and the motor's force limit must be
nonnegative. Limits and the motor have no effect while the spring is disabled, as in Box2D.

A revolute joint keeps the frame origins together and allows relative rotation. Its limits must be
ordered and within `±0.99 * B2_PI`. Its spring target must be within `±B2_PI`. The binding checks
these ranges in single precision on creation and update. It rejects angles that native creation
would clamp and does not wrap limit endpoints.

A prismatic joint permits travel along the x-axis of frame A. It locks the relative angle of the
frames. Translation is zero when the frame origins coincide. Limits and spring targets are signed
lengths in meters. The lower limit must not exceed the upper limit.

A weld joint keeps the two local frames together. Its linear and angular tuning are independent.
Zero hertz selects the native rigid constraint for that part of the weld. A wheel joint allows
travel along the x-axis of frame A and allows rotation. Its suspension spring tends toward zero
translation. Its limits control travel, and its motor controls rotation.

A motor joint has separate velocity and spring controls. The linear velocity target is the velocity
of anchor B relative to anchor A, expressed in world axes. The angular velocity target is relative
rotation rate in radians per second. The linear and angular springs drive the local frames to the
same position and angle. Unlike a weld, zero spring frequency disables that spring. A zero effort
limit disables its constraint in the solver. Force and torque limits, spring frequencies, and
damping ratios must be finite and nonnegative. Omitted settings retain the native defaults.

SIM-15. Copy Box2D's reports of awake joints that meet a force or torque threshold during a step.
The same joint can appear in consecutive steps. A threshold event does not destroy a joint. The
application decides when to destroy it.

Each threshold is disabled by default. The OCaml API uses `None` for Box2D's disabled value
`FLT_MAX`. An enabled threshold must be finite, nonnegative, and below `FLT_MAX` after conversion to
single precision. The binding rejects values that would round to the disabled value. A zero
threshold can report an awake joint even without load. Setting a threshold does not wake the
attached bodies.

## Batch operations

SIM-16. Provide a reusable transform read buffer. Accept a column of body tokens and write current
transforms in the same order. Repeated tokens produce repeated rows. Validate capacity and resolve
all tokens in the selected world before reading any transforms. Reject stale or foreign tokens
without changing the destination. If the native state is invalid, fail the world without publishing
partial output.

SIM-17. The first release does not require a generic transactional command buffer. A later batch
mutation API must specify validation, ordering and partial failure behavior before implementation.
