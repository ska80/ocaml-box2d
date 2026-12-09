open Box2d
module Movement = Event.Movement

let require condition message = if not condition then failwith message

let expect_invalid operation f =
  match f () with
  | exception Invalid_argument message
    when String.starts_with ~prefix:(operation ^ ":") message ->
      ()
  | _ -> failwith ("Expected Invalid_argument from " ^ operation)

let tick world = World.step world ~dt:(1. /. 60.) ~substeps:4

let add_mover world x =
  let body =
    Body.create world (Body.config ~kind:Dynamic ~position:(Vec2.v x 0.) ())
  in
  ignore
    (Shape.create body (Shape.config ())
       (Geometry.circle ~center:Vec2.zero ~radius:0.5));
  Body.set_linear_velocity body (Vec2.v 1. 0.);
  body

let test_empty () =
  expect_invalid "Event.Movement.create" (fun () ->
      Movement.create ~capacity:(-1));
  expect_invalid "Event.Movement.create" (fun () ->
      Movement.create ~capacity:max_int);
  let buffer = Movement.create ~capacity:0 in
  require
    (Movement.capacity buffer = 0 && Movement.length buffer = 0)
    "Unexpected fresh capacity or length";
  require
    (Movement.world_token buffer = None && Movement.step_sequence buffer = None)
    "Unexpected fresh metadata";
  let world =
    World.with_world (World.config ()) (fun world ->
        require
          (World.step_sequence world = 0L && Movement.count world = 0)
          "Unexpected initial snapshot";
        require
          (Movement.copy_into world buffer = Copied 0)
          "Initial empty copy failed";
        require
          (Movement.world_token buffer = Some (World.token world))
          "Empty copy lost its source";
        require
          (Movement.step_sequence buffer = None)
          "Initial copy had a step sequence";
        tick world;
        require
          (Movement.copy_into world buffer = Copied 0)
          "Stepped empty copy failed";
        require
          (Movement.step_sequence buffer = Some 1L)
          "Completed empty step lost its sequence";
        world)
  in
  require
    (World.step_sequence world = 1L)
    "Closed world lost its diagnostic sequence";
  expect_invalid "Event.Movement.copy_into" (fun () ->
      Movement.copy_into world buffer);
  World.with_world (World.config ()) (fun other ->
      require
        (Movement.copy_into other buffer = Copied 0)
        "Empty copy from a different world failed";
      require
        (Movement.world_token buffer = Some (World.token other)
        && Movement.step_sequence buffer = None)
        "Reusing an empty buffer retained the previous world or sequence")

let test_snapshot_lifetime () =
  let buffer, original =
    World.with_world
      (World.config ~gravity:Vec2.zero ~sleep:false ~workers:2 ()) (fun world ->
        (* Use a fresh world with an awake-set slot replacement. The native
           fixture emits C, B, D, not token or creation order. *)
        let a = add_mover world (-10.) in
        let b = add_mover world 0. in
        let c = add_mover world 10. in
        Body.destroy a;
        let d = add_mover world 20. in
        let first = [| Body.token c; Body.token b; Body.token d |] in
        tick world;
        require (Movement.count world = 3) "Wrong body movement count";
        let buffer = Movement.create ~capacity:3 in
        require (Movement.copy_into world buffer = Copied 3) "Exact copy failed";
        let original = Movement.rows buffer in
        require
          (Array.map (fun (row : Movement.row) -> row.body_token) original
          = first)
          "Movement order changed";
        require
          (original = Movement.read world)
          "Bulk and convenience rows differ";
        Array.iter
          (fun (row : Movement.row) ->
            match Body.find world row.body_token with
            | None -> failwith "A fresh event did not resolve to a body"
            | Some body ->
                let position = Body.position body in
                require
                  (row.x = Vec2.x position && row.y = Vec2.y position)
                  "Wrong event position";
                require
                  (row.cosine = 1. && row.sine = 0. && not row.fell_asleep)
                  "Wrong event rotation or sleep flag")
          original;
        require
          (Movement.step_sequence buffer = Some 1L)
          "Wrong initial step metadata";
        require
          (Movement.world_token buffer = Some (World.token world))
          "Wrong source world";
        Body.set_transform b (Transform.v ~position:(Vec2.v 8. 4.) ~angle:0.5);
        Body.destroy c;
        expect_invalid "World.step" (fun () ->
            World.step world ~dt:0. ~substeps:1);
        require
          (World.step_sequence world = 1L)
          "Invalid step advanced the sequence";
        require
          (Body.find world first.(0) = None)
          "Destroyed body resolved again";
        require
          (Movement.read world = original)
          "A mutation changed the previous snapshot";
        tick world;
        let next = Movement.read world in
        require
          (Array.length next = 2
          && not
               (Array.exists
                  (fun (row : Movement.row) -> row.body_token = first.(0))
                  next))
          "Next step retained movement for a destroyed body";
        let moved =
          Array.find_opt
            (fun (row : Movement.row) -> row.body_token = Body.token b)
            next
        in
        (match moved with
        | Some row ->
            let angle = Transform.angle (Body.transform b) in
            let magnitude_squared =
              (row.cosine *. row.cosine) +. (row.sine *. row.sine)
            in
            require
              (abs_float (atan2 row.sine row.cosine -. angle) < 1e-4
              && abs_float (angle -. 0.5) < 0.001
              && abs_float (magnitude_squared -. 1.) < 1e-4)
              "New snapshot did not copy the native rotated pose"
        | None ->
            failwith "Missing movement after the transformed body's next step");
        require
          (Movement.rows buffer = original
          && Movement.step_sequence buffer = Some 1L)
          "A later step changed the caller's buffer";
        (buffer, original))
  in
  Gc.full_major ();
  require
    (Movement.rows buffer = original && Movement.length buffer = 3)
    "World close changed the caller's buffer"

