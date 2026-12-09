open Box2d

external hold_gate : unit -> unit = "ocaml_box2d_test_hold_gate"

external drop_gate : unit -> unit = "ocaml_box2d_test_drop_gate"

external live_worlds : unit -> int = "ocaml_box2d_test_live_worlds"

external max_worlds : unit -> int = "ocaml_box2d_test_max_worlds"

external fail_snapshot_resize : unit -> unit
  = "ocaml_box2d_test_fail_snapshot_resize"

external snapshot_resizes : unit -> int = "ocaml_box2d_test_snapshot_resizes"

external snapshot_publications : unit -> int
  = "ocaml_box2d_test_snapshot_publications"

external invalidate_movement : unit -> unit
  = "ocaml_box2d_test_invalidate_movement"

external retired_sensor_begin : unit -> unit
  = "ocaml_box2d_test_retired_sensor_begin"

external replay_sensor_end : unit -> unit = "ocaml_box2d_test_replay_sensor_end"

external reuse_circle_id : unit -> unit = "ocaml_box2d_test_reuse_circle_id"

external movement_buffer_valid : 'a -> bool
  = "ocaml_box2d_test_movement_buffer_valid"

external contact_buffer_valid : bool -> 'a -> bool
  = "ocaml_box2d_test_contact_buffer_valid"

type contact_view =
  | Without_ids
  | Bad_hit
  | Retired_hit
  | Expired_end
  | Missing_hit_array

external use_contact_view : contact_view -> unit
  = "ocaml_box2d_test_use_contact_view"

external contact_row : int -> int -> int64 * int64 * float array
  = "ocaml_box2d_test_contact_row"

external last_circle_key : unit -> int64 = "ocaml_box2d_test_last_circle_key"

external transform_buffers_valid : 'a -> 'b -> bool
  = "ocaml_box2d_test_transform_buffers_valid"

external transform_gets : unit -> int = "ocaml_box2d_test_transform_gets"

external invalidate_transform : unit -> unit
  = "ocaml_box2d_test_invalidate_transform"

external fail_registry_reserve : unit -> unit
  = "ocaml_box2d_test_fail_registry_reserve"

type joint_fault = No_fault | Return_null | Return_previous [@@warning "-37"]

external joint_fault : joint_fault -> unit = "ocaml_box2d_test_joint_fault"

external distance_creates : unit -> int = "ocaml_box2d_test_distance_creates"

type joint_event_view =
  | Record_joint_events
  | Replay_joint_event
  | Missing_joint_events

external use_joint_event_view : joint_event_view -> unit
  = "ocaml_box2d_test_use_joint_event_view"

external last_joint_key : unit -> int64 = "ocaml_box2d_test_last_joint_key"

external joint_event_key : int -> int64 = "ocaml_box2d_test_joint_event_key"

external joint_event_buffer_valid : 'a -> bool
  = "ocaml_box2d_test_joint_event_buffer_valid"

type query_view = Record_query | Bad_query_id | Bad_query_fraction

external use_query_view : query_view -> unit = "ocaml_box2d_test_use_query_view"

external query_row_count : unit -> int = "ocaml_box2d_test_query_row_count"

external query_row : int -> int64 * float array = "ocaml_box2d_test_query_row"

external query_buffer_valid : bool -> 'a -> bool
  = "ocaml_box2d_test_query_buffer_valid"

type debug_view =
  | Record_debug_circle
  | Mock_debug_primitives
  | Bad_debug_polygon

external use_debug_view : debug_view -> unit = "ocaml_box2d_test_use_debug_view"

external debug_draws : unit -> int = "ocaml_box2d_test_debug_draws"

external debug_circle : unit -> float * float * float * int
  = "ocaml_box2d_test_debug_circle"

