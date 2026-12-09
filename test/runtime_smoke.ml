open Box2d

external hold_gate : unit -> unit = "ocaml_box2d_test_hold_gate"

external drop_gate : unit -> unit = "ocaml_box2d_test_drop_gate"

external live_worlds : unit -> int = "ocaml_box2d_test_live_worlds"

external max_worlds : unit -> int = "ocaml_box2d_test_max_worlds"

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

let () =
  test_gate ();
  test_scope ();
  test_contended_cleanup ();
  test_creation_failure ();
  Gc.full_major ();
  print_endline "World gate and cleanup tests passed"
