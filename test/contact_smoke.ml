open Box2d
module Begin = Event.Contact_begin
module End = Event.Contact_end
module Hit = Event.Contact_hit

let require condition message = if not condition then failwith message

let expect_invalid operation f =
  match f () with
  | exception Invalid_argument message
    when String.starts_with ~prefix:(operation ^ ":") message ->
      ()
  | _ -> failwith ("Expected Invalid_argument from " ^ operation)

let tick world = World.step world ~dt:(1. /. 60.) ~substeps:4

let config = World.config ~gravity:Vec2.zero ~sleep:false ~continuous:false ()

let disk = Geometry.circle ~center:Vec2.zero ~radius:0.5

let position x = Vec2.v x 1.25

let pair world ~x ?contact_events ?hit_events ?sensor_events ~speed () =
  let fixed = Body.create world (Body.config ~position:(position x) ()) in
  let a = Shape.create fixed (Shape.config ()) disk in
  let moving =
    Body.create world
      (Body.config ~kind:Dynamic ~position:(position (x +. 0.95)) ())
  in
  let b =
    Shape.create moving
      (Shape.config ?contact_events ?hit_events ?sensor_events ())
      disk
  in
  Body.set_linear_velocity moving (Vec2.v (-.speed) 0.);
  (fixed, a, moving, b)

let matching_pair a b token_a token_b =
  let a = Shape.token a and b = Shape.token b in
  (a = token_a && b = token_b) || (a = token_b && b = token_a)

let only_begin world a b =
  match Begin.read world with
  | [| { shape_a_token; shape_b_token } as event |]
    when matching_pair a b shape_a_token shape_b_token ->
      event
  | _ -> failwith "Expected one contact begin with both shape tokens"

let test_flags () =
  expect_invalid "Event.Contact_begin.create" (fun () ->
      Begin.create ~capacity:(-1));
  expect_invalid "Event.Contact_end.create" (fun () ->
      End.create ~capacity:max_int);
  expect_invalid "Event.Contact_hit.create" (fun () ->
      Hit.create ~capacity:max_int);
  List.iter
    (fun (contact_events, hit_events, speed, begins, hits) ->
      World.with_world config (fun world ->
          ignore (pair world ~x:0. ?contact_events ?hit_events ~speed ());
          let empty = Hit.create ~capacity:0 in
          require
            (Begin.count world = 0
            && End.count world = 0
            && Hit.count world = 0
            && Hit.capacity empty = 0
            && Hit.length empty = 0
            && Hit.world_token empty = None
            && Hit.step_sequence empty = None)
            "Wrong initial contact counts or metadata";
          require
            (Hit.copy_into world empty = Copied 0
            && Hit.world_token empty = Some (World.token world)
            && Hit.step_sequence empty = None)
            "Wrong pre-step contact copy metadata";
          tick world;
          require
            (Begin.count world = begins
            && Hit.count world = hits
            && End.count world = 0)
            "Wrong contact or hit count for event flags and impact speed";
          if hits = 0 then
            require
              (Hit.copy_into world empty = Copied 0
              && Hit.step_sequence empty = Some 1L)
              "Wrong metadata for an empty completed contact snapshot"))
    [
      (None, None, 8., 0, 0);
      (Some true, Some false, 8., 1, 0);
      (Some false, Some true, 8., 0, 1);
      (Some true, Some true, 0., 1, 0);
      (Some true, Some true, 8., 1, 1);
    ]