module Hits = Query.Hits
module Overlaps = Query.Overlaps
module Distance = Joint.Distance
module Batch = Transform_buffer
module Movement = Event.Movement
module Sensor_begin = Event.Sensor_begin
module Sensor_end = Event.Sensor_end
module Contact_begin = Event.Contact_begin
module Contact_end = Event.Contact_end
module Contact_hit = Event.Contact_hit
module Threshold = Event.Joint_threshold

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
      let other = Body.create world (Body.config ~position:(Vec2.v 4. 0.) ()) in
      let joint_config = Distance.config () in
      let joint =
        Distance.create ~body_a:body ~body_b:other joint_config
        |> Distance.to_joint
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
          expect_busy "Event.Contact_begin.count" (fun () ->
              Contact_begin.count world);
          expect_busy "Event.Contact_hit.copy_into" (fun () ->
              Contact_hit.copy_into world (Contact_hit.create ~capacity:0));
          expect_busy "Event.Movement.copy_into" (fun () ->
              Movement.copy_into world (Movement.create ~capacity:0));
          expect_busy "Debug.capture" (fun () ->
              Debug.capture ~capacity:0 world);
          expect_busy "Query.cast_ray_closest" (fun () ->
              Query.cast_ray_closest world ~origin:Vec2.zero
                ~translation:Vec2.zero ());
          expect_busy "Query.overlap_aabb_into" (fun () ->
              Query.overlap_aabb_into world ~lower:Vec2.zero ~upper:Vec2.zero
                (Overlaps.create ~capacity:0));
          expect_busy "Transform_buffer.read_into" (fun () ->
              let tokens =
                Bigarray.Array1.of_array Bigarray.int64 Bigarray.c_layout [||]
              in
              Batch.read_into world ~tokens (Batch.create ~capacity:0));
          expect_busy "World.destroy" (fun () -> World.destroy world);
          expect_busy "Joint.Distance.create" (fun () ->
              Distance.create ~body_a:body ~body_b:other joint_config);
          expect_busy "Joint.destroy" (fun () -> Joint.destroy joint);
          expect_busy "Joint.bodies" (fun () -> Joint.bodies joint);
          expect_busy "Joint.set_force_threshold" (fun () ->
              Joint.set_force_threshold joint (Some 0.));
          expect_busy "Joint.torque_threshold" (fun () ->
              Joint.torque_threshold joint);
          expect_busy "Event.Joint_threshold.count" (fun () ->
              Threshold.count world);
          expect_busy "Event.Joint_threshold.copy_into" (fun () ->
              Threshold.copy_into world (Threshold.create ~capacity:0));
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

let test_invalid_contact_buffer_layout () =
  let open Bigarray in
  let module Hit = Contact_hit in
  let hit = Hit.create ~capacity:2 in
  let touch = Contact_begin.create ~capacity:2 in
  if not (contact_buffer_valid true hit && contact_buffer_valid false touch)
  then failwith "Rejected a valid contact buffer";
  if contact_buffer_valid true touch || contact_buffer_valid false hit then
    failwith "Accepted the wrong contact buffer layout";
  let metadata = Array1.create int64 c_layout 3 in
  let mock capacity normal metadata =
    ( capacity,
      Hit.shapes_a hit,
      Hit.shapes_b hit,
      Hit.point_x hit,
      Hit.point_y hit,
      Hit.normal_x hit,
      normal,
      Hit.approach_speed hit,
      metadata )
  in
  let reject tag buffer =
    if contact_buffer_valid true buffer then
      failwith ("Accepted invalid hit buffer: " ^ tag)
  in
  reject "layout" (mock 2 (Array1.create float32 fortran_layout 2) metadata);
  reject "kind" (mock 2 (Array1.create int64 c_layout 2) metadata);
  reject "dimension" (mock 2 (Array2.create float32 c_layout 2 1) metadata);
  reject "length" (mock 2 (Array1.create float32 c_layout 1) metadata);
  reject "overflow" (mock ((max_int / 36) + 1) (Hit.normal_y hit) metadata);
  reject "metadata" (mock 2 (Hit.normal_y hit) (Array1.create int64 c_layout 2))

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

let contact_config =
  World.config ~gravity:Vec2.zero ~sleep:false ~continuous:false ()

let contact_disk = Geometry.circle ~center:Vec2.zero ~radius:0.5

type fixture_shape = { shape : Shape.t; body : Body.t; native_key : int64 }

let contact_scene world ~x ~gap ~speed ~contacts =
  let make kind x config =
    let body =
      Body.create world (Body.config ~kind ~position:(Vec2.v x 0.) ())
    in
    let shape = Shape.create body config contact_disk in
    { shape; body; native_key = last_circle_key () }
  in
  let a = make Static x (Shape.config ()) in
  let b =
    make Dynamic (x +. gap)
      (Shape.config ~contact_events:contacts ~hit_events:true ())
  in
  Body.set_linear_velocity b.body (Vec2.v (-.speed) 0.);
  (a, b)

