open Box2d

let require condition message = if not condition then failwith message

let near ?(tolerance = 1e-4) label expected actual =
  if not (abs_float (actual -. expected) <= tolerance) then
    failwith
      (Printf.sprintf "%s: expected %.8g, got %.8g" label expected actual)

let expect_invalid operation f =
  match f () with
  | exception Invalid_argument message
    when String.starts_with ~prefix:(operation ^ ":") message ->
      ()
  | _ -> failwith ("Expected Invalid_argument from " ^ operation)

let test_invalid_geometry () =
  List.iter
    (fun size ->
      expect_invalid "Geometry.box" (fun () ->
          Geometry.box ~half_width:size ~half_height:1.);
      expect_invalid "Geometry.box" (fun () ->
          Geometry.box ~half_width:1. ~half_height:size))
    [ 0.; -1.; nan; infinity; 1e-300 ];
  expect_invalid "Geometry.box" (fun () ->
      Geometry.box ~half_width:1e-6 ~half_height:1e-6);
  List.iter
    (fun radius ->
      expect_invalid "Geometry.capsule" (fun () ->
          Geometry.capsule ~center1:Vec2.zero ~center2:(Vec2.v 1. 0.) ~radius))
    [ 0.; -1.; nan; infinity; 1e-300 ];
  List.iter
    (fun (a, b) ->
      expect_invalid "Geometry.capsule" (fun () ->
          Geometry.capsule ~center1:a ~center2:b ~radius:0.25);
      expect_invalid "Geometry.segment" (fun () ->
          Geometry.segment ~point1:a ~point2:b))
    [
      (Vec2.zero, Vec2.zero);
      (Vec2.zero, Vec2.v 0.005 0.);
      (Vec2.v 16777216. 0., Vec2.v 16777217. 0.);
    ];
  let check vertices =
    expect_invalid "Geometry.convex_polygon" (fun () ->
        Geometry.convex_polygon vertices)
  in
  check [| Vec2.zero; Vec2.v 1. 1. |];
  check (Array.make (Geometry.max_polygon_vertices + 1) Vec2.zero);
  check [| Vec2.zero; Vec2.v 0. 1.; Vec2.v 1. 0. |];
  check [| Vec2.zero; Vec2.v 1. 0.; Vec2.v 2. 0. |];
  check [| Vec2.zero; Vec2.v 1. 0.; Vec2.zero |];
  check [| Vec2.zero; Vec2.v 1. 1.; Vec2.v 0. 1.; Vec2.v 1. 0. |];
  check [| Vec2.zero; Vec2.v 2. 0.; Vec2.v 1. 0.5; Vec2.v 2. 2.; Vec2.v 0. 2. |];
  check [| Vec2.v 16777216. 0.; Vec2.v 16777217. 0.; Vec2.v 16777216. 1. |]

