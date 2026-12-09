(** OCaml bindings for Box2D. *)

type version = { major : int; minor : int; revision : int }

type error_kind =
  | Incompatible_native_library
  | Native_creation_failed
  | Invalid_native_state
  | Failed_world
  | Token_exhausted
  | Step_sequence_exhausted

type error = { operation : string; kind : error_kind; message : string }

exception Error of error

val version : unit -> version
(** Return the version of the loaded Box2D library. Raise [Error] if the library
    reports a version other than 3.2.0 or uses double precision. This function
    does not create a world. Raise [Invalid_argument] if another native call is
    active. *)

module Vec2 : sig
  (** A two-dimensional vector. Coordinates stay in OCaml [float] precision
      until a native call. The constructors and operations reject nonfinite or
      out-of-range coordinates and results. *)

  type t

  val v : float -> float -> t

  val zero : t

  val x : t -> float

  val y : t -> float

  val add : t -> t -> t

  val sub : t -> t -> t

  val scale : float -> t -> t
  (** The factor must also be finite and fit in single precision. *)
end

module Transform : sig
  (** A position and a counterclockwise rotation in radians. *)

  type t

  val v : position:Vec2.t -> angle:float -> t
  (** The angle must be finite and fit in single precision. Wrap it from [-pi]
      (inclusive) to [pi] (exclusive). *)

  val identity : t

  val position : t -> Vec2.t

  val angle : t -> float

  val apply : t -> Vec2.t -> Vec2.t
  (** Rotate the point, then add the position. Raise [Invalid_argument] if a
      result coordinate exceeds the single-precision range. *)
end

