open Box2d
open Bigarray
open Property_support
module Move = Event.Movement
module Bulk = Transform_buffer
module Hits = Query.Hits

type case = { rows : int; capacity : int; shift : int; stride : int }

let generate rng =
  let number n = Random.State.int rng n in
  List.init 40 (fun i ->
      let rows = if i mod 8 = 0 then 0 else 1 + number 16 in
      let capacity =
        match i mod 5 with
        | 0 -> 0
        | 1 -> max 0 (rows - 1)
        | 2 -> rows
        | 3 -> rows + 1
        | _ -> number 20
      in
      { rows; capacity; shift = number 32; stride = 1 + number 6 })

let describe c =
  Printf.sprintf "rows=%d capacity=%d shift=%d stride=%d" c.rows c.capacity
    c.shift c.stride

let config = World.config ~gravity:Vec2.zero ~sleep:false ()

let disk = Geometry.circle ~center:Vec2.zero ~radius:0.25

let shape_config = Shape.config ()

let column a = Array.init (Array1.dim a) (fun i -> a.{i})

let tokens a = Array1.of_array int64 c_layout a

let pose_x i = float ((2 * i) + 1)

let retry ~family ~count ~capacity ~create ~inspect ~copy buffer =
  let previous = inspect buffer in
  if capacity < count then (
    require
      (copy buffer = Need_capacity count)
      (family ^ ": wrong requirement on short capacity");
    require
      (inspect buffer = previous)
      (family ^ ": refused copy changed a column or metadata");
    let exact = create ~capacity:count in
    require
      (copy exact = Copied count)
      (family ^ ": exact capacity retry failed");
    exact)
  else (
    require
      (copy buffer = Copied count)
      (family ^ ": sufficient capacity refused");
    buffer)

let move_state b =
  ( Move.length b,
    Move.world_token b,
    Move.step_sequence b,
    column (Move.bodies b),
    column (Move.x b),
    column (Move.y b),
    column (Move.cosine b),
    column (Move.sine b),
    column (Move.fell_asleep b) )

let bulk_state b =
  ( Bulk.length b,
    Bulk.world_token b,
    Bulk.step_sequence b,
    column (Bulk.bodies b),
    column (Bulk.x b),
    column (Bulk.y b),
    column (Bulk.cosine b),
    column (Bulk.sine b) )

let hit_state b =
  ( Hits.length b,
    Hits.world_token b,
    Hits.step_sequence b,
    column (Hits.shapes b),
    column (Hits.point_x b),
    column (Hits.point_y b),
    column (Hits.normal_x b),
    column (Hits.normal_y b),
    column (Hits.fractions b) )