let test_native_geometry () =
  World.with_world (World.config ()) (fun world ->
      let body = Body.create world (Body.config ~kind:Dynamic ()) in
      let config = Shape.config () in
      let box = Geometry.box ~half_width:1. ~half_height:0.5 in
      let solid = Shape.create body config box in
      near "box mass" 2. (Body.mass body);
      near "box inertia" (10. /. 12.) (Body.rotational_inertia body);
      let shallow =
        Geometry.convex_polygon
          [|
            Vec2.v (-1.) 0.;
            Vec2.v 0. (-0.0001);
            Vec2.v 1. 0.;
            Vec2.v 1. 1.;
            Vec2.v (-1.) 1.;
          |]
      in
      expect_invalid "Shape.create" (fun () -> Shape.create body config shallow);
      let huge = Geometry.box ~half_width:1e10 ~half_height:1e10 in
      expect_invalid "Shape.create" (fun () -> Shape.create body config huge);
      let thick = Geometry.box ~half_width:1e6 ~half_height:1e6 in
      expect_invalid "Shape.create" (fun () ->
          Shape.create body (Shape.config ~density:1e30 ()) thick);
      near "box mass after rejected attachments" 2. (Body.mass body);
      require
        (Body.equal body (Shape.body solid))
        "A rejected attachment changed the registry";
      Shape.destroy solid;
      let massless = Shape.create body (Shape.config ~density:0. ()) box in
      near "zero-density box mass" 0. (Body.mass body);
      Shape.destroy massless;
      let capsule =
        Geometry.capsule ~center1:(Vec2.v (-1.) 0.) ~center2:(Vec2.v 1. 0.)
          ~radius:0.25
      in
      let shape = Shape.create body config capsule in
      near "capsule mass" (1. +. (Float.pi /. 16.)) (Body.mass body);
      Shape.destroy shape;
      let points = [| Vec2.v 2. 0.; Vec2.v 0. 2.; Vec2.zero |] in
      let polygon = Geometry.convex_polygon points in
      Array.fill points 0 (Array.length points) Vec2.zero;
      let shape = Shape.create body config polygon in
      near "copied triangle mass" 2. (Body.mass body);
      Shape.destroy shape;
      near "mass after final shape removal" 0. (Body.mass body))

let test_regular_hulls () =
  let seed = 0xc021 in
  let rng = Random.State.make [| seed |] in
  World.with_world (World.config ()) (fun world ->
      let body = Body.create world (Body.config ~kind:Dynamic ()) in
      for trial = 0 to 63 do
        let count = 3 + (trial mod (Geometry.max_polygon_vertices - 2)) in
        let radius = 0.5 +. Random.State.float rng 1.5 in
        let offset = Random.State.float rng (2. *. Float.pi) in
        let x = Random.State.float rng 6. -. 3. in
        let y = Random.State.float rng 6. -. 3. in
        let angle_step = 2. *. Float.pi /. float count in
        let vertices =
          Array.init count (fun i ->
              let theta = offset +. (float i *. angle_step) in
              Vec2.v (x +. (radius *. cos theta)) (y +. (radius *. sin theta)))
        in
        let geometry = Geometry.convex_polygon vertices in
        let shape = Shape.create body (Shape.config ()) geometry in
        let label =
          Printf.sprintf "regular hull mass (seed %x, trial %d)" seed trial
        in
        near label
          (0.5 *. float count *. radius *. radius *. sin angle_step)
          (Body.mass body);
        Shape.destroy shape
      done)

let test_segment () =
  let floor =
    Geometry.segment ~point1:(Vec2.v (-5.) 0.) ~point2:(Vec2.v 5. 0.)
  in
  World.with_world (World.config ()) (fun world ->
      List.iter
        (fun kind ->
          let body = Body.create world (Body.config ~kind ()) in
          let shape = Shape.create body (Shape.config ~density:3. ()) floor in
          near "segment mass" 0. (Body.mass body);
          require
            (Body.equal body (Shape.body shape))
            "Segment attached to the wrong body";
          Body.destroy body)
        [ Static; Kinematic; Dynamic ];
      let ground = Body.create world (Body.config ()) in
      ignore (Shape.create ground (Shape.config ()) floor);
      let body =
        Body.create world
          (Body.config ~kind:Dynamic ~position:(Vec2.v 0. 3.) ())
      in
      ignore
        (Shape.create body (Shape.config ())
           (Geometry.box ~half_width:0.5 ~half_height:0.5));
      for _ = 1 to 180 do
        World.step world ~dt:(1. /. 60.) ~substeps:4
      done;
      near ~tolerance:0.03 "box resting height" 0.5
        (Vec2.y (Body.position body));
      near ~tolerance:0.01 "box resting speed" 0.
        (Vec2.y (Body.linear_velocity body)))

let () =
  test_invalid_geometry ();
  test_native_geometry ();
  test_regular_hulls ();
  test_segment ();
  Gc.full_major ();
  print_endline "Geometry smoke tests passed"