let test_native_contact_order () =
  World.with_world contact_config (fun world ->
      let a, b = contact_scene world ~x:0. ~gap:0.95 ~speed:8. ~contacts:true in
      let c, d = contact_scene world ~x:10. ~gap:0.8 ~speed:6. ~contacts:true in
      Body.set_transform d.body
        (Transform.v ~position:(Vec2.v 10.6 0.6) ~angle:0.);
      Body.set_linear_velocity d.body (Vec2.v (-4.) (-6.));
      let fixture = [ a; b; c; d ] in
      let token key =
        let entry = List.find (fun shape -> shape.native_key = key) fixture in
        Shape.token entry.shape
      in
      use_contact_view Without_ids;
      step world;
      let begins = Contact_begin.read world and hits = Contact_hit.read world in
      if Array.length begins <> 2 || Array.length hits <> 3 then
        failwith
          "Lost a contact with no native contact ID, or dropped a duplicate";
      if
        not
          (Array.exists
             (fun (row : Contact_hit.row) -> row.normal_y <> 0.)
             hits)
      then failwith "Expected a non-horizontal hit normal";
      Array.iteri
        (fun i (row : Event.contact_event) ->
          let a, b, _ = contact_row 0 i in
          if (row.shape_a_token, row.shape_b_token) <> (token a, token b) then
            failwith "Contact begin did not keep native order or shape roles")
        begins;
      Array.iteri
        (fun i (row : Contact_hit.row) ->
          let a, b, fields = contact_row 2 i in
          if
            (row.shape_a_token, row.shape_b_token) <> (token a, token b)
            || [|
                 row.point_x;
                 row.point_y;
                 row.normal_x;
                 row.normal_y;
                 row.approach_speed;
               |]
               <> fields
          then failwith "Contact hit did not keep native order or payload")
        hits;
      (* End the contacts in reverse fixture order. The input arrays still
         contain shape IDs, but neither contact nor shape needs to be live. *)
      List.iter (fun entry -> Shape.destroy entry.shape) [ d; c; b; a ];
      use_contact_view Without_ids;
      step world;
      let ends = Contact_end.read world in
      if Array.length ends <> 2 then
        failwith "Lost a contact end with no contact ID";
      Array.iteri
        (fun i (row : Event.contact_event) ->
          let a, b, _ = contact_row 1 i in
          if (row.shape_a_token, row.shape_b_token) <> (token a, token b) then
            failwith "Contact end did not keep native order or shape roles")
        ends);
  expect_count 0

let test_contact_snapshot_reuse () =
  World.with_world contact_config (fun world ->
      let _, b = contact_scene world ~x:0. ~gap:0.95 ~speed:8. ~contacts:true in
      step world;
      let replace shape =
        Shape.destroy shape;
        Body.set_transform b.body
          (Transform.v ~position:(Vec2.v 0.95 0.) ~angle:0.);
        let shape =
          Shape.create b.body
            (Shape.config ~contact_events:true ~hit_events:true ())
            contact_disk
        in
        Body.set_linear_velocity b.body (Vec2.v (-8.) 0.);
        step world;
        if
          Contact_begin.count world <> 1
          || Contact_end.count world <> 1
          || Contact_hit.count world <> 1
        then failwith "Wrong event counts for contact storage reuse";
        shape
      in
      let shape = replace (replace b.shape) in
      let warmed = snapshot_resizes () in
      let rec churn n shape = if n > 0 then churn (n - 1) (replace shape) in
      churn 20 shape;
      if snapshot_resizes () <> warmed then
        failwith "Stable contact counts reallocated storage");
  expect_count 0

let expect_failed_capture_world world sequence published =
  if World.step_sequence world <> sequence then
    failwith "Event capture failure lost the native advance";
  if snapshot_publications () <> published then
    failwith "Failed capture published a snapshot";
  let reject f =
    match f () with
    | exception Error { kind = Failed_world; _ } -> ()
    | _ -> failwith "A failed world exposed an event snapshot"
  in
  reject (fun () -> Movement.count world);
  reject (fun () -> Sensor_begin.count world);
  reject (fun () -> Contact_begin.count world);
  reject (fun () -> Contact_end.read world);
  reject (fun () ->
      Contact_hit.copy_into world (Contact_hit.create ~capacity:1));
  reject (fun () -> Threshold.count world);
  reject (fun () -> Threshold.copy_into world (Threshold.create ~capacity:1))

let test_contact_allocation_failure () =
  World.with_world contact_config (fun world ->
      let _, b = contact_scene world ~x:0. ~gap:8. ~speed:0. ~contacts:false in
      step world;
      Body.set_transform b.body
        (Transform.v ~position:(Vec2.v 0.95 0.) ~angle:0.);
      Body.set_linear_velocity b.body (Vec2.v (-8.) 0.);
      step world;
      let buffer = Contact_hit.create ~capacity:1 in
      if
        Contact_hit.copy_into world buffer <> Copied 1
        || Contact_begin.count world <> 0
      then failwith "Expected only a hit before the contact allocation fault";
      let previous = Contact_hit.rows buffer in
      (* Both movement banks are warm. The unused hit bank needs storage. *)
      ignore (contact_scene world ~x:10. ~gap:0.95 ~speed:8. ~contacts:false);
      let published = snapshot_publications () in
      fail_snapshot_resize ();
      (match step world with
      | exception Out_of_memory -> ()
      | _ -> failwith "Expected contact capture allocation failure");
      expect_failed_capture_world world 3L published;
      if
        Contact_hit.rows buffer <> previous
        || Contact_hit.step_sequence buffer <> Some 2L
      then failwith "Contact allocation fault changed the earlier caller copy");
  expect_count 0