let test_capacity_retry () =
  World.with_world (World.config ~gravity:Vec2.zero ~sleep:false ())
    (fun world ->
      ignore (add_mover world 0.);
      let small = Movement.create ~capacity:1 in
      let zero = Movement.create ~capacity:0 in
      tick world;
      require
        (Movement.copy_into world small = Copied 1)
        "Failed to fill capacity-one buffer";
      let initial = Movement.rows small in
      ignore (add_mover world 10.);
      ignore (add_mover world 20.);
      tick world;
      require
        (Movement.copy_into world zero = Need_capacity 3)
        "Wrong zero-capacity result";
      require
        (Movement.world_token zero = None && Movement.step_sequence zero = None)
        "Zero capacity changed metadata";
      require
        (Movement.copy_into world small = Need_capacity 3)
        "Wrong required capacity";
      require
        (Movement.rows small = initial
        && Movement.step_sequence small = Some 1L
        && Movement.world_token small = Some (World.token world))
        "A refused copy modified its destination";
      let exact = Movement.create ~capacity:3 in
      require
        (Movement.copy_into world exact = Copied 3)
        "Exact-capacity retry failed";
      require
        (World.step_sequence world = 2L
        && Movement.step_sequence exact = Some 2L)
        "Copy advanced the world";
      require
        (Movement.rows exact = Movement.read world)
        "Retried copy differs from convenience read";
      Domain.spawn (fun () ->
          expect_invalid "Event.Movement.count" (fun () -> Movement.count world);
          expect_invalid "Event.Movement.copy_into" (fun () ->
              Movement.copy_into world exact);
          expect_invalid "World.step_sequence" (fun () ->
              World.step_sequence world))
      |> Domain.join;
      require
        (Movement.rows exact = Movement.read world)
        "Wrong-domain copy changed data")

let test_sleep_flag () =
  World.with_world (World.config ~gravity:Vec2.zero ()) (fun world ->
      let body = Body.create world (Body.config ~kind:Dynamic ()) in
      ignore
        (Shape.create body (Shape.config ())
           (Geometry.circle ~center:Vec2.zero ~radius:0.5));
      let buffer = Movement.create ~capacity:1 in
      let saw_sleep = ref false in
      for _ = 1 to 90 do
        tick world;
        match Movement.copy_into world buffer with
        | Copied 1 when (Movement.fell_asleep buffer).{0} = 1l ->
            require
              (not (Body.is_awake body))
              "Movement flagged sleep while the body was awake";
            saw_sleep := true
        | Copied 1 ->
            require
              ((Movement.fell_asleep buffer).{0} = 0l)
              "Sleep flag was not 0 or 1"
        | Copied 0 -> ()
        | _ -> failwith "Unexpected movement count for one body"
      done;
      require !saw_sleep "The sleep transition had no movement flag";
      require (Movement.count world = 0) "Sleeping body kept emitting movement")

let () =
  test_empty ();
  test_snapshot_lifetime ();
  test_capacity_retry ();
  test_sleep_flag ();
  Gc.full_major ();
  print_endline "Movement snapshot tests passed"
