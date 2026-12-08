type version = { major : int; minor : int; revision : int }

type error_kind =
  | Incompatible_native_library
  | Native_creation_failed
  | Invalid_native_state
  | Failed_world
  | Token_exhausted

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

  let v ~position ~angle =
    check_single "Transform.v" "angle" angle;
    let pi = Float.pi in
    let tau = 2. *. pi in
    let angle = mod_float angle tau in
    let angle =
      if angle < -.pi then angle +. tau
      else if angle >= pi then angle -. tau
      else angle
    in
    { position; angle }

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

  type call_result =
    | Ok
    | Busy
    | Wrong_domain
    | Closed
    | Failed
    | Invalid_id
    | Invalid_substeps
    | Invalid_dt
  [@@warning "-37"]

  external native_max_workers : unit -> int = "ocaml_box2d_world_max_workers"

  external allocate : int -> native = "ocaml_box2d_world_alloc"

  external open_native : native -> config -> create_result
    = "ocaml_box2d_world_open"

  external destroy_native : native -> int -> call_result
    = "ocaml_box2d_world_destroy"

  external cleanup : native -> int -> call_result = "ocaml_box2d_world_cleanup"

  external step_native : native -> int -> float -> int -> call_result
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
          "Box2D no longer recognizes the live world."
    | Invalid_substeps -> invalid operation "substeps must be between 1 and 64"
    | Invalid_dt ->
        invalid operation
          "dt must be positive, and dt and the reciprocal substep duration \
           must fit in single precision"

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

  let step world ~dt ~substeps =
    check_result "World.step"
      (step_native world.native (domain_id ()) dt substeps)
end
