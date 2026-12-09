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

let error operation kind message = raise (Error { operation; kind; message })

let invalid operation message = invalid_arg (operation ^ ": " ^ message)

let busy operation = invalid operation "another native call is active"

let wrong_domain operation = invalid operation "world belongs to another domain"

type runtime_info = int * int * int * bool

external runtime_info : unit -> runtime_info = "ocaml_box2d_runtime_info"

let incompatible operation (major, minor, revision, _) =
  let message =
    if (major, minor, revision) <> (3, 2, 0) then
      Printf.sprintf "Loaded Box2D %d.%d.%d, but 3.2.0 is required." major minor
        revision
    else "Loaded double-precision Box2D, but single precision is required."
  in
  error operation Incompatible_native_library message

let version () =
  let ((major, minor, revision, double_precision) as info) = runtime_info () in
  if (major, minor, revision) <> (3, 2, 0) || double_precision then
    incompatible "Box2d.version" info;
  { major; minor; revision }

let max_single = Int32.float_of_bits 0x7f7fffffl

let check_single operation name x =
  if (not (Float.is_finite x)) || Float.abs x > max_single then
    invalid operation (name ^ " must be finite and fit in single precision")

module Vec2 = struct
  type t = { x : float; y : float }

  let make operation x y =
    check_single operation "x" x;
    check_single operation "y" y;
    { x; y }

  let v x y = make "Vec2.v" x y

  let zero = { x = 0.; y = 0. }

  let x v = v.x

  let y v = v.y

  let add a b = make "Vec2.add" (a.x +. b.x) (a.y +. b.y)

  let sub a b = make "Vec2.sub" (a.x -. b.x) (a.y -. b.y)

  let scale factor v =
    check_single "Vec2.scale" "factor" factor;
    make "Vec2.scale" (factor *. v.x) (factor *. v.y)
end

module Transform = struct
  type t = { position : Vec2.t; angle : float }

  let normalize_angle operation angle =
    check_single operation "angle" angle;
    let pi = Float.pi in
    let tau = 2. *. pi in
    let angle = mod_float angle tau in
    if angle < -.pi then angle +. tau
    else if angle >= pi then angle -. tau
    else angle

  let v ~position ~angle =
    { position; angle = normalize_angle "Transform.v" angle }

  let identity = { position = Vec2.zero; angle = 0. }

  let position t = t.position

  let angle t = t.angle

  let apply t p =
    let c = cos t.angle and s = sin t.angle in
    let x = Vec2.x p and y = Vec2.y p in
    Vec2.make "Transform.apply"
      (Vec2.x t.position +. ((c *. x) -. (s *. y)))
      (Vec2.y t.position +. ((s *. x) +. (c *. y)))
end

(* Tokens are never reused, even if native creation fails. Future resource
   types can reserve tokens from the same process-wide sequence. *)
let last_token = Atomic.make 0L

let rec reserve_token operation =
  let prev = Atomic.get last_token in
  if prev = Int64.max_int then
    error operation Token_exhausted "No more resource tokens are available.";
  let next = Int64.succ prev in
  if Atomic.compare_and_set last_token prev next then next
  else reserve_token operation

let domain_id () = (Domain.self () :> int)

module World = struct
  type native

  type t = { native : native; owner : int; token : int64 }

  (* Field order is part of the private C interface in world_stubs.c. *)
  type config = {
    gravity : (float * float) option;
    workers : int;
    sleep : bool option;
    continuous : bool option;
  }

  type create_result =
    | Created
    | Create_busy
    | Create_failed
    | Incompatible_library of runtime_info
  [@@warning "-37"]

  (* Immediate constructor order and the payload tag match world_control.h. *)
  type 'a call_result =
    | Ok
    | Busy
    | Wrong_domain
    | Closed
    | Failed
    | Invalid_id
    | Invalid_substeps
    | Invalid_dt
    | Closed_body
    | Closed_shape
    | Missing
    | Resource_creation_failed
    | Registry_allocation_failed
    | Invalid_geometry
    | Invalid_density_mass
    | Step_sequence_limit
    | Snapshot_allocation_failed
    | Invalid_movement_snapshot
    | Invalid_movement_buffer
    | Invalid_sensor_snapshot
    | Invalid_sensor_buffer
    | Retained_shape_collision
    | Invalid_contact_snapshot
    | Invalid_contact_buffer
    | Invalid_transform_buffer
    | Overlapping_transform_buffers
    | Transform_allocation_failed
    | Closed_joint
    | Same_joint_body
    | Invalid_joint_frame
    | Wrong_joint_kind
    | Invalid_joint_snapshot
    | Invalid_joint_buffer
    | Invalid_query_cast
    | Invalid_query_bounds
    | Invalid_query_buffer
    | Invalid_query_result
    | Query_allocation_failed
    | Invalid_debug_capacity
    | Invalid_debug_geometry
    | Debug_allocation_failed
    | Value of 'a
  [@@warning "-37"]

  external native_max_workers : unit -> int = "ocaml_box2d_world_max_workers"

  external allocate : int -> native = "ocaml_box2d_world_alloc"

  external open_native : native -> config -> create_result
    = "ocaml_box2d_world_open"

  external destroy_native : native -> int -> unit call_result
    = "ocaml_box2d_world_destroy"

  external cleanup : native -> int -> unit call_result
    = "ocaml_box2d_world_cleanup"

  external step_sequence_native : native -> int -> int64 call_result
    = "ocaml_box2d_world_step_sequence"

  external step_native : native -> int -> float -> int -> unit call_result
    = "ocaml_box2d_world_step"

  let max_workers = native_max_workers ()

  let config ?gravity ?(workers = 1) ?sleep ?continuous () =
    if workers < 1 || workers > max_workers then
      invalid "World.config"
        (Printf.sprintf "workers must be between 1 and %d" max_workers);
    let gravity = Option.map (fun v -> (Vec2.x v, Vec2.y v)) gravity in
    { gravity; workers; sleep; continuous }

  let prepare () =
    let owner = domain_id () in
    let token = reserve_token "World.create" in
    let native = allocate owner in
    { native; owner; token }

  let open_world world config =
    let operation = "World.create" in
    match open_native world.native config with
    | Created -> ()
    | Create_busy -> busy operation
    | Create_failed ->
        error operation Native_creation_failed "Box2D returned a null world."
    | Incompatible_library info -> incompatible operation info

  let unexpected operation =
    error operation Invalid_native_state "Unexpected native result."

  let check_result operation = function
    | Ok -> ()
    | Busy -> busy operation
    | Wrong_domain -> wrong_domain operation
    | Closed -> invalid operation "world is closed"
    | Failed ->
        error operation Failed_world
          "The world failed. Destroy it to release its resources."
    | Invalid_id ->
        error operation Invalid_native_state
          "A native identity no longer matches the world's registry."
    | Invalid_substeps -> invalid operation "substeps must be between 1 and 64"
    | Invalid_dt ->
        invalid operation
          "dt must be positive, and dt and the reciprocal substep duration \
           must fit in single precision"
    | Closed_body -> invalid operation "body is closed"
    | Closed_shape -> invalid operation "shape is closed"
    | Resource_creation_failed ->
        error operation Native_creation_failed "Box2D returned a null resource."
    | Registry_allocation_failed | Snapshot_allocation_failed
    | Transform_allocation_failed | Query_allocation_failed
    | Debug_allocation_failed ->
        raise Out_of_memory
    | Invalid_geometry ->
        invalid operation
          "geometry, bounds, or mass properties are not valid for Box2D"
    | Invalid_density_mass ->
        invalid operation
          "density would make the shape or body mass properties invalid"
    | Step_sequence_limit ->
        error operation Step_sequence_exhausted
          "No more step sequence numbers are available."
    | Invalid_movement_snapshot ->
        error operation Invalid_native_state
          "Could not resolve a valid movement snapshot."
    | Invalid_movement_buffer ->
        invalid operation "invalid movement buffer columns or capacity"
    | Invalid_sensor_snapshot ->
        error operation Invalid_native_state
          "Could not resolve a valid sensor snapshot."
    | Invalid_sensor_buffer ->
        invalid operation "invalid sensor buffer columns or capacity"
    | Retained_shape_collision ->
        error operation Invalid_native_state "Box2D reused a retained shape ID."
    | Invalid_contact_snapshot ->
        error operation Invalid_native_state
          "Could not resolve a valid contact snapshot."
    | Invalid_contact_buffer ->
        invalid operation "invalid contact buffer columns or capacity"
    | Invalid_transform_buffer ->
        invalid operation "invalid transform buffer or input token column"
    | Overlapping_transform_buffers ->
        invalid operation "the input token column overlaps the destination"
    | Closed_joint -> invalid operation "joint is closed"
    | Same_joint_body -> invalid operation "the joint needs two distinct bodies"
    | Invalid_joint_frame ->
        invalid operation "the local joint frame is invalid"
    | Wrong_joint_kind -> invalid operation "the joint has a different kind"
    | Invalid_joint_snapshot ->
        error operation Invalid_native_state
          "Could not resolve a valid joint event snapshot."
    | Invalid_joint_buffer ->
        invalid operation "invalid joint event buffer columns or capacity"
    | Invalid_query_cast ->
        invalid operation
          "cast origin, translation, or swept bounds exceed the \
           single-precision range"
    | Invalid_query_bounds ->
        invalid operation
          "query bounds must be ordered with finite single-precision extents"
    | Invalid_query_buffer ->
        invalid operation "invalid query buffer columns or capacity"
    | Invalid_query_result ->
        error operation Invalid_native_state
          "Could not resolve a valid result from the native query."
    | Invalid_debug_capacity ->
        invalid operation "capacity is outside the supported range"
    | Invalid_debug_geometry ->
        error operation Invalid_native_state
          "Box2D returned invalid debug geometry."
    | Missing | Value _ -> unexpected operation

  let result_value operation = function
    | Value value -> value
    | status ->
        check_result operation status;
        unexpected operation

  let find_result operation make = function
    | Ok -> Some (make ())
    | Missing -> None
    | status ->
        check_result operation status;
        unexpected operation

  let create config =
    let world = prepare () in
    open_world world config;
    world

  let destroy world =
    check_result "World.destroy" (destroy_native world.native (domain_id ()))

  let with_world config f =
    let world = prepare () in
    Fun.protect
      ~finally:(fun () ->
        check_result "World.with_world" (cleanup world.native (domain_id ())))
      (fun () ->
        open_world world config;
        f world)

  let check_owner operation world =
    if domain_id () <> world.owner then wrong_domain operation

  let token world =
    check_owner "World.token" world;
    world.token

  let equal a b =
    check_owner "World.equal" a;
    check_owner "World.equal" b;
    Int64.equal a.token b.token

  let step_sequence world =
    result_value "World.step_sequence"
      (step_sequence_native world.native (domain_id ()))

  let step world ~dt ~substeps =
    check_result "World.step"
      (step_native world.native (domain_id ()) dt substeps)
