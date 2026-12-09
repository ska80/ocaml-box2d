open Box2d

external hold_gate : unit -> unit = "ocaml_box2d_test_hold_gate"

external drop_gate : unit -> unit = "ocaml_box2d_test_drop_gate"

external live_worlds : unit -> int = "ocaml_box2d_test_live_worlds"

external max_worlds : unit -> int = "ocaml_box2d_test_max_worlds"

external fail_snapshot_resize : unit -> unit
  = "ocaml_box2d_test_fail_snapshot_resize"

external snapshot_resizes : unit -> int = "ocaml_box2d_test_snapshot_resizes"

external invalidate_movement : unit -> unit
  = "ocaml_box2d_test_invalidate_movement"

external retired_sensor_begin : unit -> unit
  = "ocaml_box2d_test_retired_sensor_begin"

external replay_sensor_end : unit -> unit = "ocaml_box2d_test_replay_sensor_end"

external reuse_circle_id : unit -> unit = "ocaml_box2d_test_reuse_circle_id"

external movement_buffer_valid : 'a -> bool
  = "ocaml_box2d_test_movement_buffer_valid"

module Movement = Event.Movement
module Sensor_begin = Event.Sensor_begin
module Sensor_end = Event.Sensor_end

exception Stop

let config = World.config ()

let step w = World.step w ~dt:(1. /. 60.) ~substeps:4

let expect_count expected =
  let actual = live_worlds () in
  if actual <> expected then
    failwith
      (Printf.sprintf "Expected %d live worlds, found %d" expected actual)

let expect_busy operation f =
  match f () with
  | exception Invalid_argument message
    when message = operation ^ ": another native call is active" ->
      ()
  | _ -> failwith ("Expected a busy gate for " ^ operation)

let test_gate () =
  let closed = World.with_world config Fun.id in
  World.with_world config (fun world ->
      let body = Body.create world (Body.config ()) in
      let shape =
        Shape.create body (Shape.config ())
          (Geometry.circle ~center:Vec2.zero ~radius:0.5)
      in
      hold_gate ();
      Fun.protect ~finally:drop_gate (fun () ->
          expect_busy "Box2d.version" Box2d.version;
          expect_busy "World.create" (fun () -> World.create config);
          expect_busy "World.create" (fun () -> World.with_world config ignore);
          expect_busy "World.step" (fun () -> step world);
          expect_busy "Event.Movement.count" (fun () -> Movement.count world);
          expect_busy "Event.Sensor_begin.count" (fun () ->
              Sensor_begin.count world);
          expect_busy "Event.Sensor_end.copy_into" (fun () ->
              Sensor_end.copy_into world (Sensor_end.create ~capacity:0));
          expect_busy "Event.Movement.copy_into" (fun () ->
              Movement.copy_into world (Movement.create ~capacity:0));
          expect_busy "World.destroy" (fun () -> World.destroy world);
          expect_busy "Body.destroy" (fun () -> Body.destroy body);
          expect_busy "Body.position" (fun () -> Body.position body);
          expect_busy "Body.set_enabled" (fun () -> Body.set_enabled body false);
          expect_busy "Body.set_gravity_scale" (fun () ->
              Body.set_gravity_scale body 0.);
          expect_busy "Body.apply_torque" (fun () ->
              Body.apply_torque body ~torque:1. ~wake:true);
          expect_busy "Shape.destroy" (fun () -> Shape.destroy shape);
          expect_busy "Shape.density" (fun () -> Shape.density shape);
          expect_busy "Shape.set_density" (fun () -> Shape.set_density shape 2.);
          expect_busy "Shape.set_material" (fun () ->
              Shape.set_material shape Material.default);
          expect_busy "Shape.set_filter" (fun () ->
              Shape.set_filter shape Filter.default);
          World.destroy closed;
          Domain.spawn (fun () ->
              expect_busy "World.create" (fun () -> World.create config))
          |> Domain.join;
          let result = ref (Ok ()) in
          let worker =
            Thread.create
              (fun () ->
                result :=
                  try
                    expect_busy "World.step" (fun () -> step world);
                    Ok ()
                  with exn -> Error exn)
              ()
          in
          Thread.join worker;
          match !result with
          | Ok () -> ()
          | Error exn -> raise exn);
      step world);
  expect_count 0

let test_scope () =
  let world = World.with_world config Fun.id in
  expect_count 0;
  World.destroy world;
  (match World.with_world config (fun _ -> raise Stop) with
  | exception Stop -> ()
  | _ -> failwith "with_world changed the caller's exception");
  expect_count 0;
  (match World.with_world config (fun _ -> raise Out_of_memory) with
  | exception Out_of_memory -> ()
  | _ -> failwith "with_world changed the allocation exception");
  expect_count 0;
  World.with_world config World.destroy;
  expect_count 0