let test_invalid_contact_view () =
  let expect_fault world view sequence =
    let published = snapshot_publications () in
    use_contact_view view;
    (match step world with
    | exception
        Error { kind = Invalid_native_state; operation = "World.step"; message }
      when message = "Could not resolve a valid contact snapshot." ->
        ()
    | _ -> failwith "Accepted an invalid native contact snapshot");
    expect_failed_capture_world world sequence published
  in
  List.iter
    (fun view ->
      World.with_world contact_config (fun world ->
          ignore (contact_scene world ~x:0. ~gap:0.95 ~speed:8. ~contacts:true);
          expect_fault world view 1L);
      expect_count 0)
    [ Bad_hit; Missing_hit_array ];
  World.with_world contact_config (fun world ->
      let _, b = contact_scene world ~x:0. ~gap:0.95 ~speed:0. ~contacts:true in
      step world;
      Shape.destroy b.shape;
      expect_fault world Retired_hit 2L);
  expect_count 0;
  World.with_world contact_config (fun world ->
      let _, b = contact_scene world ~x:0. ~gap:0.95 ~speed:0. ~contacts:true in
      step world;
      Shape.destroy b.shape;
      step world;
      if Contact_end.count world <> 1 then
        failwith "Missing end event before expiry";
      expect_fault world Expired_end 3L);
  expect_count 0

let test_invalid_transform_buffers () =
  let open Bigarray in
  let buffer = Batch.create ~capacity:2 in
  let tokens = Array1.create int64 c_layout 2 in
  let metadata = Array1.create int64 c_layout 3 in
  let mock capacity x =
    ( capacity,
      Batch.bodies buffer,
      x,
      Batch.y buffer,
      Batch.cosine buffer,
      Batch.sine buffer,
      metadata )
  in
  if not (transform_buffers_valid tokens buffer) then
    failwith "Rejected a valid transform buffer";
  let reject tag tokens buffer =
    if transform_buffers_valid tokens buffer then
      failwith ("Accepted invalid transform buffers: " ^ tag)
  in
  reject "input kind" (Array1.create float64 c_layout 2) buffer;
  reject "input layout" (Array1.create int64 fortran_layout 2) buffer;
  reject "input dimension" (Array2.create int64 c_layout 2 1) buffer;
  reject "length" tokens (mock 2 (Array1.create float32 c_layout 1));
  reject "overflow" tokens (mock ((max_int / 24) + 1) (Batch.x buffer));
  reject "overlap with private metadata" metadata (mock 2 (Batch.x buffer))

let test_transform_failures () =
  let open Bigarray in
  World.with_world config (fun world ->
      let a = Body.create world (Body.config ()) in
      let b = Body.create world (Body.config ~position:(Vec2.v 8. 9.) ()) in
      let buffer = Batch.create ~capacity:17 in
      let pair =
        Array1.of_array int64 c_layout [| Body.token a; Body.token b |]
      in
      let read tokens = Batch.read_into world ~tokens buffer in
      step world;
      if read pair <> Copied 2 then
        failwith "Could not warm native transform storage";
      let before = transform_gets () in
      let previous = Batch.rows buffer in
      let bad = Array1.of_array int64 c_layout [| Body.token a; 0L |] in
      (match read bad with
      | exception Invalid_argument _ -> ()
      | _ -> failwith "Expected a missing token after a valid token");
      if transform_gets () <> before then
        failwith "Read a transform before resolving the whole batch";
      let many = Array1.create int64 c_layout 17 in
      Array1.fill many (Body.token b);
      fail_snapshot_resize ();
      (match read many with
      | exception Out_of_memory -> ()
      | _ -> failwith "Expected an allocation failure during transform staging");
      if
        transform_gets () <> before
        || Batch.rows buffer <> previous
        || Batch.step_sequence buffer <> Some 1L
        || World.step_sequence world <> 1L
      then
        failwith
          "Transform allocation failure changed previous rows or metadata";
      if read many <> Copied 17 then
        failwith "Transform retry failed after allocation failure";
      let warmed = snapshot_resizes () in
      for _ = 1 to 20 do
        if read many <> Copied 17 then failwith "Repeated transform read failed"
      done;
      if snapshot_resizes () <> warmed then
        failwith "Steady transform reads reallocated staging storage";
      let previous = Batch.rows buffer in
      invalidate_transform ();
      (match read pair with
      | exception
          Error
            {
              kind = Invalid_native_state;
              operation = "Transform_buffer.read_into";
              _;
            } ->
          ()
      | _ -> failwith "Bulk read accepted an invalid native pose");
      if
        Batch.rows buffer <> previous
        || Batch.step_sequence buffer <> Some 1L
        || World.step_sequence world <> 1L
      then failwith "Invalid native pose published partial transforms";
      match read pair with
      | exception Error { kind = Failed_world; _ } -> ()
      | _ -> failwith "A transform read succeeded on a failed world");
  expect_count 0