end

let vec_pair v = (Vec2.x v, Vec2.y v)

let single x = Int32.float_of_bits (Int32.bits_of_float x)

let nonnegative_single operation name x =
  check_single operation name x;
  let rounded = single x in
  if x < 0. || (x > 0. && rounded = 0.) then
    invalid operation
      (name ^ " must be nonnegative and must not round to zero when positive");
  rounded

let signed_single operation name x =
  check_single operation name x;
  let rounded = single x in
  if x <> 0. && rounded = 0. then
    invalid operation (name ^ " must not round to zero when nonzero");
  rounded

module Body = struct
  type t = { world : World.t; token : int64 }

  type kind = Static | Kinematic | Dynamic

  type motion_locks = { linear_x : bool; linear_y : bool; angular_z : bool }

  (* Field and constructor order match body_stubs.c. *)
  type config = {
    kind : kind;
    position : float * float;
    angle : float;
    linear_damping : float option;
    angular_damping : float option;
    gravity_scale : float option;
    motion_locks : motion_locks option;
    sleep : bool option;
    awake : bool option;
    enabled : bool option;
    bullet : bool option;
  }

  type scalar_query =
    | Angular_velocity
    | Mass
    | Inertia
    | Linear_damping
    | Angular_damping
    | Gravity_scale

  type scalar_setting =
    | Set_angular_velocity
    | Set_linear_damping
    | Set_angular_damping
    | Set_gravity_scale

  type flag = Awake | Sleep_enabled | Enabled | Bullet

  external create_native :
    World.native -> int -> int64 -> config -> unit World.call_result
    = "ocaml_box2d_body_create"

  external destroy_native :
    World.native -> int -> int64 -> unit World.call_result
    = "ocaml_box2d_body_destroy"

  external find_native : World.native -> int -> int64 -> unit World.call_result
    = "ocaml_box2d_body_find"

  external kind_native : World.native -> int -> int64 -> kind World.call_result
    = "ocaml_box2d_body_kind"

  external set_kind_native :
    World.native -> int -> int64 -> kind -> unit World.call_result
    = "ocaml_box2d_body_set_kind"

  external vector_native :
    World.native -> int -> int64 -> bool -> (float * float) World.call_result
    = "ocaml_box2d_body_vector"

  external transform_native :
    World.native -> int -> int64 -> (float * float * float) World.call_result
    = "ocaml_box2d_body_transform"

  external scalar_native :
    World.native -> int -> int64 -> scalar_query -> float World.call_result
    = "ocaml_box2d_body_scalar"

  external set_transform_native :
    World.native ->
    int ->
    int64 ->
    float * float * float ->
    unit World.call_result = "ocaml_box2d_body_set_transform"

  external set_linear_velocity_native :
    World.native -> int -> int64 -> float * float -> unit World.call_result
    = "ocaml_box2d_body_set_linear_velocity"

  external set_scalar_native :
    World.native ->
    int ->
    int64 ->
    scalar_setting ->
    float ->
    unit World.call_result = "ocaml_box2d_body_set_scalar"

  external flag_native :
    World.native -> int -> int64 -> flag -> bool World.call_result
    = "ocaml_box2d_body_flag"

  external set_flag_native :
    World.native -> int -> int64 -> flag -> bool -> unit World.call_result
    = "ocaml_box2d_body_set_flag"

  external motion_locks_native :
    World.native -> int -> int64 -> motion_locks World.call_result
    = "ocaml_box2d_body_motion_locks"

  external set_motion_locks_native :
    World.native -> int -> int64 -> motion_locks -> unit World.call_result
    = "ocaml_box2d_body_set_motion_locks"

  external apply_native :
    World.native ->
    int ->
    int64 ->
    bool ->
    float * float * float * float * bool ->
    unit World.call_result = "ocaml_box2d_body_apply"

  external apply_angular_native :
    World.native ->
    int ->
    int64 ->
    bool ->
    float * bool ->
    unit World.call_result = "ocaml_box2d_body_apply_angular"

  external update_mass_native :
    World.native -> int -> int64 -> unit World.call_result
    = "ocaml_box2d_body_update_mass"

  let config ?(kind = Static) ?(position = Vec2.zero) ?(angle = 0.)
      ?linear_damping ?angular_damping ?gravity_scale ?motion_locks ?sleep
      ?awake ?enabled ?bullet () =
    let operation = "Body.config" in
    {
      kind;
      position = vec_pair position;
      angle = Transform.normalize_angle operation angle;
      linear_damping =
        Option.map
          (nonnegative_single operation "linear damping")
          linear_damping;
      angular_damping =
        Option.map
          (nonnegative_single operation "angular damping")
          angular_damping;
      gravity_scale =
        Option.map (signed_single operation "gravity scale") gravity_scale;
      motion_locks;
      sleep;
      awake;
      enabled;
      bullet;
    }

  let call f body = f body.world.native (domain_id ()) body.token

  let create world config =
    let operation = "Body.create" in
    let body = { world; token = reserve_token operation } in
    World.check_result operation (call create_native body config);
    body

  let destroy body =
    World.check_result "Body.destroy" (call destroy_native body)

  let find (world : World.t) token =
    World.find_result "Body.find"
      (fun () -> { world; token })
      (find_native world.native (domain_id ()) token)

  let token body =
    World.check_owner "Body.token" body.world;
    body.token

  let equal a b =
    World.check_owner "Body.equal" a.world;
    World.check_owner "Body.equal" b.world;
    Int64.equal a.token b.token

  let kind body = World.result_value "Body.kind" (call kind_native body)

  let set_kind body kind =
    World.check_result "Body.set_kind" (call set_kind_native body kind)

  let vector operation velocity body =
    let x, y =
      World.result_value operation (call vector_native body velocity)
    in
    Vec2.make operation x y

  let position body = vector "Body.position" false body

  let linear_velocity body = vector "Body.linear_velocity" true body

  let transform body =
    let x, y, angle =
      World.result_value "Body.transform" (call transform_native body)
    in
    Transform.v ~position:(Vec2.make "Body.transform" x y) ~angle

  let scalar operation query body =
    World.result_value operation (call scalar_native body query)

  let angular_velocity body =
    scalar "Body.angular_velocity" Angular_velocity body

  let mass body = scalar "Body.mass" Mass body

  let rotational_inertia body = scalar "Body.rotational_inertia" Inertia body

  let linear_damping body = scalar "Body.linear_damping" Linear_damping body

  let angular_damping body = scalar "Body.angular_damping" Angular_damping body

  let gravity_scale body = scalar "Body.gravity_scale" Gravity_scale body

  let flag operation field body =
    World.result_value operation (call flag_native body field)

  let set_flag operation field body enabled =
    World.check_result operation (call set_flag_native body field enabled)

  let is_awake body = flag "Body.is_awake" Awake body

  let set_awake body awake = set_flag "Body.set_awake" Awake body awake

  let sleep_enabled body = flag "Body.sleep_enabled" Sleep_enabled body

  let set_sleep_enabled body enabled =
    set_flag "Body.set_sleep_enabled" Sleep_enabled body enabled

  let is_enabled body = flag "Body.is_enabled" Enabled body

  let set_enabled body enabled =
    set_flag "Body.set_enabled" Enabled body enabled

  let is_bullet body = flag "Body.is_bullet" Bullet body

  let set_bullet body bullet = set_flag "Body.set_bullet" Bullet body bullet

  let motion_locks body =
    World.result_value "Body.motion_locks" (call motion_locks_native body)

  let set_motion_locks body locks =
    World.check_result "Body.set_motion_locks"
      (call set_motion_locks_native body locks)

  let set_transform body transform =
    let x, y = vec_pair (Transform.position transform) in
    World.check_result "Body.set_transform"
      (call set_transform_native body (x, y, Transform.angle transform))

  let set_linear_velocity body velocity =
    World.check_result "Body.set_linear_velocity"
      (call set_linear_velocity_native body (vec_pair velocity))

  let set_scalar operation name validate field body x =
    let x = validate operation name x in
    World.check_result operation (call set_scalar_native body field x)

  let set_angular_velocity body velocity =
    set_scalar "Body.set_angular_velocity" "angular velocity" signed_single
      Set_angular_velocity body velocity

  let set_linear_damping body damping =
    set_scalar "Body.set_linear_damping" "linear damping" nonnegative_single
      Set_linear_damping body damping

  let set_angular_damping body damping =
    set_scalar "Body.set_angular_damping" "angular damping" nonnegative_single
      Set_angular_damping body damping

  let set_gravity_scale body scale =
    set_scalar "Body.set_gravity_scale" "gravity scale" signed_single
      Set_gravity_scale body scale

  let apply operation body ~vector ~point ~wake ~impulse =
    let x, y = vec_pair vector in
    let px, py = vec_pair point in
    World.check_result operation
      (call apply_native body impulse (x, y, px, py, wake))

  let apply_force body ~force ~point ~wake =
    apply "Body.apply_force" body ~vector:force ~point ~wake ~impulse:false

  let apply_linear_impulse body ~impulse ~point ~wake =
    apply "Body.apply_linear_impulse" body ~vector:impulse ~point ~wake
      ~impulse:true

  let apply_angular operation name body ~value ~wake ~impulse =
    let value = signed_single operation name value in
    World.check_result operation
      (call apply_angular_native body impulse (value, wake))

  let apply_torque body ~torque ~wake =
    apply_angular "Body.apply_torque" "torque" body ~value:torque ~wake
      ~impulse:false

  let apply_angular_impulse body ~impulse ~wake =
    apply_angular "Body.apply_angular_impulse" "angular impulse" body
      ~value:impulse ~wake ~impulse:true

  let update_mass_from_shapes body =
    World.check_result "Body.update_mass_from_shapes"
      (call update_mass_native body)