let test_destruction () =
  let initial, latest, old, replacement =
    World.with_world config (fun world ->
        let fixed, a, moving, b =
          pair world ~x:0. ~contact_events:true ~sensor_events:true ~speed:0. ()
        in
        let sensor =
          Shape.create fixed
            (Shape.config ~sensor:true ~sensor_events:true ())
            (Geometry.circle ~center:Vec2.zero ~radius:2.)
        in
        tick world;
        let old = only_begin world a b in
        let initial = Begin.create ~capacity:1 in
        require
          (Begin.copy_into world initial = Copied 1
          && Begin.rows initial = [| old |]
          && Begin.world_token initial = Some (World.token world)
          && Begin.step_sequence initial = Some 1L)
          "Did not copy the initial contact";
        Shape.destroy b;
        Body.set_transform moving
          (Transform.v ~position:(position 0.95) ~angle:0.);
        let c =
          Shape.create moving
            (Shape.config ~contact_events:true ~sensor_events:true ())
            disk
        in
        require
          (Shape.find world (Shape.token b) = None
          && Shape.token b <> Shape.token c
          && Begin.read world = [| old |])
          "Replacement changed the old snapshot or resolved a destroyed shape";
        tick world;
        let replacement = only_begin world a c in
        require
          (End.read world = [| old |]
          && Event.Sensor_end.read world
             = Event.
                 [|
                   {
                     sensor_token = Shape.token sensor;
                     visitor_token = Shape.token b;
                   };
                 |])
          "Contact and sensor end did not retain the same destroyed shape";
        let short = End.create ~capacity:0 in
        require
          (End.copy_into world short = Need_capacity 1
          && End.length short = 0
          && End.world_token short = None
          && End.step_sequence short = None)
          "Short end copy changed its metadata";
        let latest = End.create ~capacity:1 in
        require
          (End.copy_into world latest = Copied 1
          && End.rows latest = [| old |]
          && End.step_sequence latest = Some 2L)
          "Exact end retry did not copy the same contact";
        Body.destroy fixed;
        Body.destroy moving;
        require
          (Shape.find world (Shape.token a) = None
          && Shape.find world (Shape.token c) = None)
          "Body destruction left live shapes";
        tick world;
        require
          (End.read world = [| replacement |] && End.rows latest = [| old |])
          "End after both bodies were destroyed did not keep their shape tokens";
        require
          (End.copy_into world latest = Copied 1
          && End.step_sequence latest = Some 3L)
          "Did not copy the end event for two destroyed shapes";
        tick world;
        require
          (Begin.count world = 0 && End.count world = 0 && Hit.count world = 0)
          "An old contact event repeated";
        (initial, latest, old, replacement))
  in
  Gc.full_major ();
  require
    (Begin.rows initial = [| old |] && End.rows latest = [| replacement |])
    "Closing the world changed caller-owned contact buffers"

let test_live_end () =
  World.with_world config (fun world ->
      let _, a, _, b = pair world ~x:0. ~contact_events:true ~speed:0. () in
      tick world;
      let old = only_begin world a b in
      Shape.set_filter b (Filter.v ~mask_bits:0L ());
      require
        (Begin.read world = [| old |])
        "Changing the filter changed the prior contact";
      tick world;
      require
        (End.read world = [| old |]
        && Option.is_some (Shape.find world (Shape.token b)))
        "Contact end after a filter change did not resolve live shapes")

let test_capacity_retry () =
  World.with_world config (fun world ->
      let _, a, moving, b =
        pair world ~x:0. ~contact_events:true ~hit_events:true ~speed:8. ()
      in
      tick world;
      let begin_buffer = Begin.create ~capacity:1
      and short = Hit.create ~capacity:1 in
      let begin_first = only_begin world a b in
      require
        (Begin.copy_into world begin_buffer = Copied 1
        && Hit.copy_into world short = Copied 1)
        "Did not copy initial begin and hit";
      let previous = Hit.rows short in
      let first = previous.(0) in
      require
        (matching_pair a b first.shape_a_token first.shape_b_token
        && abs_float (first.point_x -. 0.5) < 0.06
        && first.point_y = 1.25
        && (first.normal_x
           = if first.shape_a_token = Shape.token a then 1. else -1.)
        && first.normal_y = 0. && first.approach_speed = 8.)
        "Initial hit payload does not match the controlled collision";
      Body.set_linear_velocity moving Vec2.zero;
      List.iter
        (fun x ->
          ignore
            (pair world ~x ~contact_events:true ~hit_events:true ~speed:8. ()))
        [ 10.; 20. ];
      tick world;
      require
        (Begin.copy_into world begin_buffer = Need_capacity 2
        && Hit.copy_into world short = Need_capacity 2
        && Begin.rows begin_buffer = [| begin_first |]
        && Begin.step_sequence begin_buffer = Some 1L
        && Hit.rows short = previous
        && Hit.step_sequence short = Some 1L
        && Hit.world_token short = Some (World.token world))
        "A refused contact copy changed earlier rows or metadata";
      let begins = Begin.create ~capacity:2 and hits = Hit.create ~capacity:2 in
      require
        (Begin.copy_into world begins = Copied 2
        && Begin.rows begins = Begin.read world
        && Hit.copy_into world hits = Copied 2
        && Hit.rows hits = Hit.read world
        && Hit.world_token hits = Some (World.token world)
        && Hit.step_sequence hits = Some 2L
        && World.step_sequence world = 2L)
        "Capacity retry did not copy the current contact snapshots";
      Domain.join
        (Domain.spawn (fun () ->
             expect_invalid "Event.Contact_begin.count" (fun () ->
                 Begin.count world);
             expect_invalid "Event.Contact_hit.copy_into" (fun () ->
                 Hit.copy_into world hits)));
      World.destroy world;
      expect_invalid "Event.Contact_end.count" (fun () -> End.count world);
      expect_invalid "Event.Contact_hit.copy_into" (fun () ->
          Hit.copy_into world hits))

let () =
  test_flags ();
  test_destruction ();
  test_live_end ();
  test_capacity_retry ();
  Gc.full_major ();
  print_endline "Contact snapshot tests passed"
