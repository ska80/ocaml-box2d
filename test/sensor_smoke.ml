open Box2d
module Begin = Event.Sensor_begin
module End = Event.Sensor_end

let require condition message = if not condition then failwith message

let expect_invalid operation f =
  match f () with
  | exception Invalid_argument message
    when String.starts_with ~prefix:(operation ^ ":") message ->
      ()
  | _ -> failwith ("Expected Invalid_argument from " ^ operation)

let tick world = World.step world ~dt:(1. /. 60.) ~substeps:4

let config = World.config ~gravity:Vec2.zero ~sleep:false ()

let disk radius = Geometry.circle ~center:Vec2.zero ~radius

let sensor world ~events =
  let body = Body.create world (Body.config ()) in
  ( body,
    Shape.create body
      (Shape.config ~sensor:true ~sensor_events:events ())
      (disk 2.) )

let visitor world ~x ~events =
  let body =
    Body.create world (Body.config ~kind:Dynamic ~position:(Vec2.v x 0.) ())
  in
  (body, Shape.create body (Shape.config ~sensor_events:events ()) (disk 0.25))

let event sensor visitor =
  Event.
    { sensor_token = Shape.token sensor; visitor_token = Shape.token visitor }

let test_empty_and_flags () =
  expect_invalid "Event.Sensor_begin.create" (fun () ->
      Begin.create ~capacity:max_int);
  expect_invalid "Event.Sensor_end.create" (fun () -> End.create ~capacity:(-1));
  let buffer = End.create ~capacity:0 in
  require
    (End.capacity buffer = 0
    && End.length buffer = 0
    && End.world_token buffer = None
    && End.step_sequence buffer = None)
    "Wrong initial sensor end metadata";
  List.iter
    (fun (sensor_events, visitor_events, expected) ->
      World.with_world config (fun world ->
          ignore (sensor world ~events:sensor_events);
          ignore (visitor world ~x:0.5 ~events:visitor_events);
          require
            (Begin.count world = 0 && End.count world = 0)
            "Sensor events before the first step";
          require
            (End.copy_into world buffer = Copied 0
            && End.world_token buffer = Some (World.token world)
            && End.step_sequence buffer = None)
            "Wrong pre-step copy metadata";
          tick world;
          require
            (Begin.count world = expected)
            "Wrong sensor event flags behavior";
          require
            (End.copy_into world buffer = Copied 0
            && End.step_sequence buffer = Some 1L)
            "A completed empty sensor step lost its sequence"))
    [ (true, false, 0); (false, true, 0); (true, true, 1) ]

let test_destruction () =
  let first, latest, initial, retained =
    World.with_world config (fun world ->
        let sensor_body, sensor_shape = sensor world ~events:true in
        let visitor_body, old_shape = visitor world ~x:0.5 ~events:true in
        let old = event sensor_shape old_shape in
        tick world;
        let first = Begin.create ~capacity:1 in
        require
          (Begin.copy_into world first = Copied 1)
          "Did not capture initial sensor begin";
        require
          (Begin.rows first = [| old |] && Begin.read world = [| old |])
          "Initial sensor tokens differ";
        require
          (Begin.world_token first = Some (World.token world)
          && Begin.step_sequence first = Some 1L)
          "Wrong begin copy metadata";
        Shape.destroy old_shape;
        let replacement =
          Shape.create visitor_body
            (Shape.config ~sensor_events:true ())
            (disk 0.25)
        in
        let new_event = event sensor_shape replacement in
        require
          (new_event.visitor_token <> old.visitor_token)
          "Reused a destroyed shape token";
        require
          (Shape.find world old.visitor_token = None)
          "Retained token resolved as live";
        require
          (Begin.read world = [| old |])
          "Destruction changed the preceding snapshot";
        tick world;
        require
          (Begin.read world = [| new_event |] && End.read world = [| old |])
          "Replacement did not retain old sensor end tokens";
        let empty = End.create ~capacity:0 in
        require
          (End.copy_into world empty = Need_capacity 1)
          "Wrong capacity for sensor end";
        require
          (End.length empty = 0
          && End.world_token empty = None
          && End.step_sequence empty = None)
          "Rejected sensor copy changed its metadata";
        let latest = End.create ~capacity:1 in
        require
          (End.copy_into world latest = Copied 1
          && End.rows latest = End.read world
          && End.step_sequence latest = Some 2L)
          "Exact retry did not copy the same sensor end";
        Body.destroy sensor_body;
        Body.destroy visitor_body;
        require
          (Shape.find world new_event.sensor_token = None
          && Shape.find world new_event.visitor_token = None)
          "Body cascade left a live shape";
        tick world;
        require
          (End.read world = [| new_event |])
          "Sensor end did not retain both destroyed shapes";
        require
          (End.rows latest = [| old |])
          "The next step changed the earlier caller copy";
        require
          (End.copy_into world latest = Copied 1
          && End.step_sequence latest = Some 3L)
          "Copy of cascade end failed";
        Domain.join
          (Domain.spawn (fun () ->
               expect_invalid "Event.Sensor_end.count" (fun () ->
                   End.count world);
               expect_invalid "Event.Sensor_end.copy_into" (fun () ->
                   End.copy_into world latest)));
        tick world;
        require
          (Begin.count world = 0 && End.count world = 0)
          "Retained shapes repeated an old event";
        (first, latest, old, new_event))
  in
  Gc.full_major ();
  require
    (Begin.rows first = [| initial |] && End.rows latest = [| retained |])
    "Closing the world changed caller-owned sensor copies"

let test_native_order () =
  World.with_world config (fun world ->
      let _, sensor_shape = sensor world ~events:true in
      (* Recycle a lower native slot. The new visitor has a higher token but
         the native overlap order places it before the other visitor. *)
      let _, unused = visitor world ~x:8. ~events:true in
      let _, a = visitor world ~x:0.5 ~events:true in
      Shape.destroy unused;
      let _, b = visitor world ~x:(-1.) ~events:true in
      tick world;
      let first = event sensor_shape b and second = event sensor_shape a in
      require
        (Begin.read world = [| first; second |])
        "Sensor begin order differed from native order";
      Shape.destroy b;
      Shape.destroy a;
      tick world;
      require
        (End.read world = [| first; second |])
        "Sensor end order differed from native order")

let test_capacity_retry () =
  World.with_world config (fun world ->
      ignore (sensor world ~events:true);
      ignore (visitor world ~x:0.5 ~events:true);
      tick world;
      let short = Begin.create ~capacity:1 in
      require
        (Begin.copy_into world short = Copied 1)
        "Initial begin copy failed";
      let previous = Begin.rows short in
      ignore (visitor world ~x:(-1.) ~events:true);
      ignore (visitor world ~x:1.4 ~events:true);
      tick world;
      require
        (Begin.copy_into world short = Need_capacity 2)
        "Wrong begin capacity result";
      require
        (Begin.rows short = previous
        && Begin.step_sequence short = Some 1L
        && Begin.world_token short = Some (World.token world))
        "Refused begin copy modified its earlier rows or metadata";
      let exact = Begin.create ~capacity:2 in
      require
        (Begin.copy_into world exact = Copied 2
        && Begin.rows exact = Begin.read world
        && Begin.step_sequence exact = Some 2L
        && World.step_sequence world = 2L)
        "Exact begin retry changed or lost the current snapshot")

let () =
  test_empty_and_flags ();
  test_destruction ();
  test_native_order ();
  test_capacity_retry ();
  Gc.full_major ();
  print_endline "Sensor snapshot tests passed"
