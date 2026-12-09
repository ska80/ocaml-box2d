open Box2d
module Hits = Query.Hits
module Overlaps = Query.Overlaps

let require condition message = if not condition then failwith message

let near ?(tolerance = 1e-5) expected actual =
  if not (Float.abs (actual -. expected) <= tolerance) then
    failwith (Printf.sprintf "Expected %.7g, got %.7g" expected actual)

let invalid operation f =
  match f () with
  | exception Invalid_argument message
    when String.starts_with ~prefix:(operation ^ ":") message ->
      ()
  | _ -> failwith ("Expected Invalid_argument from " ^ operation)

let config = World.config ~gravity:Vec2.zero ()

let point x y = Vec2.v x y

let horizontal x = point x 0.

let step world = World.step world ~dt:(1. /. 60.) ~substeps:4

let circle world ?filter x y radius =
  let body = Body.create world (Body.config ~position:(point x y) ()) in
  Shape.create body (Shape.config ?filter ())
    (Geometry.circle ~center:Vec2.zero ~radius)

let ray world buffer =
  Query.cast_ray_into world ~origin:Vec2.zero ~translation:(horizontal 10.)
    buffer

let hit_tokens rows = Array.map (fun (hit : Query.hit) -> hit.shape_token) rows

let test_rays () =
  World.with_world config (fun world ->
      let far = circle world 7. 0. 1. in
      let initial = circle world 0. 0. 1. in
      let near_shape = circle world 3. 0. 1. in
      let tie = circle world 3. 0. 1. in
      let closest =
        Option.get
          (Query.cast_ray_closest world ~origin:Vec2.zero
             ~translation:(horizontal 10.) ())
      in
      require
        (closest.shape_token = Shape.token near_shape
        || closest.shape_token = Shape.token tie)
        "Closest ray did not skip the initial overlap or find the tied hit";
      near 0.2 closest.fraction;
      near 2. (Vec2.x closest.point);
      near (-1.) (Vec2.x closest.normal);
      let buffer = Hits.create ~capacity:4 in
      require
        (Hits.length buffer = 0
        && Hits.world_token buffer = None
        && Hits.step_sequence buffer = None
        && Hits.capacity buffer = 4)
        "Wrong new hit buffer";
      require
        (ray world buffer = Copied 4
        && Hits.world_token buffer = Some (World.token world)
        && Hits.step_sequence buffer = None)
        "Wrong all-hit ray count or pre-step metadata";
      let rows = Hits.rows buffer in
      require
        (hit_tokens rows
        = Array.map Shape.token [| initial; near_shape; tie; far |])
        "Ray hits did not sort by fraction then token";
      require
        (rows.(0).fraction = 0.
        && rows.(0).normal = Vec2.zero
        && rows.(0).point = Vec2.zero)
        "Wrong initial overlap payload";
      near 0.6 rows.(3).fraction;
      require
        (Array.exists (( = ) closest) rows)
        "Closest and all-hit ray payloads differ";
      Array.iteri
        (fun i (hit : Query.hit) ->
          require
            ((Hits.shapes buffer).{i} = hit.shape_token
            && (Hits.fractions buffer).{i} = hit.fraction
            && (Hits.point_x buffer).{i} = Vec2.x hit.point
            && (Hits.normal_x buffer).{i} = Vec2.x hit.normal)
            "Hit column differed from the copied row")
        rows;
      require
        (Query.cast_ray_closest world ~origin:Vec2.zero ~translation:Vec2.zero
           ()
        = None)
        "A zero-length closest ray returned an initial overlap";
      require
        (Query.cast_ray_into world ~origin:Vec2.zero ~translation:Vec2.zero
           buffer
         = Copied 1
        && hit_tokens (Hits.rows buffer) = [| Shape.token initial |])
        "A zero-length all-hit ray lost its initial overlap";
      require
        (Query.cast_ray_closest world ~origin:(point 0. 4.)
           ~translation:(horizontal 10.) ()
        = None)
        "Ray reported a hit off the path")