let test_contended_cleanup () =
  let active = Atomic.make false in
  let exit_scope = Atomic.make false in
  let worker = ref None in
  let join_worker () =
    Atomic.set exit_scope true;
    Option.iter Thread.join !worker
  in
  Fun.protect ~finally:join_worker (fun () ->
      match
        World.with_world config (fun _ ->
            worker :=
              Some
                (Thread.create
                   (fun () ->
                     hold_gate ();
                     Fun.protect ~finally:drop_gate (fun () ->
                         Atomic.set active true;
                         while not (Atomic.get exit_scope) do
                           Thread.yield ()
                         done;
                         Thread.delay 0.02))
                   ());
            while not (Atomic.get active) do
              Thread.yield ()
            done;
            expect_busy "Box2d.version" Box2d.version;
            Atomic.set exit_scope true;
            raise Stop)
      with
      | exception Stop -> ()
      | _ -> failwith "Contended cleanup changed the caller's exception");
  expect_count 0

let test_creation_failure () =
  let limit = max_worlds () in
  let worlds = Array.make limit None in
  Fun.protect
    ~finally:(fun () -> Array.iter (Option.iter World.destroy) worlds)
    (fun () ->
      for i = 0 to limit - 1 do
        worlds.(i) <- Some (World.create config)
      done;
      expect_count limit;
      (match World.create config with
      | exception
          Error { kind = Native_creation_failed; operation = "World.create"; _ }
        ->
          ()
      | _ -> failwith "Expected native creation failure at world capacity");
      expect_count limit;
      Option.iter World.destroy worlds.(0);
      worlds.(0) <- Some (World.create config);
      expect_count limit);
  expect_count 0

let test_invalid_buffer_layout () =
  let open Bigarray in
  let buffer = Movement.create ~capacity:2 in
  let metadata = Array1.create int64 c_layout 3 in
  let mock capacity x metadata =
    ( capacity,
      Movement.bodies buffer,
      x,
      Movement.y buffer,
      Movement.cosine buffer,
      Movement.sine buffer,
      Movement.fell_asleep buffer,
      metadata )
  in
  if not (movement_buffer_valid buffer) then
    failwith "Rejected a valid movement buffer";
  let reject tag buffer =
    if movement_buffer_valid buffer then
      failwith ("Accepted invalid movement buffer: " ^ tag)
  in
  reject "layout" (mock 2 (Array1.create float32 fortran_layout 2) metadata);
  reject "kind" (mock 2 (Array1.create float64 c_layout 2) metadata);
  reject "dimension" (mock 2 (Array2.create float32 c_layout 2 1) metadata);
  reject "length" (mock 2 (Array1.create float32 c_layout 1) metadata);
  reject "overflow" (mock max_int (Movement.x buffer) metadata);
  reject "metadata"
    (mock 2 (Movement.x buffer) (Array1.create int64 c_layout 2))

let test_snapshot_reuse () =
  World.with_world config (fun world ->
      let body = Body.create world (Body.config ~kind:Dynamic ()) in
      ignore
        (Shape.create body (Shape.config ())
           (Geometry.circle ~center:Vec2.zero ~radius:0.5));
      let before = snapshot_resizes () in
      step world;
      step world;
      let warmed = snapshot_resizes () in
      if warmed - before <> 2 then
        failwith "Expected two snapshot storage allocations";
      for _ = 1 to 20 do
        step world
      done;
      if snapshot_resizes () <> warmed then
        failwith "Steady movement capture reallocated storage");
  expect_count 0

let test_snapshot_failure () =
  let world =
    World.with_world config (fun world ->
        let body = Body.create world (Body.config ~kind:Dynamic ()) in
        ignore
          (Shape.create body (Shape.config ())
             (Geometry.circle ~center:Vec2.zero ~radius:0.5));
        step world;
        let buffer = Movement.create ~capacity:1 in
        if Movement.copy_into world buffer <> Copied 1 then
          failwith "Missing movement before fault";
        let old = Movement.rows buffer in
        fail_snapshot_resize ();
        (match step world with
        | exception Out_of_memory -> ()
        | _ -> failwith "Expected allocation failure during movement capture");
        if World.step_sequence world <> 2L then
          failwith "Failed capture lost its advancement sequence";
        let rejected action =
          match action () with
          | exception Error { kind = Failed_world; _ } -> ()
          | _ -> failwith "A failed world still allows simulation access"
        in
        rejected (fun () -> step world);
        rejected (fun () -> Body.position body);
        rejected (fun () -> Movement.count world);
        rejected (fun () -> Movement.copy_into world buffer);
        if
          Movement.rows buffer <> old
          || Movement.step_sequence buffer <> Some 1L
        then failwith "Failed capture changed the caller's earlier copy";
        world)
  in
  if World.step_sequence world <> 2L then
    failwith "Closing a failed world changed its sequence";
  expect_count 0