end

module Geometry = struct
  type point = float * float

  (* The tags and payloads match the private C interface in shape_geometry.c. *)
  type t =
    | Circle of (point * float)
    | Capsule of (point * point * float)
    | Box of (float * float)
    | Polygon of point array
    | Segment of (point * point)

  external polygon_limit : unit -> int = "ocaml_box2d_max_polygon_vertices"

  let max_polygon_vertices = polygon_limit ()

  let point v = (single (Vec2.x v), single (Vec2.y v))

  let round operation name x =
    check_single operation name x;
    single x

  let positive operation name x =
    let x = round operation name x in
    if x <= 0. then
      invalid operation (name ^ " must stay positive in single precision");
    x

  let circle ~center ~radius =
    Circle (point center, positive "Geometry.circle" "radius" radius)

  let endpoints operation a b =
    let ((ax, ay) as a) = point a and ((bx, by) as b) = point b in
    let round x = round operation "endpoint distance" x in
    let dx = round (bx -. ax) and dy = round (by -. ay) in
    let length_squared = round (round (dx *. dx) +. round (dy *. dy)) in
    let slop = single 0.005 in
    if length_squared <= single (slop *. slop) then
      invalid operation
        "endpoints must be more than 0.005 m apart in single precision";
    (a, b)

  let capsule ~center1 ~center2 ~radius =
    let operation = "Geometry.capsule" in
    let a, b = endpoints operation center1 center2 in
    Capsule (a, b, positive operation "radius" radius)

  let box ~half_width ~half_height =
    let operation = "Geometry.box" in
    let width = positive operation "half width" half_width in
    let height = positive operation "half height" half_height in
    let area = round operation "box area" (4. *. width *. height) in
    if area <= Int32.float_of_bits 0x34000000l then
      invalid operation "box area is too small for Box2D";
    Box (width, height)

  let convex_polygon vertices =
    let operation = "Geometry.convex_polygon" in
    let count = Array.length vertices in
    if count < 3 || count > max_polygon_vertices then
      invalid operation
        (Printf.sprintf "expected 3 to %d vertices" max_polygon_vertices);
    let points = Array.map point vertices in
    (* Test every other point, not only the next turn. This rejects crossings
       even if all consecutive turns have the same sign. *)
    for i = 0 to count - 1 do
      let j = (i + 1) mod count in
      let ax, ay = points.(i) and bx, by = points.(j) in
      let dx = bx -. ax and dy = by -. ay in
      for k = 0 to count - 1 do
        if k <> i && k <> j then
          let px, py = points.(k) in
          if (dx *. (py -. ay)) -. (dy *. (px -. ax)) <= 0. then
            invalid operation
              "vertices must form a strictly convex counterclockwise boundary"
      done
    done;
    Polygon points

  let segment ~point1 ~point2 =
    let a, b = endpoints "Geometry.segment" point1 point2 in
    Segment (a, b)
end

module Material = struct
  (* Keep this tuple in sync with the surface fields in shape_stubs.c. *)
  type t = float * float

  let friction_limit = sqrt max_single

  let v ?(friction = 0.6) ?(restitution = 0.) () =
    let operation = "Material.v" in
    let rounded_friction = nonnegative_single operation "friction" friction in
    if friction > friction_limit || rounded_friction > friction_limit then
      invalid operation "friction is too large for Box2D's coefficient mixing";
    let restitution = nonnegative_single operation "restitution" restitution in
    (rounded_friction, restitution)

  let default = v ()

  let friction (friction, _) = friction

  let restitution (_, restitution) = restitution
end

module Filter = struct
  (* Keep this tuple in sync with the filter fields in shape_stubs.c. *)
  type t = int64 * int64 * int32

  let v ?(category_bits = 1L) ?(mask_bits = -1L) ?(group_index = 0l) () =
    (category_bits, mask_bits, group_index)

  let default = v ()

  let category_bits (bits, _, _) = bits

  let mask_bits (_, bits, _) = bits

  let group_index (_, _, index) = index
end

module Shape = struct
  type t = { world : World.t; token : int64 }

  type config = {
    density : float option;
    sensor : bool option;
    contact_events : bool option;
    sensor_events : bool option;
    hit_events : bool option;
    material : Material.t option;
    filter : Filter.t option;
  }

  external create_native :
    World.native ->
    int ->
    int64 ->
    int64 ->
    config * Geometry.t ->
    unit World.call_result = "ocaml_box2d_shape_create"

  external destroy_native :
    World.native -> int -> int64 -> unit World.call_result
    = "ocaml_box2d_shape_destroy"

  external find_native : World.native -> int -> int64 -> unit World.call_result
    = "ocaml_box2d_shape_find"

  external body_native : World.native -> int -> int64 -> int64 World.call_result
    = "ocaml_box2d_shape_body"

  external density_native :
    World.native -> int -> int64 -> float World.call_result
    = "ocaml_box2d_shape_density"

  external set_density_native :
    World.native -> int -> int64 -> float -> unit World.call_result
    = "ocaml_box2d_shape_set_density"

  external material_native :
    World.native -> int -> int64 -> Material.t World.call_result
    = "ocaml_box2d_shape_material"

  external set_material_native :
    World.native -> int -> int64 -> Material.t -> unit World.call_result
    = "ocaml_box2d_shape_set_material"

  external filter_native :
    World.native -> int -> int64 -> Filter.t World.call_result
    = "ocaml_box2d_shape_filter"

  external set_filter_native :
    World.native -> int -> int64 -> Filter.t -> unit World.call_result
    = "ocaml_box2d_shape_set_filter"

  let config ?density ?material ?filter ?sensor ?contact_events ?sensor_events
      ?hit_events () =
    let density =
      Option.map (nonnegative_single "Shape.config" "density") density
    in
    {
      density;
      sensor;
      contact_events;
      sensor_events;
      hit_events;
      material;
      filter;
    }

  let call f shape = f shape.world.native (domain_id ()) shape.token

  let create (body : Body.t) config geometry =
    let operation = "Shape.create" in
    let shape = { world = body.world; token = reserve_token operation } in
    World.check_result operation
      (create_native body.world.native (domain_id ()) body.token shape.token
         (config, geometry));
    shape

  let destroy shape =
    World.check_result "Shape.destroy" (call destroy_native shape)

  let find (world : World.t) token =
    World.find_result "Shape.find"
      (fun () -> { world; token })
      (find_native world.native (domain_id ()) token)

  let token shape =
    World.check_owner "Shape.token" shape.world;
    shape.token

  let equal a b =
    World.check_owner "Shape.equal" a.world;
    World.check_owner "Shape.equal" b.world;
    Int64.equal a.token b.token

  let body shape : Body.t =
    let token = World.result_value "Shape.body" (call body_native shape) in
    { world = shape.world; token }

  let density shape =
    World.result_value "Shape.density" (call density_native shape)

  let set_density shape density =
    let operation = "Shape.set_density" in
    let density = nonnegative_single operation "density" density in
    World.check_result operation (call set_density_native shape density)

  let material shape =
    World.result_value "Shape.material" (call material_native shape)

  let set_material shape material =
    World.check_result "Shape.set_material"
      (call set_material_native shape material)

  let filter shape =
    World.result_value "Shape.filter" (call filter_native shape)

  let set_filter shape filter =
    World.check_result "Shape.set_filter" (call set_filter_native shape filter)