let test_filters_and_boxes () =
  World.with_world config (fun world ->
      let first = circle world 4. 0. 1. in
      let at_origin = circle world 0. 0. 1. in
      let bits = Int64.min_int in
      let tagged =
        circle world
          ~filter:(Filter.v ~category_bits:bits ~mask_bits:8L ())
          8. 0. 1.
      in
      let box = Overlaps.create ~capacity:3 in
      let all world =
        Query.overlap_aabb_into world ~lower:(point (-2.) (-2.))
          ~upper:(point 10. 2.) box
      in
      require
        (all world = Copied 2
        && Overlaps.rows box = [| Shape.token first; Shape.token at_origin |])
        "AABB candidates did not use default filtering and token order";
      require
        (Query.overlap_aabb_into world ~lower:(point 0.9 0.9)
           ~upper:(point 0.95 0.95) box
         = Copied 1
        && Overlaps.rows box = [| Shape.token at_origin |])
        "AABB did not return a broad-phase candidate at the corner of the \
         circle bounds";
      let filter = Query.filter ~category_bits:8L ~mask_bits:bits () in
      let hit =
        Option.get
          (Query.cast_ray_closest world ~filter ~origin:Vec2.zero
             ~translation:(horizontal 10.) ())
      in
      require
        (hit.shape_token = Shape.token tagged)
        "The cast lost the high category bit";
      require
        (Query.overlap_aabb_into world ~filter ~lower:(point (-2.) (-2.))
           ~upper:(point 10. 2.) box
         = Copied 1
        && Overlaps.rows box = [| Shape.token tagged |])
        "The overlap lost the high category bit";
      let reject = Query.filter ~category_bits:16L ~mask_bits:bits () in
      require
        (Query.cast_ray_closest world ~filter:reject ~origin:Vec2.zero
           ~translation:(horizontal 10.) ()
        = None)
        "The query ignored a shape's mask bits")

let test_shape_casts () =
  World.with_world config (fun world ->
      let initial = circle world 0. 0. 0.5 in
      let target = circle world 5. 0. 0.5 in
      let buffer = Hits.create ~capacity:2 in
      let cast ?angle geometry =
        require
          (Query.cast_shape_into world ?angle ~origin:Vec2.zero
             ~translation:(horizontal 10.) geometry buffer
          = Copied 2)
          "Shape cast did not collect both native hits";
        let rows = Hits.rows buffer in
        require
          (hit_tokens rows = [| Shape.token initial; Shape.token target |]
          && rows.(0).fraction = 0.
          && rows.(0).normal = Vec2.zero)
          "Wrong shape cast order or initial overlap";
        rows.(1).fraction
      in
      near ~tolerance:0.002 0.425
        (cast (Geometry.circle ~center:Vec2.zero ~radius:0.25));
      let box = Geometry.box ~half_width:1. ~half_height:0.25 in
      near ~tolerance:0.002 0.35 (cast box);
      near ~tolerance:0.002 0.425 (cast ~angle:(Float.pi /. 2.) box);
      let a = point 0. (-0.25) and b = point 0. 0.25 in
      near ~tolerance:0.002 0.425
        (cast (Geometry.capsule ~center1:a ~center2:b ~radius:0.25));
      near ~tolerance:0.002 0.45 (cast (Geometry.segment ~point1:a ~point2:b));
      let polygon =
        Geometry.convex_polygon
          [| point (-0.5) (-0.5); point 0.5 (-0.5); point 0. 0.5 |]
      in
      let fraction = cast polygon in
      require
        (fraction > 0.39 && fraction < 0.46)
        "Wrong convex polygon cast fraction";
      require (World.step_sequence world = 0L) "Shape casts advanced the world")