let test_joint_creation_failures () =
  let make_bodies world =
    let a = Body.create world (Body.config ()) in
    let b =
      Body.create world (Body.config ~kind:Dynamic ~position:(Vec2.v 1. 0.) ())
    in
    (a, b)
  in
  let create a b =
    Distance.create ~body_a:a ~body_b:b (Distance.config ())
    |> Distance.to_joint
  in
  World.with_world config (fun world ->
      let a, b = make_bodies world in
      let before = distance_creates () in
      fail_registry_reserve ();
      (match create a b with
      | exception Out_of_memory -> ()
      | _ -> failwith "Expected joint registry allocation failure");
      if distance_creates () <> before then
        failwith "Joint creation ran without reserved registry space";
      joint_fault Return_null;
      (match create a b with
      | exception
          Error
            {
              kind = Native_creation_failed;
              operation = "Joint.Distance.create";
              _;
            } ->
          ()
      | _ -> failwith "Did not reject a null native distance joint");
      let joint = create a b in
      if Joint.find world (Joint.token joint) = None then
        failwith "A valid create after failure did not register";
      let doomed = Body.create world (Body.config ()) in
      Body.destroy doomed;
      let created = distance_creates () in
      (match create a doomed with
      | exception Invalid_argument _ -> ()
      | _ -> failwith "Accepted a stale second body for a joint");
      if distance_creates () <> created then
        failwith "Native creation ran with a stale second body");
  expect_count 0;
  World.with_world config (fun world ->
      let a, b = make_bodies world in
      let first = create a b in
      joint_fault Return_previous;
      (match create a b with
      | exception
          Error
            {
              kind = Invalid_native_state;
              operation = "Joint.Distance.create";
              _;
            } ->
          ()
      | _ -> failwith "Accepted an already registered joint ID");
      match Joint.bodies first with
      | exception Error { kind = Failed_world; _ } -> ()
      | _ -> failwith "The world kept running after joint ID collision");
  expect_count 0

let joint_event_scene world x =
  let a = Body.create world (Body.config ~position:(Vec2.v x 0.) ()) in
  let b =
    Body.create world
      (Body.config ~kind:Dynamic ~position:(Vec2.v (x +. 1.) 0.) ())
  in
  ignore
    (Shape.create b (Shape.config ())
       (Geometry.circle ~center:Vec2.zero ~radius:0.25));
  let joint =
    Distance.create ~body_a:a ~body_b:b (Distance.config ())
    |> Distance.to_joint
  in
  (joint, last_joint_key ())

let test_joint_event_buffer_layout () =
  let open Bigarray in
  let buffer = Threshold.create ~capacity:2 in
  let metadata = Array1.create int64 c_layout 3 in
  let mock capacity joints = (capacity, joints, metadata) in
  if not (joint_event_buffer_valid buffer) then
    failwith "Rejected a valid joint event buffer";
  let reject tag buffer =
    if joint_event_buffer_valid buffer then
      failwith ("Accepted invalid joint event buffer: " ^ tag)
  in
  reject "kind" (mock 2 (Array1.create int32 c_layout 2));
  reject "layout" (mock 2 (Array1.create int64 fortran_layout 2));
  reject "dimension" (mock 2 (Array2.create int64 c_layout 2 1));
  reject "length" (mock 2 (Array1.create int64 c_layout 1));
  reject "overflow" (mock max_int (Threshold.joints buffer));
  reject "metadata" (2, Threshold.joints buffer, Array1.create int64 c_layout 2)