let test_case { rows; capacity; shift; stride } =
  World.with_world config (fun world ->
      let bodies_and_shapes =
        Array.init rows (fun i ->
            let body =
              Body.create world
                (Body.config ~kind:Dynamic ~position:(Vec2.v (pose_x i) 0.) ())
            in
            let shape = Shape.create body shape_config disk in
            (body, shape))
      in
      let bodies = Array.map fst bodies_and_shapes in
      let shapes = Array.map snd bodies_and_shapes in
      let input_bodies =
        Array.init rows (fun i -> bodies.((shift + (stride * i)) mod rows))
      in
      let input = tokens (Array.map Body.token input_bodies) in
      let move = Move.create ~capacity
      and bulk = Bulk.create ~capacity
      and hits = Hits.create ~capacity in
      let world_token = Some (World.token world) in
      let translation = Vec2.v (float ((2 * rows) + 1)) 0. in
      let ray ~origin = Query.cast_ray_into world ~origin ~translation in
      require
        (Move.copy_into world move = Copied 0)
        "Before-step movement did not give an empty snapshot";
      require
        (ray ~origin:(Vec2.v 0. 4.) hits = Copied 0)
        "Off-path ray did not give an empty snapshot";
      let first =
        if rows > 0 && capacity > 0 then Array1.sub input 0 1 else tokens [||]
      in
      require
        (Bulk.read_into world ~tokens:first bulk = Copied (Array1.dim first))
        "Could not populate the old transform buffer";
      (* Mark every slot, even outside the valid prefix, to detect partial writes. *)
      Array1.fill (Move.bodies move) (-7L);
      Array1.fill (Move.x move) 13.;
      Array1.fill (Move.y move) 14.;
      Array1.fill (Move.cosine move) 15.;
      Array1.fill (Move.sine move) 16.;
      Array1.fill (Move.fell_asleep move) 17l;
      Array1.fill (Bulk.bodies bulk) (-8L);
      Array1.fill (Bulk.x bulk) 21.;
      Array1.fill (Bulk.y bulk) 22.;
      Array1.fill (Bulk.cosine bulk) 23.;
      Array1.fill (Bulk.sine bulk) 24.;
      Array1.fill (Hits.shapes hits) (-9L);
      Array1.fill (Hits.point_x hits) 31.;
      Array1.fill (Hits.point_y hits) 32.;
      Array1.fill (Hits.normal_x hits) 33.;
      Array1.fill (Hits.normal_y hits) 34.;
      Array1.fill (Hits.fractions hits) 35.;
      World.step world ~dt:(1. /. 60.) ~substeps:4;
      let expected = Move.read world in
      require
        (Array.length expected = rows)
        "Awake-body event count differs from fixture size";
      let move =
        retry ~family:"movement" ~count:rows ~capacity ~create:Move.create
          ~inspect:move_state ~copy:(Move.copy_into world) move
      in
      require
        (Move.rows move = expected
        && Move.world_token move = world_token
        && Move.step_sequence move = Some 1L)
        "Movement copy changed order, fields, or metadata";
      if capacity > 0 && rows > 0 then (
        (* Every token in the slice is live. Only overlap makes it invalid. *)
        Array1.fill (Bulk.bodies bulk) (Body.token input_bodies.(0));
        let before = bulk_state bulk in
        let start = shift mod capacity in
        let alias = Array1.sub (Bulk.bodies bulk) start (capacity - start) in
        invalid "Transform_buffer.read_into" (fun () ->
            Bulk.read_into world ~tokens:alias bulk);
        require
          (bulk_state bulk = before)
          "Overlap rejection changed the transform destination");
      let bulk =
        retry ~family:"transform" ~count:rows ~capacity ~create:Bulk.create
          ~inspect:bulk_state
          ~copy:(Bulk.read_into world ~tokens:input)
          bulk
      in
      require
        (Bulk.length bulk = rows
        && Bulk.world_token bulk = world_token
        && Bulk.step_sequence bulk = Some 1L)
        "Transform copy lost metadata";
      Array.iteri
        (fun i (row : Bulk.row) ->
          let expected = input_bodies.(i) in
          let position = Body.position expected in
          require
            (row.body_token = Body.token expected
            && row.x = Vec2.x position
            && row.y = Vec2.y position
            && row.cosine = 1. && row.sine = 0.)
            "Transform copy did not preserve requested body order or pose")
        (Bulk.rows bulk);
      let hits =
        retry ~family:"query" ~count:rows ~capacity ~create:Hits.create
          ~inspect:hit_state ~copy:(ray ~origin:Vec2.zero) hits
      in
      require
        (Hits.length hits = rows
        && Hits.world_token hits = world_token
        && Hits.step_sequence hits = Some 1L)
        "Query copy lost metadata";
      Array.iteri
        (fun i (hit : Query.hit) ->
          let surface = pose_x i -. 0.25 in
          require
            (hit.shape_token = Shape.token shapes.(i)
            && abs_float (hit.fraction -. (surface /. Vec2.x translation))
               < 0.00001
            && abs_float (Vec2.x hit.point -. surface) < 0.00001
            && hit.normal = Vec2.v (-1.) 0.)
            "Ray copy lost geometric order or changed a hit")
        (Hits.rows hits);
      (match Debug.capture ~capacity world with
      | Captured snapshot ->
          require
            (capacity >= rows
            && Debug.length snapshot = rows
            && Debug.step_sequence snapshot = Some 1L)
            "Debug capture accepted the wrong capacity or count"
      | Need_capacity needed -> (
          require
            (capacity < rows && needed = rows)
            "Debug capacity report differs from the shape count";
          match Debug.capture ~capacity:needed world with
          | Captured snapshot ->
              require
                (Debug.length snapshot = rows)
                "Debug exact capacity lost rows"
          | Need_capacity _ ->
              raise (Violation "Debug exact capacity retry failed")));
      require
        (World.step_sequence world = 1L)
        "A capacity retry advanced the world")

let exercise = List.iter test_case

let run seed =
  Property_support.run ~suite:"buffers" ~seed ~generate ~check:exercise
    ~describe