let test_snapshot_identity_failure () =
  World.with_world config (fun world ->
      for i = 0 to 1 do
        let position = Vec2.v (10. *. float i) 0. in
        let body = Body.create world (Body.config ~kind:Dynamic ~position ()) in
        ignore
          (Shape.create body (Shape.config ())
             (Geometry.circle ~center:Vec2.zero ~radius:0.5))
      done;
      step world;
      let buffer = Movement.create ~capacity:2 in
      if Movement.copy_into world buffer <> Copied 2 then
        failwith "Missing movement before ID fault";
      let original = Movement.rows buffer in
      invalidate_movement ();
      (match step world with
      | exception
          Error { kind = Invalid_native_state; operation = "World.step"; _ } ->
          ()
      | _ -> failwith "Movement capture accepted an unknown native identity");
      if World.step_sequence world <> 2L then
        failwith "ID fault lost the native step";
      (match Movement.read world with
      | exception Error { kind = Failed_world; _ } -> ()
      | _ -> failwith "Read a partly captured snapshot");
      if
        Movement.rows buffer <> original
        || Movement.step_sequence buffer <> Some 1L
      then failwith "ID fault changed an earlier copy");
  expect_count 0

let sensor_config = World.config ~gravity:Vec2.zero ~sleep:false ()

let sensor_scene world x =
  let ground = Body.create world (Body.config ()) in
  let sensor =
    Shape.create ground
      (Shape.config ~sensor:true ~sensor_events:true ())
      (Geometry.circle ~center:Vec2.zero ~radius:2.)
  in
  let moving =
    Body.create world (Body.config ~kind:Dynamic ~position:(Vec2.v x 0.) ())
  in
  let visitor =
    Shape.create moving
      (Shape.config ~sensor_events:true ())
      (Geometry.circle ~center:Vec2.zero ~radius:0.25)
  in
  (sensor, moving, visitor)

let expect_failed_sensor_world world sequence =
  if World.step_sequence world <> sequence then
    failwith "Sensor failure lost the advanced step";
  let reject f =
    match f () with
    | exception Error { kind = Failed_world; _ } -> ()
    | _ -> failwith "A failed world exposed an event snapshot"
  in
  reject (fun () -> Sensor_begin.count world);
  reject (fun () -> Sensor_end.read world);
  reject (fun () -> Movement.count world)

let test_sensor_allocation_failure () =
  World.with_world sensor_config (fun world ->
      let _, visitor, _ = sensor_scene world 8. in
      (* Warm both movement allocations. The next growth is a sensor begin. *)
      step world;
      step world;
      let movement = Movement.create ~capacity:1 in
      if
        Movement.copy_into world movement <> Copied 1
        || Sensor_begin.count world <> 0
      then failwith "Wrong setup for sensor allocation fault";
      let previous = Movement.rows movement in
      Body.set_transform visitor
        (Transform.v ~position:(Vec2.v 0.5 0.) ~angle:0.);
      fail_snapshot_resize ();
      (match step world with
      | exception Out_of_memory -> ()
      | _ -> failwith "Expected sensor capture allocation failure");
      expect_failed_sensor_world world 3L;
      if
        Movement.rows movement <> previous
        || Movement.step_sequence movement <> Some 2L
      then failwith "Sensor fault changed the previous movement copy");
  expect_count 0

let expect_sensor_identity_failure world sequence =
  (match step world with
  | exception Error { operation = "World.step"; kind = Invalid_native_state; _ }
    ->
      ()
  | _ -> failwith "Sensor capture accepted an invalid identity");
  expect_failed_sensor_world world sequence

let test_sensor_identity_failure () =
  World.with_world sensor_config (fun world ->
      let _, _, visitor = sensor_scene world 0.5 in
      step world;
      if Sensor_begin.count world <> 1 then
        failwith "Missing initial sensor overlap";
      Shape.destroy visitor;
      retired_sensor_begin ();
      expect_sensor_identity_failure world 2L);
  expect_count 0;
  World.with_world sensor_config (fun world ->
      let _, _, visitor = sensor_scene world 0.5 in
      step world;
      Shape.destroy visitor;
      step world;
      if Sensor_end.count world <> 1 then
        failwith "Missing end event before expiry";
      replay_sensor_end ();
      expect_sensor_identity_failure world 3L);
  expect_count 0

let test_retained_shape_collision () =
  World.with_world config (fun world ->
      let body = Body.create world (Body.config ()) in
      let make () =
        Shape.create body (Shape.config ())
          (Geometry.circle ~center:Vec2.zero ~radius:0.5)
      in
      let shape = make () in
      Shape.destroy shape;
      if Shape.find world (Shape.token shape) <> None then
        failwith "Retained shape resolved as live";
      reuse_circle_id ();
      (match make () with
      | exception
          Error
            { operation = "Shape.create"; kind = Invalid_native_state; message }
        when message = "Box2D reused a retained shape ID." ->
          ()
      | _ -> failwith "Retained native ID collision was not reported");
      expect_failed_sensor_world world 0L);
  expect_count 0

let () =
  test_gate ();
  test_scope ();
  test_contended_cleanup ();
  test_creation_failure ();
  test_invalid_buffer_layout ();
  test_snapshot_reuse ();
  test_snapshot_failure ();
  test_snapshot_identity_failure ();
  test_sensor_allocation_failure ();
  test_sensor_identity_failure ();
  test_retained_shape_collision ();
  Gc.full_major ();
  print_endline "World gate and cleanup tests passed"