let test_joint_event_order_and_reuse () =
  World.with_world sensor_config (fun world ->
      let unused, _ = joint_event_scene world 0. in
      let a, key_a = joint_event_scene world 8. in
      Joint.destroy unused;
      let b, key_b = joint_event_scene world 16. in
      (* B takes a lower native slot despite a higher binding token. *)
      Joint.set_force_threshold a (Some 0.);
      Joint.set_force_threshold b (Some 0.);
      use_joint_event_view Record_joint_events;
      step world;
      let rows = Threshold.read world in
      if Array.length rows <> 2 then
        failwith "Wrong count for native joint order fixture";
      let token key =
        if key = key_a then Joint.token a
        else if key = key_b then Joint.token b
        else failwith "Unrecognized native joint ID in fixture"
      in
      Array.iteri
        (fun i (row : Threshold.row) ->
          if row.joint_token <> token (joint_event_key i) then
            failwith "Joint snapshot did not preserve native order")
        rows;
      if rows.(0).joint_token <> Joint.token b then
        failwith "Fixture did not reuse the lower native slot";
      step world;
      let warmed = snapshot_resizes () in
      for _ = 1 to 20 do
        step world;
        if Threshold.count world <> 2 then failwith "Lost a steady joint event"
      done;
      if snapshot_resizes () <> warmed then
        failwith "Steady joint captures reallocated storage");
  expect_count 0

let test_joint_event_capture_failure () =
  World.with_world sensor_config (fun world ->
      let joint, _ = joint_event_scene world 0. in
      (* Warm both movement banks and only one joint bank. *)
      step world;
      if Movement.count world <> 1 || Threshold.count world <> 0 then
        failwith "Expected only movement on the first warm-up step";
      Joint.set_force_threshold joint (Some 0.);
      step world;
      if Movement.count world <> 1 then
        failwith "The second movement bank did not warm up";
      let buffer = Threshold.create ~capacity:1 in
      if Threshold.copy_into world buffer <> Copied 1 then
        failwith "Missing joint event before resize fault";
      let previous = Threshold.rows buffer in
      let published = snapshot_publications () in
      fail_snapshot_resize ();
      (match step world with
      | exception Out_of_memory -> ()
      | _ -> failwith "Expected joint event allocation failure");
      expect_failed_capture_world world 3L published;
      if
        Threshold.rows buffer <> previous
        || Threshold.step_sequence buffer <> Some 2L
      then failwith "Joint allocation failure changed the earlier copy");
  expect_count 0;
  let expect_invalid_view world view sequence =
    let published = snapshot_publications () in
    use_joint_event_view view;
    (match step world with
    | exception
        Error { kind = Invalid_native_state; operation = "World.step"; message }
      when message = "Could not resolve a valid joint event snapshot." ->
        ()
    | _ -> failwith "Accepted an invalid joint event view");
    expect_failed_capture_world world sequence published
  in
  World.with_world sensor_config (fun world ->
      let joint, _ = joint_event_scene world 0. in
      Joint.set_force_threshold joint (Some 0.);
      use_joint_event_view Record_joint_events;
      step world;
      Joint.destroy joint;
      let replacement, _ = joint_event_scene world 8. in
      Joint.set_force_threshold replacement (Some 0.);
      expect_invalid_view world Replay_joint_event 2L);
  expect_count 0;
  World.with_world sensor_config (fun world ->
      expect_invalid_view world Missing_joint_events 1L);
  expect_count 0

let query_circle world x =
  let body = Body.create world (Body.config ~position:(Vec2.v x 0.) ()) in
  let shape =
    Shape.create body (Shape.config ())
      (Geometry.circle ~center:Vec2.zero ~radius:0.5)
  in
  (Shape.token shape, last_circle_key ())

let query_ray world buffer =
  Query.cast_ray_into world ~origin:Vec2.zero ~translation:(Vec2.v 40. 0.)
    buffer

let query_overlap world buffer =
  Query.overlap_aabb_into world ~lower:(Vec2.v (-1.) (-1.))
    ~upper:(Vec2.v 40. 1.) buffer

let test_native_queries () =
  World.with_world sensor_config (fun world ->
      let shapes =
        List.init 4 (fun i -> query_circle world [| 7.; 0.; 3.; 3. |].(i))
      in
      let token key =
        fst (List.find (fun (_, native) -> native = key) shapes)
      in
      let native_rows () =
        Array.init (query_row_count ()) (fun i ->
            let key, f = query_row i in
            Query.
              {
                shape_token = token key;
                point = Vec2.v f.(0) f.(1);
                normal = Vec2.v f.(2) f.(3);
                fraction = f.(4);
              })
      in
      let compare_hit (a : Query.hit) (b : Query.hit) =
        let compare_fraction = Float.compare a.fraction b.fraction in
        if compare_fraction = 0 then Int64.compare a.shape_token b.shape_token
        else compare_fraction
      in
      let compare_cast actual =
        let expected = native_rows () in
        Array.sort compare_hit expected;
        if actual <> expected then
          failwith "Sorted cast rows differ from native results"
      in
      let hits = Hits.create ~capacity:4 in
      use_query_view Record_query;
      if query_ray world hits <> Copied 4 then
        failwith "Wrong native ray fixture count";
      compare_cast (Hits.rows hits);
      use_query_view Record_query;
      let closest =
        Query.cast_ray_closest world ~origin:Vec2.zero
          ~translation:(Vec2.v 40. 0.) ()
      in
      (match native_rows () with
      | [| hit |] when closest = Some hit -> ()
      | _ -> failwith "Closest hit did not match Box2D");
      use_query_view Record_query;
      let proxy = Geometry.circle ~center:Vec2.zero ~radius:0.25 in
      if
        Query.cast_shape_into world ~origin:Vec2.zero
          ~translation:(Vec2.v 40. 0.) proxy hits
        <> Copied 4
      then failwith "Wrong native shape cast fixture count";
      compare_cast (Hits.rows hits);
      use_query_view Record_query;
      let overlaps = Overlaps.create ~capacity:4 in
      if query_overlap world overlaps <> Copied 4 then
        failwith "Wrong native overlap fixture count";
      let tokens =
        Array.init (query_row_count ()) (fun i -> token (fst (query_row i)))
      in
      Array.sort Int64.compare tokens;
      if Overlaps.rows overlaps <> tokens then
        failwith "Sorted AABB candidates differ from native results");
  expect_count 0