end

module Joint = struct
  type t = { world : World.t; token : int64 }

  type joint = t

  (* Constructor order matches joint_control.h. *)
  type joint_kind =
    | Distance_kind
    | Revolute_kind
    | Prismatic_kind
    | Weld_kind
    | Wheel_kind
    | Motor_kind

  type frame = float * float * float

  (* Field order matches joint_stubs.c. *)
  type common_config = {
    frame_a : frame option;
    frame_b : frame option;
    collide_connected : bool option;
  }

  let frame_data transform =
    let p = Transform.position transform in
    (Vec2.x p, Vec2.y p, Transform.angle transform)

  let common_config frame_a frame_b collide_connected =
    {
      frame_a = Option.map frame_data frame_a;
      frame_b = Option.map frame_data frame_b;
      collide_connected;
    }

  let tuning_values operation ~hertz ~damping_ratio =
    let hertz = nonnegative_single operation "hertz" hertz in
    let damping = nonnegative_single operation "damping_ratio" damping_ratio in
    (hertz, damping)

  external find_native : World.native -> int -> int64 -> unit World.call_result
    = "ocaml_box2d_joint_find"

  external destroy_native :
    World.native -> int -> int64 -> unit World.call_result
    = "ocaml_box2d_joint_destroy"

  external is_kind_native :
    World.native -> int -> int64 -> joint_kind -> bool World.call_result
    = "ocaml_box2d_joint_is_kind"

  external bodies_native :
    World.native -> int -> int64 -> (int64 * int64) World.call_result
    = "ocaml_box2d_joint_bodies"

  external local_frame_native :
    World.native -> int -> int64 -> bool -> frame World.call_result
    = "ocaml_box2d_joint_local_frame"

  external set_local_frame_native :
    World.native -> int -> int64 -> bool -> frame -> unit World.call_result
    = "ocaml_box2d_joint_set_local_frame"

  external collide_native :
    World.native -> int -> int64 -> bool World.call_result
    = "ocaml_box2d_joint_collide"

  external set_collide_native :
    World.native -> int -> int64 -> bool -> unit World.call_result
    = "ocaml_box2d_joint_set_collide"

  external wake_bodies_native :
    World.native -> int -> int64 -> unit World.call_result
    = "ocaml_box2d_joint_wake_bodies"

  external threshold_native :
    World.native -> int -> int64 -> bool -> float World.call_result
    = "ocaml_box2d_joint_threshold"

  external set_threshold_native :
    World.native -> int -> int64 -> bool -> float -> unit World.call_result
    = "ocaml_box2d_joint_set_threshold"

  let call f joint = f joint.world.native (domain_id ()) joint.token

  let create_with operation native ~(body_a : Body.t) ~(body_b : Body.t) config
      =
    let world = body_a.world in
    World.check_owner operation world;
    World.check_owner operation body_b.world;
    if world.token <> body_b.world.token then
      invalid operation "both bodies must belong to the same world";
    let joint = { world; token = reserve_token operation } in
    World.check_result operation
      (call native joint (body_a.token, body_b.token) config);
    joint

  let of_kind operation kind joint =
    if World.result_value operation (call is_kind_native joint kind) then
      Some joint
    else None

  let find (world : World.t) token =
    World.find_result "Joint.find"
      (fun () -> { world; token })
      (find_native world.native (domain_id ()) token)

  let destroy joint =
    World.check_result "Joint.destroy" (call destroy_native joint)

  let token joint =
    World.check_owner "Joint.token" joint.world;
    joint.token

  let equal a b =
    World.check_owner "Joint.equal" a.world;
    World.check_owner "Joint.equal" b.world;
    Int64.equal a.token b.token

  let bodies joint =
    let a, b = World.result_value "Joint.bodies" (call bodies_native joint) in
    let body token : Body.t = { world = joint.world; token } in
    (body a, body b)

  let local_frame operation second joint =
    let x, y, angle =
      World.result_value operation (call local_frame_native joint second)
    in
    Transform.v ~position:(Vec2.make operation x y) ~angle

  let local_frame_a = local_frame "Joint.local_frame_a" false

  let local_frame_b = local_frame "Joint.local_frame_b" true

  let set_local_frame operation second joint frame =
    World.check_result operation
      (call set_local_frame_native joint second (frame_data frame))

  let set_local_frame_a = set_local_frame "Joint.set_local_frame_a" false

  let set_local_frame_b = set_local_frame "Joint.set_local_frame_b" true

  let collide_connected joint =
    World.result_value "Joint.collide_connected" (call collide_native joint)

  let set_collide_connected joint collide =
    World.check_result "Joint.set_collide_connected"
      (call set_collide_native joint collide)

  let wake_bodies joint =
    World.check_result "Joint.wake_bodies" (call wake_bodies_native joint)

  let threshold operation torque joint =
    let value =
      World.result_value operation (call threshold_native joint torque)
    in
    if value = max_single then None else Some value

  let force_threshold = threshold "Joint.force_threshold" false

  let torque_threshold = threshold "Joint.torque_threshold" true

  let set_threshold operation torque joint limit =
    let value =
      match limit with
      | None -> max_single
      | Some value ->
          let rounded = nonnegative_single operation "threshold" value in
          if rounded = max_single then
            invalid operation
              "threshold rounds to the disabled value; use None to disable it";
          rounded
    in
    World.check_result operation (call set_threshold_native joint torque value)

  let set_force_threshold = set_threshold "Joint.set_force_threshold" false

  let set_torque_threshold = set_threshold "Joint.set_torque_threshold" true

  module Distance = struct
    type t = joint

    type spring = float * float * float * float

    type limits = float * float

    type motor = float * float

    type config = {
      common : common_config;
      rest_length : float option;
      spring : spring option;
      limits : limits option;
      motor : motor option;
    }

    (* Constructor order matches joint_stubs.c. *)
    type feature =
      | Spring of spring option
      | Limits of limits option
      | Motor of motor option

    type feature_query = Spring_settings | Length_limits | Motor_settings

    external create_native :
      World.native ->
      int ->
      int64 ->
      int64 * int64 ->
      config ->
      unit World.call_result = "ocaml_box2d_distance_create"

    external length_native :
      World.native -> int -> int64 -> bool -> float World.call_result
      = "ocaml_box2d_distance_length"

    external set_length_native :
      World.native -> int -> int64 -> float -> unit World.call_result
      = "ocaml_box2d_distance_set_length"

    external set_feature_native :
      World.native -> int -> int64 -> feature -> unit World.call_result
      = "ocaml_box2d_distance_set_feature"

    external feature_native :
      World.native ->
      int ->
      int64 ->
      feature_query ->
      float array option World.call_result = "ocaml_box2d_distance_feature"

    let length operation name x =
      check_single operation name x;
      let x = single x in
      (* B2_LINEAR_SLOP and B2_HUGE at the binding's fixed SI scale. *)
      if x < single 0.005 || x > 100_000. then
        invalid operation
          (name ^ " must be between 0.005 and 100000 meters in single precision");
      x

    let spring ~hertz ~damping_ratio ?(force_range = (-.max_single, max_single))
        () =
      let operation = "Joint.Distance.spring" in
      let hertz, damping_ratio =
        tuning_values operation ~hertz ~damping_ratio
      in
      let lower, upper = force_range in
      let low = signed_single operation "lower spring force" lower in
      let high = signed_single operation "upper spring force" upper in
      if lower > upper then
        invalid operation
          "the lower spring force must not exceed the upper force";
      (hertz, damping_ratio, low, high)

    let limits ~min_length ~max_length =
      let operation = "Joint.Distance.limits" in
      let low = length operation "min_length" min_length in
      let high = length operation "max_length" max_length in
      if min_length > max_length then
        invalid operation "min_length must not exceed max_length";
      (low, high)

    let motor ~speed ~max_force =
      let operation = "Joint.Distance.motor" in
      let speed = signed_single operation "speed" speed in
      let max_force = nonnegative_single operation "max_force" max_force in
      (speed, max_force)

    let config ?local_frame_a ?local_frame_b ?collide_connected ?rest_length
        ?spring ?limits ?motor () =
      let common =
        common_config local_frame_a local_frame_b collide_connected
      in
      let rest_length =
        Option.map (length "Joint.Distance.config" "rest_length") rest_length
      in
      { common; rest_length; spring; limits; motor }

    let create = create_with "Joint.Distance.create" create_native

    let to_joint joint = joint

    let of_joint = of_kind "Joint.Distance.of_joint" Distance_kind

    let rest_length joint =
      World.result_value "Joint.Distance.rest_length"
        (call length_native joint false)

    let current_length joint =
      World.result_value "Joint.Distance.current_length"
        (call length_native joint true)

    let set_rest_length joint meters =
      let operation = "Joint.Distance.set_rest_length" in
      let meters = length operation "rest_length" meters in
      World.check_result operation (call set_length_native joint meters)

    let set_spring joint spring =
      World.check_result "Joint.Distance.set_spring"
        (call set_feature_native joint (Spring spring))

    let set_limits joint limits =
      World.check_result "Joint.Distance.set_limits"
        (call set_feature_native joint (Limits limits))

    let set_motor joint motor =
      World.check_result "Joint.Distance.set_motor"
        (call set_feature_native joint (Motor motor))

    let settings operation query unpack joint =
      Option.map unpack
        (World.result_value operation (call feature_native joint query))

    let spring_settings =
      settings "Joint.Distance.spring_settings" Spring_settings (fun f ->
          (f.(0), f.(1), f.(2), f.(3)))

    let length_limits =
      settings "Joint.Distance.length_limits" Length_limits (fun f ->
          (f.(0), f.(1)))

    let motor_settings =
      settings "Joint.Distance.motor_settings" Motor_settings (fun f ->
          (f.(0), f.(1)))
  end

  module Axis_joint (Axis : sig
    type spring

    val name : string

    val kind : joint_kind

    val decode_spring : float array -> spring
  end) =
  struct
    type t = joint

    type spring = Axis.spring

    type limits = float * float

    type motor = float * float

    (* Field and constructor order match axis_joint_stubs.c. *)
    type config = {
      common : common_config;
      spring : spring option;
      limits : limits option;
      motor : motor option;
    }

    type feature =
      | Spring of spring option
      | Limits of limits option
      | Motor of motor option

    type feature_query = Spring_settings | Limit_settings | Motor_settings

    type measurement = Position | Speed | Effort

    external create_native :
      World.native ->
      int ->
      int64 ->
      int64 * int64 ->
      joint_kind * config ->
      unit World.call_result = "ocaml_box2d_axis_joint_create"

    external set_feature_native :
      World.native ->
      int ->
      int64 ->
      joint_kind ->
      feature ->
      unit World.call_result = "ocaml_box2d_axis_joint_set_feature"

    external feature_native :
      World.native ->
      int ->
      int64 ->
      joint_kind ->
      feature_query ->
      float array option World.call_result = "ocaml_box2d_axis_joint_feature"

    external measure_native :
      World.native ->
      int ->
      int64 ->
      joint_kind ->
      measurement ->
      float World.call_result = "ocaml_box2d_axis_joint_measure"

    let config ?local_frame_a ?local_frame_b ?collide_connected ?spring ?limits
        ?motor () =
      let common =
        common_config local_frame_a local_frame_b collide_connected
      in
      { common; spring; limits; motor }

    let create =
      create_with (Axis.name ^ ".create")
        (fun native owner token bodies config ->
          create_native native owner token bodies (Axis.kind, config))

    let to_joint joint = joint

    let of_joint = of_kind (Axis.name ^ ".of_joint") Axis.kind

    let spring_tuning = tuning_values (Axis.name ^ ".spring")

    let travel_range ~lower_translation ~upper_translation =
      let operation = Axis.name ^ ".limits" in
      let lower =
        signed_single operation "lower_translation" lower_translation
      in
      let upper =
        signed_single operation "upper_translation" upper_translation
      in
      if lower_translation > upper_translation then
        invalid operation "lower_translation must not exceed upper_translation";
      (lower, upper)

    let motor_values ~speed ~name ~effort =
      let operation = Axis.name ^ ".motor" in
      let speed = signed_single operation "speed" speed in
      let effort = nonnegative_single operation name effort in
      (speed, effort)

    let set operation wrap joint setting =
      World.check_result operation
        (call set_feature_native joint Axis.kind (wrap setting))

    let set_spring = set (Axis.name ^ ".set_spring") (fun v -> Spring v)

    let set_limits = set (Axis.name ^ ".set_limits") (fun v -> Limits v)

    let set_motor = set (Axis.name ^ ".set_motor") (fun v -> Motor v)

    let settings operation query unpack joint =
      Option.map unpack
        (World.result_value operation
           (call feature_native joint Axis.kind query))

    let spring_settings =
      settings
        (Axis.name ^ ".spring_settings")
        Spring_settings Axis.decode_spring

    let motor_settings =
      settings (Axis.name ^ ".motor_settings") Motor_settings (fun f ->
          (f.(0), f.(1)))

    let limit_settings operation =
      settings operation Limit_settings (fun f -> (f.(0), f.(1)))

    let measure operation query joint =
      World.result_value operation (call measure_native joint Axis.kind query)

    let current_speed = measure (Axis.name ^ ".current_speed") Speed
  end

  module Target_spring = struct
    type spring = float * float * float

    let decode_spring f = (f.(0), f.(1), f.(2))
  end

  module Revolute = struct
    include Axis_joint (struct
      include Target_spring

      let name = "Joint.Revolute"

      let kind = Revolute_kind
    end)

    let native_pi = single Float.pi

    (* Match the single-precision product in the tagged limit setters. *)
    let angle_limit = single (single 0.99 *. native_pi)

    let checked_angle operation name ~bound ~range value =
      let rounded = signed_single operation name value in
      if Float.abs rounded > bound then
        invalid operation (name ^ " must be in " ^ range ^ " radians");
      rounded

    let spring ~hertz ~damping_ratio ?(target_angle = 0.) () =
      let target =
        checked_angle "Joint.Revolute.spring" "target_angle" ~bound:native_pi
          ~range:"[-pi, pi]" target_angle
      in
      let hertz, damping = spring_tuning ~hertz ~damping_ratio in
      (hertz, damping, target)

    let limits ~lower_angle ~upper_angle =
      let operation = "Joint.Revolute.limits" in
      let angle name =
        checked_angle operation name ~bound:angle_limit
          ~range:"[-0.99*pi, 0.99*pi]"
      in
      let lower = angle "lower_angle" lower_angle in
      let upper = angle "upper_angle" upper_angle in
      if lower_angle > upper_angle then
        invalid operation "lower_angle must not exceed upper_angle";
      (lower, upper)

    let motor ~speed ~max_torque =
      motor_values ~speed ~name:"max_torque" ~effort:max_torque

    let angle_limits = limit_settings "Joint.Revolute.angle_limits"

    let current_angle = measure "Joint.Revolute.current_angle" Position

    let motor_torque = measure "Joint.Revolute.motor_torque" Effort
  end

  module Prismatic = struct
    include Axis_joint (struct
      include Target_spring

      let name = "Joint.Prismatic"

      let kind = Prismatic_kind
    end)

    let spring ~hertz ~damping_ratio ?(target_translation = 0.) () =
      let target =
        signed_single "Joint.Prismatic.spring" "target_translation"
          target_translation
      in
      let hertz, damping = spring_tuning ~hertz ~damping_ratio in
      (hertz, damping, target)

    let limits = travel_range

    let motor ~speed ~max_force =
      motor_values ~speed ~name:"max_force" ~effort:max_force

    let translation_limits = limit_settings "Joint.Prismatic.translation_limits"

    let current_translation =
      measure "Joint.Prismatic.current_translation" Position

    let motor_force = measure "Joint.Prismatic.motor_force" Effort
  end

  module Wheel = struct
    include Axis_joint (struct
      type spring = float * float

      let decode_spring f = (f.(0), f.(1))

      let name = "Joint.Wheel"

      let kind = Wheel_kind
    end)

    let spring = spring_tuning

    let limits = travel_range

    let motor ~speed ~max_torque =
      motor_values ~speed ~name:"max_torque" ~effort:max_torque

    let translation_limits = limit_settings "Joint.Wheel.translation_limits"

    let motor_torque = measure "Joint.Wheel.motor_torque" Effort
  end

  module Weld = struct
    type t = joint

    type tuning = float * float

    (* Field order matches pose_joint_stubs.c. *)
    type config = {
      common : common_config;
      linear : tuning option;
      angular : tuning option;
    }

    external create_native :
      World.native ->
      int ->
      int64 ->
      int64 * int64 ->
      config ->
      unit World.call_result = "ocaml_box2d_weld_create"

    external set_tuning_native :
      World.native -> int -> int64 -> bool -> tuning -> unit World.call_result
      = "ocaml_box2d_weld_set_tuning"

    external tuning_native :
      World.native -> int -> int64 -> bool -> float array World.call_result
      = "ocaml_box2d_weld_tuning"

    let tuning = tuning_values "Joint.Weld.tuning"

    let config ?local_frame_a ?local_frame_b ?collide_connected ?linear ?angular
        () =
      let common =
        common_config local_frame_a local_frame_b collide_connected
      in
      { common; linear; angular }

    let create = create_with "Joint.Weld.create" create_native

    let to_joint joint = joint

    let of_joint = of_kind "Joint.Weld.of_joint" Weld_kind

    let set_tuning operation angular joint tuning =
      World.check_result operation (call set_tuning_native joint angular tuning)

    let set_linear_tuning = set_tuning "Joint.Weld.set_linear_tuning" false

    let set_angular_tuning = set_tuning "Joint.Weld.set_angular_tuning" true

    let settings operation angular joint =
      let values =
        World.result_value operation (call tuning_native joint angular)
      in
      (values.(0), values.(1))

    let linear_settings = settings "Joint.Weld.linear_settings" false

    let angular_settings = settings "Joint.Weld.angular_settings" true
  end

  module Motor = struct
    type t = joint

    type velocity = float * float * float * float * float

    type linear_spring = float * float * float

    type angular_spring = float * float * float

    (* Field order matches pose_joint_stubs.c. *)
    type config = {
      common : common_config;
      velocity : velocity option;
      linear_spring : linear_spring option;
      angular_spring : angular_spring option;
    }

    external create_native :
      World.native ->
      int ->
      int64 ->
      int64 * int64 ->
      config ->
      unit World.call_result = "ocaml_box2d_motor_create"

    external set_velocity_native :
      World.native -> int -> int64 -> velocity -> unit World.call_result
      = "ocaml_box2d_motor_set_velocity"

    external velocity_native :
      World.native -> int -> int64 -> float array World.call_result
      = "ocaml_box2d_motor_velocity"

    external set_spring_native :
      World.native ->
      int ->
      int64 ->
      bool ->
      float * float * float ->
      unit World.call_result = "ocaml_box2d_motor_set_spring"

    external spring_native :
      World.native -> int -> int64 -> bool -> float array World.call_result
      = "ocaml_box2d_motor_spring"

    let velocity ~linear ~angular ~max_force ~max_torque =
      let operation = "Joint.Motor.velocity" in
      let x = signed_single operation "linear x" (Vec2.x linear) in
      let y = signed_single operation "linear y" (Vec2.y linear) in
      let angular = signed_single operation "angular" angular in
      let force = nonnegative_single operation "max_force" max_force in
      let torque = nonnegative_single operation "max_torque" max_torque in
      (x, y, angular, force, torque)

    let spring_values operation name ~hertz ~damping_ratio effort =
      let hertz, damping = tuning_values operation ~hertz ~damping_ratio in
      let effort = nonnegative_single operation name effort in
      (hertz, damping, effort)

    let linear_spring ~hertz ~damping_ratio ~max_force =
      spring_values "Joint.Motor.linear_spring" "max_force" ~hertz
        ~damping_ratio max_force

    let angular_spring ~hertz ~damping_ratio ~max_torque =
      spring_values "Joint.Motor.angular_spring" "max_torque" ~hertz
        ~damping_ratio max_torque

    let config ?local_frame_a ?local_frame_b ?collide_connected ?velocity
        ?linear_spring ?angular_spring () =
      let common =
        common_config local_frame_a local_frame_b collide_connected
      in
      { common; velocity; linear_spring; angular_spring }

    let create = create_with "Joint.Motor.create" create_native

    let to_joint joint = joint

    let of_joint = of_kind "Joint.Motor.of_joint" Motor_kind

    let set_velocity joint target =
      World.check_result "Joint.Motor.set_velocity"
        (call set_velocity_native joint target)

    let velocity_settings joint =
      let operation = "Joint.Motor.velocity_settings" in
      let values = World.result_value operation (call velocity_native joint) in
      ( Vec2.make operation values.(0) values.(1),
        values.(2),
        values.(3),
        values.(4) )

    let set_spring operation angular joint spring =
      World.check_result operation (call set_spring_native joint angular spring)

    let set_linear_spring = set_spring "Joint.Motor.set_linear_spring" false

    let set_angular_spring = set_spring "Joint.Motor.set_angular_spring" true

    let spring_settings operation angular joint =
      let values =
        World.result_value operation (call spring_native joint angular)
      in
      (values.(0), values.(1), values.(2))

    let linear_spring_settings =
      spring_settings "Joint.Motor.linear_spring_settings" false

    let angular_spring_settings =
      spring_settings "Joint.Motor.angular_spring_settings" true
  end
end

type copy_result = Copied of int | Need_capacity of int

module Bulk_columns = struct
  open Bigarray

  let check_capacity operation row_bytes capacity =
    if capacity < 0 || capacity > max_int / row_bytes then
      invalid operation "capacity is outside the supported range"

  let create_metadata () =
    let metadata = Array1.create int64 c_layout 3 in
    Array1.fill metadata 0L;
    metadata

  let optional_metadata metadata column =
    let v = metadata.{column} in
    if v = 0L then None else Some v
end

module Event = struct
  open Bigarray
  open Bulk_columns

  let read_rows create count copy_into rows world =
    let rec attempt capacity =
      let buffer = create ~capacity in
      match copy_into world buffer with
      | Copied _ -> rows buffer
      | Need_capacity needed -> attempt needed
    in
    attempt (count world)

  module Movement = struct
    type token_column = (int64, int64_elt, c_layout) Array1.t

    type float_column = (float, float32_elt, c_layout) Array1.t

    type flag_column = (int32, int32_elt, c_layout) Array1.t

    (* Field order matches movement_stubs.c. Metadata is private, writable
       storage so a copy updates rows and metadata under the same gate. *)
    type buffer = {
      capacity : int;
      bodies : token_column;
      x : float_column;
      y : float_column;
      cosine : float_column;
      sine : float_column;
      fell_asleep : flag_column;
      metadata : token_column;
    }

    type row = {
      body_token : int64;
      x : float;
      y : float;
      cosine : float;
      sine : float;
      fell_asleep : bool;
    }

    external count_native : World.native -> int -> int World.call_result
      = "ocaml_box2d_movement_count"

    external copy_native :
      World.native -> int -> int64 -> buffer -> copy_result World.call_result
      = "ocaml_box2d_movement_copy"

    let create ~capacity =
      check_capacity "Event.Movement.create" (8 + (4 * 4) + 4) capacity;
      {
        capacity;
        bodies = Array1.create int64 c_layout capacity;
        x = Array1.create float32 c_layout capacity;
        y = Array1.create float32 c_layout capacity;
        cosine = Array1.create float32 c_layout capacity;
        sine = Array1.create float32 c_layout capacity;
        fell_asleep = Array1.create int32 c_layout capacity;
        metadata = create_metadata ();
      }

    let capacity buffer = buffer.capacity

    let length buffer = Int64.to_int buffer.metadata.{0}

    let world_token buffer = optional_metadata buffer.metadata 1

    let step_sequence buffer = optional_metadata buffer.metadata 2

    let bodies buffer = buffer.bodies

    let x (buffer : buffer) = buffer.x

    let y (buffer : buffer) = buffer.y

    let cosine (buffer : buffer) = buffer.cosine

    let sine (buffer : buffer) = buffer.sine

    let fell_asleep (buffer : buffer) = buffer.fell_asleep

    let count (world : World.t) =
      World.result_value "Event.Movement.count"
        (count_native world.native (domain_id ()))

    let copy_into (world : World.t) buffer =
      World.result_value "Event.Movement.copy_into"
        (copy_native world.native (domain_id ()) world.token buffer)

    let rows buffer =
      Array.init (length buffer) (fun i ->
          {
            body_token = buffer.bodies.{i};
            x = buffer.x.{i};
            y = buffer.y.{i};
            cosine = buffer.cosine.{i};
            sine = buffer.sine.{i};
            fell_asleep = buffer.fell_asleep.{i} <> 0l;
          })

    let read = read_rows create count copy_into rows
  end

  type sensor_event = { sensor_token : int64; visitor_token : int64 }

  module type Sensor_events = sig
    type buffer

    val create : capacity:int -> buffer

    val capacity : buffer -> int

    val length : buffer -> int

    val world_token : buffer -> int64 option

    val step_sequence : buffer -> int64 option

    val count : World.t -> int

    val copy_into : World.t -> buffer -> copy_result

    val sensors : buffer -> Movement.token_column

    val visitors : buffer -> Movement.token_column

    val rows : buffer -> sensor_event array

    val read : World.t -> sensor_event array
  end

  module Sensor_family (Family : sig
    val name : string

    val ending : bool
  end) : Sensor_events = struct
    (* Field order matches sensor_stubs.c. *)
    type buffer = {
      capacity : int;
      sensors : Movement.token_column;
      visitors : Movement.token_column;
      metadata : Movement.token_column;
    }

    external count_native : World.native -> int -> bool -> int World.call_result
      = "ocaml_box2d_sensor_count"

    external copy_native :
      World.native ->
      int ->
      int64 ->
      bool ->
      buffer ->
      copy_result World.call_result = "ocaml_box2d_sensor_copy"

    let create_operation = Family.name ^ ".create"

    let count_operation = Family.name ^ ".count"

    let copy_operation = Family.name ^ ".copy_into"

    let create ~capacity =
      check_capacity create_operation 16 capacity;
      {
        capacity;
        sensors = Array1.create int64 c_layout capacity;
        visitors = Array1.create int64 c_layout capacity;
        metadata = create_metadata ();
      }

    let capacity buffer = buffer.capacity

    let length buffer = Int64.to_int buffer.metadata.{0}

    let world_token buffer = optional_metadata buffer.metadata 1

    let step_sequence buffer = optional_metadata buffer.metadata 2

    let sensors buffer = buffer.sensors

    let visitors buffer = buffer.visitors

    let count (world : World.t) =
      World.result_value count_operation
        (count_native world.native (domain_id ()) Family.ending)

    let copy_into (world : World.t) buffer =
      World.result_value copy_operation
        (copy_native world.native (domain_id ()) world.token Family.ending
           buffer)

    let rows buffer =
      Array.init (length buffer) (fun i ->
          {
            sensor_token = buffer.sensors.{i};
            visitor_token = buffer.visitors.{i};
          })

    let read = read_rows create count copy_into rows
  end

  module Sensor_begin = Sensor_family (struct
    let name = "Event.Sensor_begin"

    let ending = false
  end)

  module Sensor_end = Sensor_family (struct
    let name = "Event.Sensor_end"

    let ending = true
  end)

  type contact_event = { shape_a_token : int64; shape_b_token : int64 }

  module type Contact_events = sig
    type buffer

    val create : capacity:int -> buffer

    val capacity : buffer -> int

    val length : buffer -> int

    val world_token : buffer -> int64 option

    val step_sequence : buffer -> int64 option

    val count : World.t -> int

    val copy_into : World.t -> buffer -> copy_result

    val shapes_a : buffer -> Movement.token_column

    val shapes_b : buffer -> Movement.token_column

    val rows : buffer -> contact_event array

    val read : World.t -> contact_event array
  end

  (* Constructor order matches contact_stubs.c. *)
  type contact_family = Begin | End | Hit

  external contact_count_native :
    World.native -> int -> contact_family -> int World.call_result
    = "ocaml_box2d_contact_count"

  let contact_count operation family (world : World.t) =
    World.result_value operation
      (contact_count_native world.native (domain_id ()) family)

  module Contact_family (Family : sig
    val name : string

    val kind : contact_family
  end) : Contact_events = struct
    (* Field order matches the touch buffer in contact_stubs.c. *)
    type buffer = {
      capacity : int;
      shapes_a : Movement.token_column;
      shapes_b : Movement.token_column;
      metadata : Movement.token_column;
    }

    external copy_native :
      World.native ->
      int ->
      int64 ->
      contact_family ->
      buffer ->
      copy_result World.call_result = "ocaml_box2d_contact_copy"

    let create_operation = Family.name ^ ".create"

    let count_operation = Family.name ^ ".count"

    let copy_operation = Family.name ^ ".copy_into"

    let create ~capacity =
      check_capacity create_operation 16 capacity;
      {
        capacity;
        shapes_a = Array1.create int64 c_layout capacity;
        shapes_b = Array1.create int64 c_layout capacity;
        metadata = create_metadata ();
      }

    let capacity buffer = buffer.capacity

    let length buffer = Int64.to_int buffer.metadata.{0}

    let world_token buffer = optional_metadata buffer.metadata 1

    let step_sequence buffer = optional_metadata buffer.metadata 2

    let shapes_a buffer = buffer.shapes_a

    let shapes_b buffer = buffer.shapes_b

    let count = contact_count count_operation Family.kind

    let copy_into (world : World.t) buffer =
      World.result_value copy_operation
        (copy_native world.native (domain_id ()) world.token Family.kind buffer)

    let rows buffer =
      Array.init (length buffer) (fun i ->
          {
            shape_a_token = buffer.shapes_a.{i};
            shape_b_token = buffer.shapes_b.{i};
          })

    let read = read_rows create count copy_into rows
  end

  module Contact_begin = Contact_family (struct
    let name = "Event.Contact_begin"

    let kind = Begin
  end)

  module Contact_end = Contact_family (struct
    let name = "Event.Contact_end"

    let kind = End
  end)

  module Contact_hit = struct
    (* Field order matches the hit buffer in contact_stubs.c. *)
    type buffer = {
      capacity : int;
      shapes_a : Movement.token_column;
      shapes_b : Movement.token_column;
      point_x : Movement.float_column;
      point_y : Movement.float_column;
      normal_x : Movement.float_column;
      normal_y : Movement.float_column;
      approach_speed : Movement.float_column;
      metadata : Movement.token_column;
    }

    type row = {
      shape_a_token : int64;
      shape_b_token : int64;
      point_x : float;
      point_y : float;
      normal_x : float;
      normal_y : float;
      approach_speed : float;
    }

    external copy_native :
      World.native ->
      int ->
      int64 ->
      contact_family ->
      buffer ->
      copy_result World.call_result = "ocaml_box2d_contact_copy"

    let create ~capacity =
      check_capacity "Event.Contact_hit.create" (16 + (5 * 4)) capacity;
      {
        capacity;
        shapes_a = Array1.create int64 c_layout capacity;
        shapes_b = Array1.create int64 c_layout capacity;
        point_x = Array1.create float32 c_layout capacity;
        point_y = Array1.create float32 c_layout capacity;
        normal_x = Array1.create float32 c_layout capacity;
        normal_y = Array1.create float32 c_layout capacity;
        approach_speed = Array1.create float32 c_layout capacity;
        metadata = create_metadata ();
      }

    let capacity buffer = buffer.capacity

    let length buffer = Int64.to_int buffer.metadata.{0}

    let world_token buffer = optional_metadata buffer.metadata 1

    let step_sequence buffer = optional_metadata buffer.metadata 2

    let shapes_a buffer = buffer.shapes_a

    let shapes_b buffer = buffer.shapes_b

    let point_x (buffer : buffer) = buffer.point_x

    let point_y (buffer : buffer) = buffer.point_y

    let normal_x (buffer : buffer) = buffer.normal_x

    let normal_y (buffer : buffer) = buffer.normal_y

    let approach_speed (buffer : buffer) = buffer.approach_speed

    let count = contact_count "Event.Contact_hit.count" Hit

    let copy_into (world : World.t) buffer =
      World.result_value "Event.Contact_hit.copy_into"
        (copy_native world.native (domain_id ()) world.token Hit buffer)

    let rows buffer =
      Array.init (length buffer) (fun i ->
          {
            shape_a_token = buffer.shapes_a.{i};
            shape_b_token = buffer.shapes_b.{i};
            point_x = buffer.point_x.{i};
            point_y = buffer.point_y.{i};
            normal_x = buffer.normal_x.{i};
            normal_y = buffer.normal_y.{i};
            approach_speed = buffer.approach_speed.{i};
          })

    let read = read_rows create count copy_into rows
  end

  module Joint_threshold = struct
    (* Field order matches joint_event_stubs.c. *)
    type buffer = {
      capacity : int;
      joints : Movement.token_column;
      metadata : Movement.token_column;
    }

    type row = { joint_token : int64 }

    external count_native : World.native -> int -> int World.call_result
      = "ocaml_box2d_joint_event_count"

    external copy_native :
      World.native -> int -> int64 -> buffer -> copy_result World.call_result
      = "ocaml_box2d_joint_event_copy"

    let create ~capacity =
      check_capacity "Event.Joint_threshold.create" 8 capacity;
      {
        capacity;
        joints = Array1.create int64 c_layout capacity;
        metadata = create_metadata ();
      }

    let capacity buffer = buffer.capacity

    let length buffer = Int64.to_int buffer.metadata.{0}

    let world_token buffer = optional_metadata buffer.metadata 1

    let step_sequence buffer = optional_metadata buffer.metadata 2

    let joints buffer = buffer.joints

    let count (world : World.t) =
      World.result_value "Event.Joint_threshold.count"
        (count_native world.native (domain_id ()))

    let copy_into (world : World.t) buffer =
      World.result_value "Event.Joint_threshold.copy_into"
        (copy_native world.native (domain_id ()) world.token buffer)

    let rows buffer =
      Array.init (length buffer) (fun i -> { joint_token = buffer.joints.{i} })

    let read = read_rows create count copy_into rows
  end
end

module Query = struct
  open Bigarray
  open Bulk_columns

  type filter = { category_bits : int64 option; mask_bits : int64 option }

  type hit = {
    shape_token : int64;
    point : Vec2.t;
    normal : Vec2.t;
    fraction : float;
  }

  type token_column = (int64, int64_elt, c_layout) Array1.t

  type float_column = (float, float32_elt, c_layout) Array1.t

  let filter ?category_bits ?mask_bits () = { category_bits; mask_bits }

  let default_filter = filter ()

  let make_hit shape_token px py nx ny fraction =
    { shape_token; point = Vec2.v px py; normal = Vec2.v nx ny; fraction }

  module Hits = struct
    (* Field order matches query_stubs.c. *)
    type buffer = {
      capacity : int;
      shapes : token_column;
      point_x : float_column;
      point_y : float_column;
      normal_x : float_column;
      normal_y : float_column;
      fractions : float_column;
      metadata : token_column;
    }

    let create ~capacity =
      check_capacity "Query.Hits.create" (8 + (5 * 4)) capacity;
      let column () = Array1.create float32 c_layout capacity in
      {
        capacity;
        shapes = Array1.create int64 c_layout capacity;
        point_x = column ();
        point_y = column ();
        normal_x = column ();
        normal_y = column ();
        fractions = column ();
        metadata = create_metadata ();
      }

    let capacity buffer = buffer.capacity

    let length buffer = Int64.to_int buffer.metadata.{0}

    let world_token buffer = optional_metadata buffer.metadata 1

    let step_sequence buffer = optional_metadata buffer.metadata 2

    let shapes buffer = buffer.shapes

    let point_x buffer = buffer.point_x

    let point_y buffer = buffer.point_y

    let normal_x buffer = buffer.normal_x

    let normal_y buffer = buffer.normal_y

    let fractions buffer = buffer.fractions

    let rows buffer =
      Array.init (length buffer) (fun i ->
          make_hit buffer.shapes.{i} buffer.point_x.{i} buffer.point_y.{i}
            buffer.normal_x.{i} buffer.normal_y.{i} buffer.fractions.{i})
  end

  module Overlaps = struct
    (* Field order matches query_stubs.c. *)
    type buffer = {
      capacity : int;
      shapes : token_column;
      metadata : token_column;
    }

    let create ~capacity =
      check_capacity "Query.Overlaps.create" 8 capacity;
      {
        capacity;
        shapes = Array1.create int64 c_layout capacity;
        metadata = create_metadata ();
      }

    let capacity buffer = buffer.capacity

    let length buffer = Int64.to_int buffer.metadata.{0}

    let world_token buffer = optional_metadata buffer.metadata 1

    let step_sequence buffer = optional_metadata buffer.metadata 2

    let shapes buffer = buffer.shapes

    let rows buffer = Array.init (length buffer) (fun i -> buffer.shapes.{i})
  end

  type point = float * float

  (* Field and constructor order match query_stubs.c. *)
  type cast = { origin : point; translation : point; filter : filter }

  type request =
    | Ray of cast
    | Aabb of point * point * filter
    | Shape of cast * Geometry.t * float

  external closest_native :
    World.native ->
    int ->
    cast ->
    (int64 * float * float * float * float * float) option World.call_result
    = "ocaml_box2d_query_ray_closest"

  external hits_native :
    World.native ->
    int ->
    int64 ->
    request ->
    Hits.buffer ->
    copy_result World.call_result = "ocaml_box2d_query_copy"

  external overlaps_native :
    World.native ->
    int ->
    int64 ->
    request ->
    Overlaps.buffer ->
    copy_result World.call_result = "ocaml_box2d_query_copy"

  let cast operation ~origin ~translation filter =
    let x = signed_single operation "translation x" (Vec2.x translation) in
    let y = signed_single operation "translation y" (Vec2.y translation) in
    { origin = vec_pair origin; translation = (x, y); filter }

  let cast_ray_closest (world : World.t) ?(filter = default_filter) ~origin
      ~translation () =
    let operation = "Query.cast_ray_closest" in
    let input = cast operation ~origin ~translation filter in
    World.result_value operation
      (closest_native world.native (domain_id ()) input)
    |> Option.map (fun (token, px, py, nx, ny, fraction) ->
        make_hit token px py nx ny fraction)

  let cast_ray_into (world : World.t) ?(filter = default_filter) ~origin
      ~translation buffer =
    let operation = "Query.cast_ray_into" in
    let input = cast operation ~origin ~translation filter in
    World.result_value operation
      (hits_native world.native (domain_id ()) world.token (Ray input) buffer)

  let overlap_aabb_into (world : World.t) ?(filter = default_filter) ~lower
      ~upper buffer =
    let operation = "Query.overlap_aabb_into" in
    if Vec2.x lower > Vec2.x upper || Vec2.y lower > Vec2.y upper then
      invalid operation "lower bounds must not exceed upper bounds";
    let request = Aabb (vec_pair lower, vec_pair upper, filter) in
    World.result_value operation
      (overlaps_native world.native (domain_id ()) world.token request buffer)

  let cast_shape_into (world : World.t) ?(filter = default_filter) ?(angle = 0.)
      ~origin ~translation geometry buffer =
    let operation = "Query.cast_shape_into" in
    let input = cast operation ~origin ~translation filter in
    let angle = Transform.normalize_angle operation angle in
    let request = Shape (input, geometry, angle) in
    World.result_value operation
      (hits_native world.native (domain_id ()) world.token request buffer)
end

module Debug = struct
  (* Field order matches debug_stubs.c. *)
  type config = {
    shapes : bool option;
    joints : bool option;
    bounds : bool option;
    contacts : bool option;
    centers_of_mass : bool option;
  }

  let config ?shapes ?joints ?bounds ?contacts ?centers_of_mass () =
    { shapes; joints; bounds; contacts; centers_of_mass }

  let default_config = config ()

  type color = int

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

  type snapshot = {
    world_token : int64;
    step_sequence : int64 option;
    primitives : primitive array;
  }

  type capture_result = Captured of snapshot | Need_capacity of int

  type native

  (* Constructor order matches debug_stubs.c. *)
  type native_kind =
    | Native_line
    | Native_circle
    | Native_capsule
    | Native_polygon
    | Native_point
    | Native_transform
    | Native_bounds
  [@@warning "-37"]

  type native_capture_result =
    | Native_capture of native
    | Native_need_capacity of int
  [@@warning "-37"]

  external capture_native :
    World.native ->
    int ->
    config ->
    int ->
    native_capture_result World.call_result = "ocaml_box2d_debug_capture"

  external metadata_native : native -> int * int64
    = "ocaml_box2d_debug_metadata"

  external row_native :
    native -> int -> native_kind * bool * color * float array
    = "ocaml_box2d_debug_row"

  external release_native : native -> unit = "ocaml_box2d_debug_release"

  let decode native i =
    let kind, solid, color, values = row_native native i in
    let point j = Vec2.v values.(j) values.(j + 1) in
    match kind with
    | Native_line -> Line { a = point 0; b = point 2; color }
    | Native_circle ->
        Circle { center = point 0; radius = values.(2); solid; color }
    | Native_capsule ->
        Capsule { a = point 0; b = point 2; radius = values.(4); color }
    | Native_polygon ->
        let rec vertices j acc =
          if j < 1 then acc else vertices (j - 2) (point j :: acc)
        in
        Polygon
          {
            vertices = vertices (Array.length values - 2) [];
            radius = values.(0);
            solid;
            color;
          }
    | Native_point -> Point { position = point 0; size = values.(2); color }
    | Native_transform ->
        Transform { position = point 0; cosine = values.(2); sine = values.(3) }
    | Native_bounds -> Bounds { lower = point 0; upper = point 2; color }

  let capture ?(config = default_config) ~capacity (world : World.t) =
    let operation = "Debug.capture" in
    if capacity < 0 || capacity > Sys.max_array_length then
      invalid operation "capacity is outside the supported range";
    match
      World.result_value operation
        (capture_native world.native (domain_id ()) config capacity)
    with
    | Native_need_capacity needed -> Need_capacity needed
    | Native_capture native ->
        Fun.protect
          ~finally:(fun () -> release_native native)
          (fun () ->
            let count, sequence = metadata_native native in
            let step_sequence = if sequence = 0L then None else Some sequence in
            Captured
              {
                world_token = world.token;
                step_sequence;
                primitives = Array.init count (decode native);
              })

  let world_token snapshot = snapshot.world_token

  let step_sequence snapshot = snapshot.step_sequence

  let length snapshot = Array.length snapshot.primitives

  let primitive snapshot i = snapshot.primitives.(i)
end

module Transform_buffer = struct
  open Bigarray
  open Bulk_columns

  type token_column = (int64, int64_elt, c_layout) Array1.t

  type float_column = (float, float32_elt, c_layout) Array1.t

  (* Field order matches transform_stubs.c. *)
  type t = {
    capacity : int;
    bodies : token_column;
    x : float_column;
    y : float_column;
    cosine : float_column;
    sine : float_column;
    metadata : token_column;
  }

  type row = {
    body_token : int64;
    x : float;
    y : float;
    cosine : float;
    sine : float;
  }

  external read_native :
    World.native ->
    int ->
    int64 ->
    token_column ->
    t ->
    copy_result World.call_result = "ocaml_box2d_transform_read"

  let create ~capacity =
    check_capacity "Transform_buffer.create" (8 + (4 * 4)) capacity;
    {
      capacity;
      bodies = Array1.create int64 c_layout capacity;
      x = Array1.create float32 c_layout capacity;
      y = Array1.create float32 c_layout capacity;
      cosine = Array1.create float32 c_layout capacity;
      sine = Array1.create float32 c_layout capacity;
      metadata = create_metadata ();
    }

  let capacity buffer = buffer.capacity

  let length buffer = Int64.to_int buffer.metadata.{0}

  let world_token buffer = optional_metadata buffer.metadata 1

  let step_sequence buffer = optional_metadata buffer.metadata 2

  let bodies buffer = buffer.bodies

  let x (buffer : t) = buffer.x

  let y (buffer : t) = buffer.y

  let cosine (buffer : t) = buffer.cosine

  let sine (buffer : t) = buffer.sine

  let read_into (world : World.t) ~tokens buffer =
    let operation = "Transform_buffer.read_into" in
    match read_native world.native (domain_id ()) world.token tokens buffer with
    | World.Closed_body ->
        invalid operation "each token must name a live body in this world"
    | result -> World.result_value operation result

  let rows buffer =
    Array.init (length buffer) (fun i ->
        {
          body_token = buffer.bodies.{i};
          x = buffer.x.{i};
          y = buffer.y.{i};
          cosine = buffer.cosine.{i};
          sine = buffer.sine.{i};
        })

  let read world ~tokens =
    let buffer = create ~capacity:(Array1.dim tokens) in
    match read_into world ~tokens buffer with
    | Copied _ -> rows buffer
    | Need_capacity _ -> World.unexpected "Transform_buffer.read"
end