let test_copy_contract () =
  let hit_buffer, hits, box_buffer, tokens =
    World.with_world config (fun world ->
        let shape = circle world 3. 0. 0.5 in
        let short = Hits.create ~capacity:1 in
        let zero = Overlaps.create ~capacity:0 in
        let overlap buffer =
          Query.overlap_aabb_into world ~lower:(point 0. (-1.))
            ~upper:(point 10. 1.) buffer
        in
        require
          (ray world short = Copied 1
          && overlap zero = Need_capacity 1
          && Overlaps.world_token zero = None)
          "Wrong initial query capacity results";
        let old_hit = Hits.rows short in
        let _ = circle world 6. 0. 0.5 in
        step world;
        require
          (ray world short = Need_capacity 2
          && Hits.rows short = old_hit
          && Hits.world_token short = Some (World.token world)
          && Hits.step_sequence short = None)
          "Refused query modified an earlier copy";
        let exact = Hits.create ~capacity:2
        and box = Overlaps.create ~capacity:2 in
        require
          (ray world exact = Copied 2
          && overlap box = Copied 2
          && World.step_sequence world = 1L
          && Hits.step_sequence exact = Some 1L
          && Overlaps.step_sequence box = Some 1L
          && Overlaps.world_token box = Some (World.token world))
          "Query retry lost rows or metadata";
        let previous_hits = Hits.rows exact
        and previous_tokens = Overlaps.rows box in
        Domain.join
          (Domain.spawn (fun () ->
               invalid "Query.cast_ray_into" (fun () -> ray world exact)));
        Shape.destroy shape;
        require
          (Shape.find world (Shape.token shape) = None
          && Hits.rows exact = previous_hits)
          "A caller copy changed after shape destruction";
        require
          (Query.cast_ray_into world ~origin:(point 0. 5.)
             ~translation:(horizontal 10.) short
           = Copied 0
          && Hits.length short = 0
          && Hits.step_sequence short = Some 1L)
          "A successful empty query did not replace metadata";
        World.destroy world;
        invalid "Query.overlap_aabb_into" (fun () -> overlap box);
        (exact, previous_hits, box, previous_tokens))
  in
  Gc.full_major ();
  require
    (Hits.rows hit_buffer = hits && Overlaps.rows box_buffer = tokens)
    "Closing the world changed query copies"

let test_validation () =
  invalid "Query.Hits.create" (fun () -> Hits.create ~capacity:max_int);
  invalid "Query.Overlaps.create" (fun () -> Overlaps.create ~capacity:(-1));
  World.with_world config (fun world ->
      let hits = Hits.create ~capacity:0
      and overlaps = Overlaps.create ~capacity:0 in
      let cast translation =
        Query.cast_ray_into world ~origin:Vec2.zero
          ~translation:(horizontal translation) hits
      in
      List.iter
        (fun translation ->
          invalid "Query.cast_ray_into" (fun () -> cast translation))
        [ 1e-100; 1e-25; 1e30 ];
      let aabb lower upper =
        Query.overlap_aabb_into world ~lower:(horizontal lower)
          ~upper:(horizontal upper) overlaps
      in
      invalid "Query.overlap_aabb_into" (fun () -> aabb 2. 1.);
      invalid "Query.overlap_aabb_into" (fun () -> aabb (-3e38) 3e38);
      let shape radius = Geometry.circle ~center:Vec2.zero ~radius in
      invalid "Query.cast_shape_into" (fun () ->
          Query.cast_shape_into world ~origin:Vec2.zero
            ~translation:(horizontal 1.) (shape 1e30) hits);
      require
        (cast 1. = Copied 0
        && aabb 1. 1. = Copied 0
        && World.step_sequence world = 0L)
        "An invalid query failed the world or advanced time")

let () =
  test_rays ();
  test_filters_and_boxes ();
  test_shape_casts ();
  test_copy_contract ();
  test_validation ();
  Gc.full_major ();
  print_endline "Spatial query tests passed"