let test_invalid_query_buffers () =
  let open Bigarray in
  let buffer = Hits.create ~capacity:2 in
  let metadata = Array1.create int64 c_layout 3 in
  let mock capacity fractions =
    ( capacity,
      Hits.shapes buffer,
      Hits.point_x buffer,
      Hits.point_y buffer,
      Hits.normal_x buffer,
      Hits.normal_y buffer,
      fractions,
      metadata )
  in
  if
    not
      (query_buffer_valid true buffer
      && query_buffer_valid false (Overlaps.create ~capacity:2))
  then failwith "Rejected a valid query buffer";
  let reject tag buffer =
    if query_buffer_valid true buffer then
      failwith ("Accepted invalid query buffer: " ^ tag)
  in
  reject "family" (Overlaps.create ~capacity:2);
  reject "kind" (mock 2 (Array1.create int64 c_layout 2));
  reject "layout" (mock 2 (Array1.create float32 fortran_layout 2));
  reject "dimension" (mock 2 (Array2.create float32 c_layout 2 1));
  reject "length" (mock 2 (Array1.create float32 c_layout 1));
  reject "overflow" (mock max_int (Hits.fractions buffer))

let test_query_allocation_failure () =
  World.with_world sensor_config (fun world ->
      ignore (query_circle world 1.5);
      let hits = Hits.create ~capacity:17 in
      if query_ray world hits <> Copied 1 then
        failwith "Missing initial hit before query fault";
      let old = Hits.rows hits in
      for i = 1 to 16 do
        ignore (query_circle world (1.5 +. (float i *. 2.)))
      done;
      step world;
      fail_snapshot_resize ();
      (match query_ray world hits with
      | exception Out_of_memory -> ()
      | _ -> failwith "Expected collector growth failure after a valid prefix");
      if
        Hits.rows hits <> old
        || Hits.step_sequence hits <> None
        || World.step_sequence world <> 1L
      then failwith "Failed ray query changed the earlier result";
      if query_ray world hits <> Copied 17 then
        failwith "Could not retry the ray query after OOM";
      let overlaps = Overlaps.create ~capacity:17 in
      fail_snapshot_resize ();
      (match query_overlap world overlaps with
      | exception Out_of_memory -> ()
      | _ -> failwith "Expected overlap collector allocation failure");
      if Overlaps.length overlaps <> 0 || Overlaps.world_token overlaps <> None
      then failwith "Failed overlap changed the destination";
      if query_overlap world overlaps <> Copied 17 then
        failwith "Could not retry the overlap after OOM";
      let warm = snapshot_resizes () in
      for _ = 1 to 20 do
        if
          query_ray world hits <> Copied 17
          || query_overlap world overlaps <> Copied 17
        then failwith "Lost a warmed query result"
      done;
      if snapshot_resizes () <> warm then
        failwith "Steady queries grew their collectors");
  expect_count 0

let test_query_invariant_failure () =
  List.iter
    (fun view ->
      World.with_world sensor_config (fun world ->
          ignore (query_circle world 2.);
          let buffer = Hits.create ~capacity:2 in
          if query_ray world buffer <> Copied 1 then
            failwith "Missing initial query result";
          let previous = Hits.rows buffer in
          ignore (query_circle world 4.);
          use_query_view view;
          (match query_ray world buffer with
          | exception
              Error
                {
                  kind = Invalid_native_state;
                  operation = "Query.cast_ray_into";
                  _;
                } ->
              ()
          | _ -> failwith "Accepted a corrupted native query hit");
          if Hits.rows buffer <> previous || World.step_sequence world <> 0L
          then
            failwith
              "Corrupted query published partial results or changed the \
               sequence";
          match query_ray world buffer with
          | exception Error { kind = Failed_world; _ } -> ()
          | _ -> failwith "Corrupt native query did not fail the world");
      expect_count 0)
    [ Bad_query_id; Bad_query_fraction ]