module World : sig
  (** A simulation world belongs to the OCaml domain that creates it. Calls on
      another domain raise [Invalid_argument]. Calls also raise
      [Invalid_argument] if they need the native gate and it is busy. An
      abandoned open world leaks native resources. *)

  type t

  type config

  val max_workers : int
  (** Maximum count for the Box2D native scheduler. *)

  val config :
    ?gravity:Vec2.t ->
    ?workers:int ->
    ?sleep:bool ->
    ?continuous:bool ->
    unit ->
    config
  (** Defaults to one worker and the Box2D defaults for other settings. Set
      [workers] to a count from 1 through [max_workers]. Gravity is in meters
      per second squared. *)

  val create : config -> t
  (** Check the loaded Box2D library and open a world. Raise [Error] if creation
      fails. Close the world with [destroy] on the owner domain. *)

  val destroy : t -> unit
  (** Close the world and invalidate its body and shape handles. Repeating the
      call on the owner domain is safe. *)

  val with_world : config -> (t -> 'a) -> 'a
  (** Close the world before returning or passing on an exception from the
      function. Cleanup waits if another native call is active. The function
      itself runs without holding the gate. *)

  val token : t -> int64
  (** The positive binding identity of this world, even after destruction. It is
      not a native ID. *)

  val equal : t -> t -> bool
  (** Compare binding identities. Both handles must belong to the caller's
      domain. *)

  val step_sequence : t -> int64
  (** Count native advances, even if a later event capture failed. Starts at
      zero. The owner domain can read this diagnostic on a failed or closed
      world. *)

  val step : t -> dt:float -> substeps:int -> unit
  (** Advance the world once and capture movement, sensor, contact, and joint
      threshold events. Publish all families together after capture succeeds.
      Start with [dt = 1. /. 60.] seconds and [substeps = 4].

      Raise [Invalid_argument] if the world is closed, another native call is
      active, [substeps] is outside 1 through 64, or the positive duration or
      reciprocal substep rate does not fit in single precision. If event capture
      fails, the step still counts and the world must be destroyed. *)
end

module Body : sig
  (** A body belongs to a world. Use its handle only from that world's owner
      domain. *)

  type t

  type kind = Static | Kinematic | Dynamic

  type motion_locks = { linear_x : bool; linear_y : bool; angular_z : bool }
  (** Prevent translation along x or y, or rotation around z. *)

  type config

  val config :
    ?kind:kind ->
    ?position:Vec2.t ->
    ?angle:float ->
    ?linear_damping:float ->
    ?angular_damping:float ->
    ?gravity_scale:float ->
    ?motion_locks:motion_locks ->
    ?sleep:bool ->
    ?awake:bool ->
    ?enabled:bool ->
    ?bullet:bool ->
    unit ->
    config
  (** Start with a static body at the origin and angle zero by default. Position
      is in world coordinates. Angle is in radians and wraps as in
      [Transform.v]. Keep Box2D defaults for other omitted options. Damping must
      be finite and nonnegative. Gravity scale must be finite. Nonzero scalars
      must stay nonzero in single precision. *)

  val create : World.t -> config -> t
  (** Open a body with no shapes. A dynamic body does not respond to gravity
      until it has mass. *)

  val destroy : t -> unit
  (** Destroy this body and invalidate its shapes. Repeating the call on the
      owner domain is safe. *)

  val token : t -> int64

  val equal : t -> t -> bool

  val find : World.t -> int64 -> t option
  (** Look up a live body in an open world. Return [None] for a foreign or
      expired token. *)

  val kind : t -> kind

  val set_kind : t -> kind -> unit
  (** Change body kind and recalculate mass. Box2D can remove existing contacts.
      The body and its shapes keep their identities. *)

  val position : t -> Vec2.t

  val transform : t -> Transform.t

  val set_transform : t -> Transform.t -> unit
  (** Teleport the body. This does not generate a movement event. *)

  val linear_velocity : t -> Vec2.t

  val angular_velocity : t -> float

  val set_linear_velocity : t -> Vec2.t -> unit

  val set_angular_velocity : t -> float -> unit
  (** Box2D ignores both velocity setters on static bodies. Linear velocity is
      in meters per second. Angular velocity is in radians per second. *)

  val apply_force : t -> force:Vec2.t -> point:Vec2.t -> wake:bool -> unit

  val apply_linear_impulse :
    t -> impulse:Vec2.t -> point:Vec2.t -> wake:bool -> unit
  (** Apply a force or impulse at a world point. Box2D ignores it on static,
      kinematic, or disabled bodies. If the dynamic body sleeps and [wake] is
      false, Box2D also ignores it. *)

  val apply_torque : t -> torque:float -> wake:bool -> unit
  (** Apply torque around z until the next step clears it. The value is in
      newton meters. Uses the same awake and body-kind rules as [apply_force].
  *)

  val apply_angular_impulse : t -> impulse:float -> wake:bool -> unit
  (** Apply an impulse around z, in kilogram square meters per second. The same
      awake and body-kind rules as [apply_linear_impulse] apply. *)

  val linear_damping : t -> float

  val set_linear_damping : t -> float -> unit

  val angular_damping : t -> float

  val set_angular_damping : t -> float -> unit
  (** Damping setters take finite, nonnegative values in inverse seconds. *)

  val gravity_scale : t -> float

  val set_gravity_scale : t -> float -> unit
  (** Scale gravity for this body. A negative scale reverses its direction. *)

  val motion_locks : t -> motion_locks

  val set_motion_locks : t -> motion_locks -> unit
  (** Update motion locks and recalculate mass properties. A rotation lock sets
      inertia to zero. *)

  val is_awake : t -> bool

  val set_awake : t -> bool -> unit
  (** Affects the connected group of bodies. This has no effect on static or
      disabled bodies. *)

  val sleep_enabled : t -> bool

  val set_sleep_enabled : t -> bool -> unit
  (** Disabling sleep wakes a sleeping body. *)

  val is_enabled : t -> bool

  val set_enabled : t -> bool -> unit
  (** Add or remove this body from the simulation without destroying it or its
      shapes. *)

  val is_bullet : t -> bool

  val set_bullet : t -> bool -> unit
  (** Set the Box2D flag for fast dynamic bodies. This extends continuous
      collision detection to dynamic and kinematic bodies that are not also
      bullets. *)

  val mass : t -> float

  val rotational_inertia : t -> float

  val update_mass_from_shapes : t -> unit
end

module Geometry : sig
  type t

  val circle : center:Vec2.t -> radius:float -> t
  (** Use a body-local center and positive radius in meters. The radius must
      stay positive in single precision. *)

  val capsule : center1:Vec2.t -> center2:Vec2.t -> radius:float -> t
  (** The semicircle centers are body-local and must be more than 0.005 m apart
      after conversion to single precision. The radius must stay positive in
      single precision. *)

  val box : half_width:float -> half_height:float -> t
  (** An axis-aligned box centered at the body-local origin. Both half extents
      must be positive in single precision, and the area must be large enough
      for Box2D. *)

  val max_polygon_vertices : int
  (** The maximum vertex count in the pinned Box2D headers. *)

  val convex_polygon : Vec2.t array -> t
  (** Copy 3 through [max_polygon_vertices] body-local vertices in
      counterclockwise boundary order. The vertices must remain strictly convex
      in single precision. Attachment can reject a polygon if the native hull
      would merge or remove a vertex. *)

  val segment : point1:Vec2.t -> point2:Vec2.t -> t
  (** A two-sided segment with body-local endpoints more than 0.005 m apart in
      single precision. It can attach to any body type. It has no mass and does
      not collide with another segment. *)
end

module Material : sig
  (** The shape's surface coefficients. Density belongs to the shape
      configuration. *)

  type t

  val v : ?friction:float -> ?restitution:float -> unit -> t
  (** Both coefficients must be finite and nonnegative. Positive values must
      stay positive in single precision. Friction cannot exceed the square root
      of the largest single-precision float. Box2D usually uses coefficients
      from 0 through 1, but accepts larger values. *)

  val default : t
  (** Box2D's default friction (0.6 in single precision) and restitution (0). *)

  val friction : t -> float

  val restitution : t -> float
end

module Filter : sig
  (** Collision filtering for shapes. Category and mask bits use all 64 bits of
      [int64]. *)

  type t

  val v :
    ?category_bits:int64 -> ?mask_bits:int64 -> ?group_index:int32 -> unit -> t
  (** If two shapes have the same nonzero group index, it overrides their masks.
      A positive group permits the pair through the filter. A negative group
      blocks it. Other Box2D collision rules still apply. *)

  val default : t
  (** Category bit zero set, all mask bits set, and group index zero. *)

  val category_bits : t -> int64

  val mask_bits : t -> int64

  val group_index : t -> int32
end

module Shape : sig
  (** A shape belongs to a body. Closing the body or its world invalidates the
      shape. *)

  type t

  type config

  val config :
    ?density:float ->
    ?material:Material.t ->
    ?filter:Filter.t ->
    ?sensor:bool ->
    ?contact_events:bool ->
    ?sensor_events:bool ->
    ?hit_events:bool ->
    unit ->
    config
  (** Keep the Box2D defaults for omitted fields. Density must be finite and
      nonnegative. A positive density must stay positive in single precision.
      Both shapes need [sensor_events] for sensor notifications. Enable
      [contact_events] for begin and end events. Enable [hit_events] separately
      for impacts above the native speed threshold. *)

  val create : Body.t -> config -> Geometry.t -> t
  (** Attach a shape and update the body's mass. Reject invalid native geometry,
      bounds, or mass properties with [Invalid_argument], without attaching a
      shape. *)

  val destroy : t -> unit
  (** Remove this shape and update the body's mass. Repeating the call on the
      owner domain is safe. *)

  val token : t -> int64

  val equal : t -> t -> bool

  val find : World.t -> int64 -> t option
  (** Look up a live shape in an open world. Return [None] for a foreign or
      expired token. *)

  val body : t -> Body.t

  val density : t -> float
  (** Density in kilograms per square meter. *)

  val set_density : t -> float -> unit
  (** Update the density and recalculate body mass immediately. Refuse values
      that would give invalid mass properties. A segment still contributes no
      mass. The mass update can move the body's center of mass and change its
      velocity. *)

  val material : t -> Material.t

  val set_material : t -> Material.t -> unit
  (** Set the surface coefficients without removing contacts. Box2D reads the
      new coefficients when it updates contacts. *)

  val filter : t -> Filter.t

  val set_filter : t -> Filter.t -> unit
  (** Change the collision filter. A different filter destroys the existing
      contacts. Box2D creates contacts and updates sensor overlaps on the next
      step. The shape identity stays the same. *)
end

module Joint : sig
  (** A joint connects two bodies in the same world. Destroying either body or
      the world closes the joint. Use the joint on its owner domain. *)

  type t

  type joint = t

  val find : World.t -> int64 -> t option
  (** Return [None] if the token does not name a live joint in the open world.
  *)

  val token : t -> int64
  (** The binding identity, even after destruction. It is not a native ID. *)

  val equal : t -> t -> bool
  (** Compare binding identities on the owner domain. *)

  val destroy : t -> unit
  (** Close the joint without destroying its bodies. Repeating this call on the
      owner domain is safe. *)

  val bodies : t -> Body.t * Body.t
  (** The two attached bodies in A, B order. *)

  val local_frame_a : t -> Transform.t
  (** Frame measured from body A's origin, in body A's coordinates. The position
      is in meters and the angle is in radians. *)

  val local_frame_b : t -> Transform.t
  (** Frame measured from body B's origin, in body B's coordinates. *)

  val set_local_frame_a : t -> Transform.t -> unit

  val set_local_frame_b : t -> Transform.t -> unit

  val collide_connected : t -> bool

  val set_collide_connected : t -> bool -> unit
  (** Allow or prevent collisions between the attached bodies. Allowing
      collisions does not override shape filters. *)

  val wake_bodies : t -> unit
  (** Wake the attached bodies after a configuration change if needed. *)

  val force_threshold : t -> float option
  (** The force threshold in newtons, or [None] if disabled. *)

  val torque_threshold : t -> float option
  (** The torque threshold in newton-meters, or [None] if disabled. *)

  val set_force_threshold : t -> float option -> unit
  (** Set the force threshold in newtons. [None] disables it. A value must be
      nonnegative and strictly below the largest finite single-precision value
      after rounding. This operation does not wake the bodies. *)

  val set_torque_threshold : t -> float option -> unit
  (** Set the torque threshold in newton-meters. It has the same rules as
      [set_force_threshold]. *)

  module Distance : sig
    (** Constrain the distance between the positions of two local frames. The
        frame angles do not affect this joint. Without a spring the joint is
        rigid. Box2D ignores the limits and motor in that mode. *)

    type t

    type config

    type spring

    type limits

    type motor

    val spring :
      hertz:float ->
      damping_ratio:float ->
      ?force_range:float * float ->
      unit ->
      spring
    (** The frequency and damping ratio must be nonnegative. The optional range
        is the lower and upper spring force in newtons, in that order. By
        default it spans the native finite range. *)

    val limits : min_length:float -> max_length:float -> limits
    (** Lengths in meters, from 0.005 to 100,000 in single precision. The
        minimum must not exceed the maximum. *)

    val motor : speed:float -> max_force:float -> motor
    (** Target speed in meters per second and nonnegative force in newtons. *)

    val config :
      ?local_frame_a:Transform.t ->
      ?local_frame_b:Transform.t ->
      ?collide_connected:bool ->
      ?rest_length:float ->
      ?spring:spring ->
      ?limits:limits ->
      ?motor:motor ->
      unit ->
      config
    (** Omitted fields retain the Box2D defaults. The rest length has the same
        range as [limits]. *)

    val create : body_a:Body.t -> body_b:Body.t -> config -> t
    (** Connect two distinct live bodies in the same open world. *)

    val to_joint : t -> joint
    (** Use the same handle with the common joint operations. *)

    val of_joint : joint -> t option
    (** Return a typed handle if the live joint is a distance joint. *)

    val rest_length : t -> float

    val current_length : t -> float
    (** Distance between the two anchors in meters. *)

    val set_rest_length : t -> float -> unit
    (** Set the length in meters, with the same range as [limits]. *)

    val set_spring : t -> spring option -> unit
    (** Replace the spring settings, or disable the spring with [None]. *)

    val set_limits : t -> limits option -> unit
    (** Replace the limits, or disable them with [None]. *)

    val set_motor : t -> motor option -> unit
    (** Replace the motor settings, or disable it with [None]. *)

    val spring_settings : t -> (float * float * float * float) option
    (** Frequency, damping ratio, lower force, and upper force for an enabled
        spring. *)

    val length_limits : t -> (float * float) option
    (** Minimum and maximum length if the limit flag is enabled. *)

    val motor_settings : t -> (float * float) option
    (** Target speed and maximum force if the motor flag is enabled. *)
  end

  module Revolute : sig
    (** A hinge keeps the frame origins together and allows relative rotation.
        The angle is zero when the frame rotations agree. *)

    type t

    type config

    type spring

    type limits

    type motor

    val spring :
      hertz:float ->
      damping_ratio:float ->
      ?target_angle:float ->
      unit ->
      spring
    (** Nonnegative frequency and damping. The target is in radians in [-pi, pi]
        after conversion to single precision. The default is zero. *)

    val limits : lower_angle:float -> upper_angle:float -> limits
    (** Ordered angles in radians in [-0.99*pi, 0.99*pi] in single precision.
        The binding does not wrap or clamp the endpoints. *)

    val motor : speed:float -> max_torque:float -> motor
    (** Target speed in radians per second and nonnegative torque in
        newton-meters. *)

    val config :
      ?local_frame_a:Transform.t ->
      ?local_frame_b:Transform.t ->
      ?collide_connected:bool ->
      ?spring:spring ->
      ?limits:limits ->
      ?motor:motor ->
      unit ->
      config
    (** Omitted fields retain the native defaults. *)

    val create : body_a:Body.t -> body_b:Body.t -> config -> t
    (** Connect two distinct live bodies in the same open world. *)

    val to_joint : t -> joint

    val of_joint : joint -> t option
    (** Return a typed handle if the live joint is a revolute joint. *)

    val set_spring : t -> spring option -> unit
    (** Replace the settings or disable the spring with [None]. *)

    val set_limits : t -> limits option -> unit
    (** Replace the settings or disable the limits with [None]. *)

    val set_motor : t -> motor option -> unit
    (** Replace the settings or disable the motor with [None]. *)

    val spring_settings : t -> (float * float * float) option
    (** Frequency, damping ratio, and target angle of an enabled spring. *)

    val angle_limits : t -> (float * float) option
    (** Lower and upper angle if the limits are enabled. *)

    val motor_settings : t -> (float * float) option
    (** Target speed and maximum torque of an enabled motor. *)

    val current_angle : t -> float
    (** Relative rotation of the frames in radians. *)

    val current_speed : t -> float
    (** Relative angular speed in radians per second. *)

    val motor_torque : t -> float
    (** Current native motor torque in newton-meters. *)
  end

  module Prismatic : sig
    (** A slider allows motion along the x-axis of frame A. It locks the
        relative rotation of the frames. Translation is zero when the frame
        origins coincide. *)

    type t

    type config

    type spring

    type limits

    type motor

    val spring :
      hertz:float ->
      damping_ratio:float ->
      ?target_translation:float ->
      unit ->
      spring
    (** Nonnegative frequency and damping. The signed target is in meters. The
        default is zero. *)

    val limits : lower_translation:float -> upper_translation:float -> limits
    (** Ordered signed translations in meters. *)

    val motor : speed:float -> max_force:float -> motor
    (** Target speed in meters per second and nonnegative force in newtons. *)

    val config :
      ?local_frame_a:Transform.t ->
      ?local_frame_b:Transform.t ->
      ?collide_connected:bool ->
      ?spring:spring ->
      ?limits:limits ->
      ?motor:motor ->
      unit ->
      config
    (** Omitted fields retain the native defaults. *)

    val create : body_a:Body.t -> body_b:Body.t -> config -> t
    (** Connect two distinct live bodies in the same open world. *)

    val to_joint : t -> joint

    val of_joint : joint -> t option
    (** Return a typed handle if the live joint is a prismatic joint. *)

    val set_spring : t -> spring option -> unit
    (** Replace the settings or disable the spring with [None]. *)

    val set_limits : t -> limits option -> unit
    (** Replace the settings or disable the limits with [None]. *)

    val set_motor : t -> motor option -> unit
    (** Replace the settings or disable the motor with [None]. *)

    val spring_settings : t -> (float * float * float) option
    (** Frequency, damping ratio, and target translation of an enabled spring.
    *)

    val translation_limits : t -> (float * float) option
    (** Lower and upper translation if the limits are enabled. *)

    val motor_settings : t -> (float * float) option
    (** Target speed and maximum force of an enabled motor. *)

    val current_translation : t -> float
    (** Signed translation along the axis in meters. *)

    val current_speed : t -> float
    (** Current translation speed in meters per second. *)

    val motor_force : t -> float
    (** Current native motor force in newtons. *)
  end

  module Weld : sig
    (** A weld keeps two local frames together in both position and rotation.
        Linear and angular softness can be tuned separately. *)

    type t

    type config

    type tuning

    val tuning : hertz:float -> damping_ratio:float -> tuning
    (** Nonnegative frequency and damping ratio. Zero hertz selects the native
        rigid constraint for this part of the weld. *)

    val config :
      ?local_frame_a:Transform.t ->
      ?local_frame_b:Transform.t ->
      ?collide_connected:bool ->
      ?linear:tuning ->
      ?angular:tuning ->
      unit ->
      config
    (** Omitted fields retain the native defaults. *)

    val create : body_a:Body.t -> body_b:Body.t -> config -> t
    (** Connect two distinct live bodies in the same open world. *)

    val to_joint : t -> joint

    val of_joint : joint -> t option
    (** Return a typed handle if the live joint is a weld joint. *)

    val set_linear_tuning : t -> tuning -> unit

    val set_angular_tuning : t -> tuning -> unit

    val linear_settings : t -> float * float
    (** Frequency in hertz and damping ratio for translation. *)

    val angular_settings : t -> float * float
    (** Frequency in hertz and damping ratio for rotation. *)
  end

  module Wheel : sig
    (** A wheel slides along the x-axis of frame A and can rotate. Its spring
        and limits act along the axis. Its motor acts on rotation. *)

    type t

    type config

    type spring

    type limits

    type motor

    val spring : hertz:float -> damping_ratio:float -> spring
    (** Nonnegative frequency and damping. The spring tends toward zero
        translation between the frame origins. *)

    val limits : lower_translation:float -> upper_translation:float -> limits
    (** Ordered signed translations in meters. *)

    val motor : speed:float -> max_torque:float -> motor
    (** Target speed in radians per second and nonnegative torque in
        newton-meters. *)

    val config :
      ?local_frame_a:Transform.t ->
      ?local_frame_b:Transform.t ->
      ?collide_connected:bool ->
      ?spring:spring ->
      ?limits:limits ->
      ?motor:motor ->
      unit ->
      config
    (** Omitted fields retain the native defaults, including an enabled spring.
        Use [set_spring] with [None] to disable it. *)

    val create : body_a:Body.t -> body_b:Body.t -> config -> t
    (** Connect two distinct live bodies in the same open world. *)

    val to_joint : t -> joint

    val of_joint : joint -> t option
    (** Return a typed handle if the live joint is a wheel joint. *)

    val set_spring : t -> spring option -> unit
    (** Replace the settings or disable the spring with [None]. *)

    val set_limits : t -> limits option -> unit
    (** Replace the settings or disable the limits with [None]. *)

    val set_motor : t -> motor option -> unit
    (** Replace the settings or disable the motor with [None]. *)

    val spring_settings : t -> (float * float) option
    (** Frequency and damping ratio of an enabled spring. *)

    val translation_limits : t -> (float * float) option
    (** Lower and upper translation if the limits are enabled. *)

    val motor_settings : t -> (float * float) option
    (** Target speed and maximum torque of an enabled motor. *)

    val motor_torque : t -> float
    (** Current native motor torque in newton-meters. *)
  end

  module Motor : sig
    (** A motor joint can control both relative velocity and the alignment of
        two local frames. Velocity and spring controls have separate effort
        limits. *)

    type t

    type config

    type velocity

    type linear_spring

    type angular_spring

    val velocity :
      linear:Vec2.t ->
      angular:float ->
      max_force:float ->
      max_torque:float ->
      velocity
    (** Relative anchor velocity in world axes (meters per second) and relative
        angular speed (radians per second). The force and torque limits are
        nonnegative. Zero disables the corresponding velocity constraint. *)

    val linear_spring :
      hertz:float -> damping_ratio:float -> max_force:float -> linear_spring
    (** Nonnegative frequency, damping ratio, and maximum force in newtons. The
        spring tends to align the frame origins. A zero frequency or force limit
        disables its constraint. *)

    val angular_spring :
      hertz:float -> damping_ratio:float -> max_torque:float -> angular_spring
    (** Nonnegative frequency, damping ratio, and maximum torque in
        newton-meters. The spring tends to align the frame angles. A zero
        frequency or torque limit disables its constraint. *)

    val config :
      ?local_frame_a:Transform.t ->
      ?local_frame_b:Transform.t ->
      ?collide_connected:bool ->
      ?velocity:velocity ->
      ?linear_spring:linear_spring ->
      ?angular_spring:angular_spring ->
      unit ->
      config
    (** Omitted fields retain the native defaults. *)

    val create : body_a:Body.t -> body_b:Body.t -> config -> t
    (** Connect two distinct live bodies in the same open world. *)

    val to_joint : t -> joint

    val of_joint : joint -> t option
    (** Return a typed handle if the live joint is a motor joint. *)

    val set_velocity : t -> velocity -> unit
    (** Replace the velocity targets and their limits. Does not directly change
        either body's velocity. *)

    val set_linear_spring : t -> linear_spring -> unit

    val set_angular_spring : t -> angular_spring -> unit

    val velocity_settings : t -> Vec2.t * float * float * float
    (** Linear target, angular target, maximum force, and maximum torque. *)

    val linear_spring_settings : t -> float * float * float
    (** Frequency, damping ratio, and maximum spring force. *)

    val angular_spring_settings : t -> float * float * float
    (** Frequency, damping ratio, and maximum spring torque. *)
  end
end

type copy_result = Copied of int | Need_capacity of int

module Event : sig
  (** Each family keeps Box2D's order. Different families do not establish a
      common order. Read a world snapshot on its owner domain. Do not access a
      destination buffer or its columns during a copy, even from another domain
      or system thread. *)

  module Movement : sig
    (** Copied movement events from the last step. A manual transform change
        does not add a movement event. The tokens can name bodies that have
        since been destroyed. *)

    type token_column =
      (int64, Bigarray.int64_elt, Bigarray.c_layout) Bigarray.Array1.t

    type float_column =
      (float, Bigarray.float32_elt, Bigarray.c_layout) Bigarray.Array1.t

    type flag_column =
      (int32, Bigarray.int32_elt, Bigarray.c_layout) Bigarray.Array1.t

    type buffer

    type row = {
      body_token : int64;
      x : float;
      y : float;
      cosine : float;
      sine : float;
      fell_asleep : bool;
    }

    val create : capacity:int -> buffer
    (** Allocate native-endian columns. A new buffer has length zero and no
        metadata. *)

    val capacity : buffer -> int

    val length : buffer -> int

    val world_token : buffer -> int64 option

    val step_sequence : buffer -> int64 option

    val count : World.t -> int
    (** Count movement events for the last step. Return zero before the first
        step. *)

    val copy_into : World.t -> buffer -> copy_result
    (** Copy the complete snapshot in native order. If the buffer is too small,
        return [Need_capacity] without changing columns or metadata. A
        successful copy replaces the valid length and source metadata. The step
        sequence is absent before the first step. *)

    val bodies : buffer -> token_column
    (** The columns belong to the caller, not Box2D. Use only indices below
        [length]. The sleep flag uses 0 or 1. Do not access the buffer or its
        columns while a copy uses it. *)

    val x : buffer -> float_column

    val y : buffer -> float_column

    val cosine : buffer -> float_column

    val sine : buffer -> float_column

    val fell_asleep : buffer -> flag_column

    val rows : buffer -> row array
    (** Allocate one record per valid row. The result does not borrow the
        buffer. *)

    val read : World.t -> row array
    (** Allocate a copy of the current rows in native order. *)
  end

  type sensor_event = { sensor_token : int64; visitor_token : int64 }
  (** The overlapping shapes. An end event can name destroyed shapes in either
      field. *)

  module type Sensor_events = sig
    type buffer

    val create : capacity:int -> buffer
    (** Allocate caller-owned columns. The new buffer has no rows or metadata.
    *)

    val capacity : buffer -> int

    val length : buffer -> int

    val world_token : buffer -> int64 option

    val step_sequence : buffer -> int64 option

    val count : World.t -> int
    (** Count this event family in the last completed step. Return zero before
        the first step. *)

    val copy_into : World.t -> buffer -> copy_result
    (** Copy rows in native order. [Need_capacity] leaves the destination
        unchanged. Successful copies record the source world and, if one has
        completed, its step. *)

    val sensors : buffer -> Movement.token_column
    (** Sensor tokens. Only indices below [length] are valid. Do not access the
        buffer or its columns while a copy uses it. *)

    val visitors : buffer -> Movement.token_column
    (** Visitor tokens with the same length and access rules as [sensors]. *)

    val rows : buffer -> sensor_event array
    (** Allocate records for the valid rows without borrowing the buffer. *)

    val read : World.t -> sensor_event array
    (** Allocate a copy of the current rows in native order. *)
  end

  module Sensor_begin : Sensor_events
  (** Overlaps that began during the last completed step. *)

  module Sensor_end : Sensor_events
  (** Overlaps that ended during the last completed step, including destroyed
      shapes. *)

  type contact_event = { shape_a_token : int64; shape_b_token : int64 }
  (** The two shapes in native A and B order. Either token can name a shape that
      was destroyed before the step, or after capture. No contact ID is exposed.
  *)

  module type Contact_events = sig
    type buffer

    val create : capacity:int -> buffer
    (** Allocate caller-owned columns. A new buffer has zero valid rows and no
        metadata. *)

    val capacity : buffer -> int

    val length : buffer -> int

    val world_token : buffer -> int64 option

    val step_sequence : buffer -> int64 option

    val count : World.t -> int
    (** Count this family in the last completed step. Return zero before the
        first step. *)

    val copy_into : World.t -> buffer -> copy_result
    (** Copy in native order. [Need_capacity] leaves all rows and metadata
        unchanged. A successful copy records the world token and the step
        sequence if a step completed. *)

    val shapes_a : buffer -> Movement.token_column
    (** Shape A tokens. Use only indices below [length]. *)

    val shapes_b : buffer -> Movement.token_column
    (** Shape B tokens with the same access rules as [shapes_a]. *)

    val rows : buffer -> contact_event array
    (** Allocate records for the valid rows without borrowing the buffer. *)

    val read : World.t -> contact_event array
    (** Allocate a copy of the current rows in native order. *)
  end

  module Contact_begin : Contact_events
  (** Shapes that started touching. A begin event does not imply a hit. *)

  module Contact_end : Contact_events
  (** Shapes that stopped touching. A mutation or destruction can also end a
      contact. If a shape was destroyed, its original token remains in the event
      but [Shape.find] cannot resolve it. *)

  module Contact_hit : sig
    type buffer

    type row = {
      shape_a_token : int64;
      shape_b_token : int64;
      point_x : float;
      point_y : float;
      normal_x : float;
      normal_y : float;
      approach_speed : float;
    }
    (** An impact above Box2D's speed threshold. The point is in world
        coordinates. The normal points from shape A to shape B. The approach
        speed is positive, in meters per second. Box2D can report a hit from an
        impulse before the shapes touch. No contact ID is exposed. *)

    val create : capacity:int -> buffer
    (** Allocate caller-owned columns. A new buffer has zero valid rows and no
        metadata. *)

    val capacity : buffer -> int

    val length : buffer -> int

    val world_token : buffer -> int64 option

    val step_sequence : buffer -> int64 option

    val count : World.t -> int
    (** Count hits in the last completed step. Return zero before the first
        step. *)

    val copy_into : World.t -> buffer -> copy_result
    (** Copy in native order. [Need_capacity] leaves all rows and metadata
        unchanged. A successful copy records the world token and the step
        sequence if a step completed. *)

    val shapes_a : buffer -> Movement.token_column
    (** Shape A tokens. Use only indices below [length] in any column. *)

    val shapes_b : buffer -> Movement.token_column

    val point_x : buffer -> Movement.float_column

    val point_y : buffer -> Movement.float_column

    val normal_x : buffer -> Movement.float_column

    val normal_y : buffer -> Movement.float_column

    val approach_speed : buffer -> Movement.float_column

    val rows : buffer -> row array
    (** Allocate records for the valid rows without borrowing the buffer. *)

    val read : World.t -> row array
    (** Allocate a copy of the current rows in native order. *)
  end

  module Joint_threshold : sig
    (** Box2D reports awake joints that meet a force or torque threshold. It can
        report the same joint in consecutive steps. These events do not destroy
        joints or give the measured force or torque. *)

    type buffer

    type row = { joint_token : int64 }
    (** The joint token at capture time. It can name a joint that the caller has
        since destroyed. *)

    val create : capacity:int -> buffer
    (** Allocate a caller-owned buffer with no rows or metadata. *)

    val capacity : buffer -> int

    val length : buffer -> int

    val world_token : buffer -> int64 option

    val step_sequence : buffer -> int64 option

    val count : World.t -> int
    (** Count reports from the last completed step, or zero before stepping. *)

    val copy_into : World.t -> buffer -> copy_result
    (** Copy in native order. [Need_capacity] leaves rows and metadata
        unchanged. A successful copy records the source world and its last
        completed step, if any. *)

    val joints : buffer -> Movement.token_column
    (** Joint tokens. Use only indices below [length]. Do not access this column
        or the buffer during a copy. *)

    val rows : buffer -> row array
    (** Allocate records for the valid rows without borrowing the buffer. *)

    val read : World.t -> row array
    (** Allocate a copy of the current rows in native order. *)
  end
end

module Query : sig
  (** Search current world state on the owner domain. These calls do not advance
      time. Only C code runs inside the native query. *)

  type filter

  val filter : ?category_bits:int64 -> ?mask_bits:int64 -> unit -> filter
  (** The native query filter uses all 64 bits of both fields and has no group
      index. Omitted fields keep the native defaults. *)

  type hit = {
    shape_token : int64;
    point : Vec2.t;
    normal : Vec2.t;
    fraction : float;
  }
  (** The point and normal are in world coordinates. The fraction is in [0, 1]
      along the translation. The token identifies the shape when the query ran
      and can outlive that shape. *)

  type token_column =
    (int64, Bigarray.int64_elt, Bigarray.c_layout) Bigarray.Array1.t

  type float_column =
    (float, Bigarray.float32_elt, Bigarray.c_layout) Bigarray.Array1.t

  module Hits : sig
    type buffer

    val create : capacity:int -> buffer
    (** Allocate caller-owned columns with no rows or metadata. *)

    val capacity : buffer -> int

    val length : buffer -> int

    val world_token : buffer -> int64 option

    val step_sequence : buffer -> int64 option
    (** The last advance at the time of the query. [None] before filling the
        buffer or if the source world has not stepped. *)

    val shapes : buffer -> token_column
    (** Use only indices below [length] in any column. Do not access the buffer
        or its columns during a query that fills it. *)

    val point_x : buffer -> float_column

    val point_y : buffer -> float_column

    val normal_x : buffer -> float_column

    val normal_y : buffer -> float_column

    val fractions : buffer -> float_column

    val rows : buffer -> hit array
    (** Allocate records for the valid rows without borrowing the buffer. *)
  end

  module Overlaps : sig
    type buffer

    val create : capacity:int -> buffer
    (** Allocate caller-owned columns with no rows or metadata. *)

    val capacity : buffer -> int

    val length : buffer -> int

    val world_token : buffer -> int64 option

    val step_sequence : buffer -> int64 option

    val shapes : buffer -> token_column
    (** Candidate tokens. Use only indices below [length]. Do not access the
        buffer or its column during a query that fills it. *)

    val rows : buffer -> int64 array
    (** Allocate a copy of the valid tokens. *)
  end

  val cast_ray_closest :
    World.t ->
    ?filter:filter ->
    origin:Vec2.t ->
    translation:Vec2.t ->
    unit ->
    hit option
  (** Return the closest native hit. Box2D ignores fraction-zero hits, including
      initial overlap. Box2D decides ties. The translation is a displacement,
      not an endpoint. *)

  val cast_ray_into :
    World.t ->
    ?filter:filter ->
    origin:Vec2.t ->
    translation:Vec2.t ->
    Hits.buffer ->
    copy_result
  (** Collect all native hits and sort by fraction, then by shape token. An
      initial overlap can have zero fraction and normal. [Need_capacity] leaves
      the destination unchanged. Retry against the same unmodified world.
      Successful queries replace the rows and metadata. *)

  val overlap_aabb_into :
    World.t ->
    ?filter:filter ->
    lower:Vec2.t ->
    upper:Vec2.t ->
    Overlaps.buffer ->
    copy_result
  (** Find candidates for an axis-aligned box in world coordinates. These are
      not exact intersections. Sort candidates by shape token. Capacity and
      metadata follow the rules of [cast_ray_into]. *)

  val cast_shape_into :
    World.t ->
    ?filter:filter ->
    ?angle:float ->
    origin:Vec2.t ->
    translation:Vec2.t ->
    Geometry.t ->
    Hits.buffer ->
    copy_result
  (** Cast validated geometry from [origin]. Rotate it by [angle] in radians
      before the cast. It does not rotate as it moves. Sorting, capacity, and
      metadata follow the rules of [cast_ray_into]. *)
end

module Debug : sig
  (** Copy renderer-independent drawing geometry. Only C code runs inside
      Box2D's drawing callbacks. Text is not collected. *)

  type config

  val config :
    ?shapes:bool ->
    ?joints:bool ->
    ?bounds:bool ->
    ?contacts:bool ->
    ?centers_of_mass:bool ->
    unit ->
    config
  (** Draw shapes by default. Bounds, joints, contact markers, and
      center-of-mass geometry are optional. No camera bounds are applied. *)

  type color = int
  (** Native color encoded as [0xRRGGBB], with no alpha component. *)

  type primitive =
    | Line of { a : Vec2.t; b : Vec2.t; color : color }
    | Circle of { center : Vec2.t; radius : float; solid : bool; color : color }
    | Capsule of { a : Vec2.t; b : Vec2.t; radius : float; color : color }
    | Polygon of {
        vertices : Vec2.t list;
        radius : float;
        solid : bool;
        color : color;
      }
    | Point of { position : Vec2.t; size : float; color : color }
    | Transform of { position : Vec2.t; cosine : float; sine : float }
    | Bounds of { lower : Vec2.t; upper : Vec2.t; color : color }
        (** Positions and radii use world coordinates and meters. Polygon
            vertices retain the native counterclockwise order. Point size is the
            native marker size, not a physical radius. *)

  type snapshot
  (** Immutable and independent of the world. Read it on any domain, even after
      the source world changes or closes. *)

  type capture_result = Captured of snapshot | Need_capacity of int

  val capture : ?config:config -> capacity:int -> World.t -> capture_result
  (** Copy current geometry on the owner domain in native callback order.
      [capacity] is the maximum number of primitives to copy. A polygon counts
      as one primitive. If the limit is too small, [Need_capacity] reports the
      required count without returning partial data. Retry against the same
      unmodified world. Capture does not advance the simulation. *)

  val world_token : snapshot -> int64

  val step_sequence : snapshot -> int64 option
  (** The last advance at capture time, or [None] before stepping. *)

  val length : snapshot -> int

  val primitive : snapshot -> int -> primitive
  (** Read a previously copied primitive. Indices start at zero. *)
end

module Transform_buffer : sig
  (** Copied current body transforms, not movement events. A manual transform
      change is visible without stepping the world. *)

  type token_column =
    (int64, Bigarray.int64_elt, Bigarray.c_layout) Bigarray.Array1.t

  type float_column =
    (float, Bigarray.float32_elt, Bigarray.c_layout) Bigarray.Array1.t

  type t

  type row = {
    body_token : int64;
    x : float;
    y : float;
    cosine : float;
    sine : float;
  }

  val create : capacity:int -> t
  (** Allocate caller-owned columns. A new buffer has zero valid rows and no
      metadata. *)

  val capacity : t -> int

  val length : t -> int

  val world_token : t -> int64 option

  val step_sequence : t -> int64 option
  (** The last advance at the time of the read. [None] before the first read or
      if the source world has not stepped. *)

  val read_into : World.t -> tokens:token_column -> t -> copy_result
  (** Read one row per input token, in order, including repeats. The caller must
      own the world. [Need_capacity] returns the input length even if a token is
      invalid. Otherwise reject tokens that do not name live bodies in this
      world. Reject input that overlaps any destination column.

      An unsuccessful read leaves all rows and metadata unchanged. A successful
      read records the world token and current step sequence, even if the input
      is empty. Do not access the destination or modify [tokens] during the
      call, including from another domain or system thread. *)

  val bodies : t -> token_column
  (** Body tokens for this read. Use only indices below [length] in any column.
      The data remains readable after stepping or closing the world. *)

  val x : t -> float_column

  val y : t -> float_column

  val cosine : t -> float_column

  val sine : t -> float_column

  val rows : t -> row array
  (** Allocate records for the valid rows without borrowing the buffer. *)

  val read : World.t -> tokens:token_column -> row array
  (** Read the same rows as [read_into] and return them as records. *)
end
