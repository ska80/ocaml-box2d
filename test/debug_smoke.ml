open Box2d

let require condition message = if not condition then failwith message

let near expected actual =
  if not (Float.abs (actual -. expected) <= 0.003) then
    failwith (Printf.sprintf "Expected %.6g, got %.6g" expected actual)

let at x y point =
  near x (Vec2.x point);
  near y (Vec2.y point)

let invalid operation f =
  match f () with
  | exception Invalid_argument message
    when String.starts_with ~prefix:(operation ^ ":") message ->
      ()
  | _ -> failwith ("Expected Invalid_argument from " ^ operation)

let config = World.config ~gravity:Vec2.zero ~sleep:false ()

let point = Vec2.v

let step world = World.step world ~dt:(1. /. 60.) ~substeps:4

let body world ?(kind = Body.Static) ?(angle = 0.) x y geometry =
  let body =
    Body.create world (Body.config ~kind ~angle ~position:(point x y) ())
  in
  ignore (Shape.create body (Shape.config ()) geometry);
  body

let disk radius = Geometry.circle ~center:Vec2.zero ~radius

let capture ?config world capacity =
  match Debug.capture ?config ~capacity world with
  | Captured snapshot -> snapshot
  | Need_capacity n ->
      failwith (Printf.sprintf "Unexpected debug capacity: %d" n)

let primitives snapshot =
  List.init (Debug.length snapshot) (Debug.primitive snapshot)

let test_geometry_and_ownership () =
  let snapshot, token, before =
    World.with_world config (fun world ->
        let angle = Float.pi /. 2. in
        let circle =
          body world ~angle 3. 4.
            (Geometry.circle ~center:(point 1. 0.) ~radius:0.5)
        in
        let _ =
          body world ~angle (-3.) 2.
            (Geometry.box ~half_width:1. ~half_height:0.5)
        in
        let _ =
          body world 8. 1.
            (Geometry.capsule ~center1:(point (-0.5) 0.) ~center2:(point 0.5 0.)
               ~radius:0.25)
        in
        let _ =
          body world 4. (-3.)
            (Geometry.segment ~point1:(point (-1.) 0.) ~point2:(point 1. 0.))
        in
        List.iter
          (fun capacity ->
            require
              (Debug.capture ~capacity world = Need_capacity 4)
              "Wrong debug capacity requirement")
          [ 0; 3 ];
        let snapshot = capture world 4 in
        let token = World.token world in
        require
          (Debug.world_token snapshot = token
          && Debug.step_sequence snapshot = None
          && Debug.length snapshot = 4
          && World.step_sequence world = 0L)
          "Wrong debug snapshot metadata";
        let rows = primitives snapshot in
        let find predicate = List.find predicate rows in
        (match
           find (function
             | Debug.Circle _ -> true
             | _ -> false)
         with
        | Circle { center; radius; solid; color } ->
            at 3. 5. center;
            near 0.5 radius;
            require
              (solid && color = 0x98fb98)
              "Lost the native fill flag or RGB color"
        | _ -> assert false);
        (match
           find (function
             | Debug.Polygon _ -> true
             | _ -> false)
         with
        | Polygon { vertices; radius; solid; _ } ->
            require
              (List.length vertices = 4 && solid && radius = 0.)
              "Wrong native polygon fields";
            let xs = List.map Vec2.x vertices
            and ys = List.map Vec2.y vertices in
            near (-3.5) (List.fold_left min infinity xs);
            near (-2.5) (List.fold_left max neg_infinity xs);
            near 1. (List.fold_left min infinity ys);
            near 3. (List.fold_left max neg_infinity ys)
        | _ -> assert false);
        (match
           find (function
             | Debug.Capsule _ -> true
             | _ -> false)
         with
        | Capsule { a; b; radius; _ } ->
            at 7.5 1. a;
            at 8.5 1. b;
            near 0.25 radius
        | _ -> assert false);
        (match
           find (function
             | Debug.Line _ -> true
             | _ -> false)
         with
        | Line { a; b; _ } ->
            at 3. (-3.) a;
            at 5. (-3.) b
        | _ -> assert false);
        let bounds =
          capture ~config:(Debug.config ~shapes:false ~bounds:true ()) world 4
        in
        require
          (Debug.length bounds = 4
          && List.for_all
               (function
                 | Debug.Bounds _ -> true
                 | _ -> false)
               (primitives bounds))
          "Shape bounds did not use their own primitive";
        invalid "Debug.capture" (fun () -> Debug.capture ~capacity:(-1) world);
        invalid "Debug.capture" (fun () ->
            Debug.capture ~capacity:max_int world);
        Domain.join
          (Domain.spawn (fun () ->
               invalid "Debug.capture" (fun () ->
                   Debug.capture ~capacity:4 world)));
        step world;
        Body.destroy circle;
        let after = capture world 3 in
        require
          (Debug.length after = 3
          && Debug.step_sequence after = Some 1L
          && primitives snapshot = rows)
          "Destroying a body changed an earlier debug capture";
        World.destroy world;
        invalid "Debug.capture" (fun () -> Debug.capture ~capacity:0 world);
        (snapshot, token, rows))
  in
  Gc.full_major ();
  Domain.join
    (Domain.spawn (fun () ->
         require
           (Debug.world_token snapshot = token
           && Debug.step_sequence snapshot = None
           && primitives snapshot = before)
           "A copy changed after the world closed or on a different domain"))

let test_overlays () =
  World.with_world config (fun world ->
      let empty = capture world 0 in
      require (Debug.length empty = 0) "Empty world produced debug geometry";
      let ground = body world 0. 0. (disk 1.) in
      let _ = body world ~kind:Dynamic 0. 1.8 (disk 1.) in
      let other = body world 4. 0. (disk 0.5) in
      ignore
        (Joint.Weld.create ~body_a:ground ~body_b:other (Joint.Weld.config ()));
      let no_shapes = capture ~config:(Debug.config ~shapes:false ()) world 0 in
      require
        (Debug.length no_shapes = 0)
        "Opting out of shapes produced geometry";
      step world;
      let overlays =
        Debug.config ~shapes:false ~contacts:true ~joints:true
          ~centers_of_mass:true ()
      in
      let rows = primitives (capture ~config:overlays world 32) in
      require
        (List.exists
           (function
             | Debug.Point { size; _ } when size > 0. -> true
             | _ -> false)
           rows)
        "Native contact points were not captured";
      require
        (List.exists
           (function
             | Debug.Polygon { solid = false; _ } -> true
             | _ -> false)
           rows)
        "Native weld outlines were not captured";
      require
        (List.exists
           (function
             | Debug.Transform { cosine; sine; _ } ->
                 Float.abs ((cosine *. cosine) +. (sine *. sine) -. 1.) < 0.001
             | _ -> false)
           rows)
        "Center-of-mass transform was not captured";
      require
        (World.step_sequence world = 1L)
        "Capturing overlays advanced the world")

let () =
  test_geometry_and_ownership ();
  test_overlays ();
  Gc.full_major ();
  print_endline "Debug geometry tests passed"