let debug_capture world capacity =
  match Debug.capture ~capacity world with
  | Captured snapshot -> snapshot
  | Need_capacity _ -> failwith "Unexpected debug capacity refusal"

let test_native_debug_geometry () =
  World.with_world sensor_config (fun world ->
      let body =
        Body.create world (Body.config ~position:(Vec2.v 4. 6.) ~angle:0.5 ())
      in
      ignore
        (Shape.create body (Shape.config ())
           (Geometry.circle ~center:(Vec2.v 0.25 0.5) ~radius:0.75));
      let before = debug_draws () in
      step world;
      if debug_draws () <> before then
        failwith "World.step collected debug geometry";
      use_debug_view Record_debug_circle;
      let snapshot = debug_capture world 1 in
      let x, y, radius, color = debug_circle () in
      if
        Debug.length snapshot <> 1
        || Debug.primitive snapshot 0
           <> Debug.Circle { center = Vec2.v x y; radius; color; solid = true }
      then failwith "Copied circle did not match the native drawing fixture";
      let allocations = snapshot_resizes () in
      use_debug_view Mock_debug_primitives;
      if
        Debug.capture ~capacity:0 world <> Need_capacity 5
        || snapshot_resizes () <> allocations
      then
        failwith "Count-only debug capture allocated stage rows or counted text";
      use_debug_view Mock_debug_primitives;
      let snapshot = debug_capture world 5 in
      let color = 0x12ab34 in
      let vertices =
        List.map
          (fun (x, y) -> Vec2.v x y)
          [ (10., 20.); (10., 22.); (9., 20.) ]
      in
      let expected =
        Debug.
          [
            Polygon { vertices; radius = 0.; solid = false; color };
            Polygon { vertices; radius = 0.125; solid = true; color };
            Circle
              { center = Vec2.v 1. (-2.); radius = 0.5; solid = false; color };
            Transform { position = Vec2.v 10. 20.; cosine = 0.; sine = 1. };
            Point { position = Vec2.v 2. 3.; size = 6.; color };
          ]
      in
      if
        List.init (Debug.length snapshot) (Debug.primitive snapshot) <> expected
      then
        failwith
          "Debug rows lost native order, values, or ownership of vertices");
  expect_count 0

let test_debug_capture_failures () =
  World.with_world sensor_config (fun world ->
      ignore (query_circle world 2.);
      let previous = debug_capture world 1 in
      let row = Debug.primitive previous 0 in
      fail_snapshot_resize ();
      (match Debug.capture ~capacity:1 world with
      | exception Out_of_memory -> ()
      | _ -> failwith "Expected debug collector allocation failure");
      if Debug.primitive previous 0 <> row || World.step_sequence world <> 0L
      then
        failwith "Debug OOM changed the earlier snapshot or advanced the world";
      use_debug_view Bad_debug_polygon;
      (match Debug.capture ~capacity:2 world with
      | exception
          Error { kind = Invalid_native_state; operation = "Debug.capture"; _ }
        ->
          ()
      | _ -> failwith "Accepted an invalid polygon after a valid row");
      step world;
      let current = debug_capture world 1 in
      if
        Debug.primitive current 0 <> row
        || Debug.step_sequence current <> Some 1L
      then failwith "Could not recover after debug collector failure");
  expect_count 0

let () =
  test_gate ();
  test_scope ();
  test_contended_cleanup ();
  test_creation_failure ();
  test_invalid_buffer_layout ();
  test_invalid_contact_buffer_layout ();
  test_snapshot_reuse ();
  test_snapshot_failure ();
  test_snapshot_identity_failure ();
  test_sensor_allocation_failure ();
  test_sensor_identity_failure ();
  test_retained_shape_collision ();
  test_native_contact_order ();
  test_contact_snapshot_reuse ();
  test_contact_allocation_failure ();
  test_invalid_contact_view ();
  test_invalid_transform_buffers ();
  test_transform_failures ();
  test_joint_creation_failures ();
  test_joint_event_buffer_layout ();
  test_joint_event_order_and_reuse ();
  test_joint_event_capture_failure ();
  test_native_queries ();
  test_invalid_query_buffers ();
  test_query_allocation_failure ();
  test_query_invariant_failure ();
  test_native_debug_geometry ();
  test_debug_capture_failures ();
  Gc.full_major ();
  print_endline "World gate and cleanup tests passed"
