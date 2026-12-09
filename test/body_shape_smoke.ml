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

let circle = Geometry.circle ~center:Vec2.zero ~radius:0.5

let shape_config = Shape.config ()

let step world = World.step world ~dt:(1. /. 60.) ~substeps:4

let require_body world body =
  match Body.find world (Body.token body) with
  | Some found -> require (Body.equal found body) "Body lookup changed identity"
  | None -> failwith "Missing live body"

let require_shape world shape =
  match Shape.find world (Shape.token shape) with
  | Some found ->
      require (Shape.equal found shape) "Shape lookup changed identity"
  | None -> failwith "Missing live shape"

let test_numerics () =
  let max_single = Int32.float_of_bits 0x7f7fffffl in
  List.iter
    (fun radius ->
      expect_invalid "Geometry.circle" (fun () ->
          Geometry.circle ~center:Vec2.zero ~radius))
    [ nan; infinity; 0.; -1.; 1e-300; Float.succ max_single ];
  List.iter
    (fun density ->
      expect_invalid "Shape.config" (fun () -> Shape.config ~density ()))
    [ nan; infinity; -1.; 1e-300; Float.succ max_single ];
  expect_invalid "Body.config" (fun () -> Body.config ~angle:nan ());
  World.with_world (World.config ()) (fun world ->
      let body = Body.create world (Body.config ~kind:Dynamic ()) in
      expect_invalid "Body.set_angular_velocity" (fun () ->
          Body.set_angular_velocity body infinity);
      near "angular velocity after rejection" 0. (Body.angular_velocity body);
      let huge_circle = Geometry.circle ~center:Vec2.zero ~radius:max_single in
      expect_invalid "Shape.create" (fun () ->
          Shape.create body shape_config huge_circle);
      expect_invalid "Shape.create" (fun () ->
          Shape.create body (Shape.config ~density:max_single ()) circle);
      near "mass after rejected circles" 0. (Body.mass body);
      List.iter
        (fun radius ->
          let tiny = Geometry.circle ~center:Vec2.zero ~radius in
          expect_invalid "Shape.create" (fun () ->
              Shape.create body shape_config tiny))
        [ 1e-30; 1e-10 ];
      let far_center =
        Geometry.circle ~center:(Vec2.v max_single 0.) ~radius:0.5
      in
      expect_invalid "Shape.create" (fun () ->
          Shape.create body shape_config far_center);
      let unit_circle = Geometry.circle ~center:Vec2.zero ~radius:1. in
      let heavy = Shape.config ~density:1e38 () in
      let shape = Shape.create body heavy unit_circle in
      let mass = Body.mass body in
      require
        (Float.is_finite mass && mass > 0.)
        "The single circle mass must fit";
      expect_invalid "Shape.create" (fun () ->
          Shape.create body heavy unit_circle);
      require (Body.mass body = mass) "Rejected aggregate changed native mass";
      require_shape world shape)

let test_lifetime () =
  let body, shape =
    World.with_world (World.config ()) (fun world ->
        let body = Body.create world (Body.config ~kind:Dynamic ()) in
        let a = Shape.create body shape_config circle in
        let b = Shape.create body (Shape.config ~density:2. ()) circle in
        require
          (World.token world < Body.token body
          && Body.token body < Shape.token a
          && Shape.token a < Shape.token b)
          "Resource types must share a token sequence";
        require_body world body;
        require_shape world a;
        require_shape world b;
        require (Body.equal body (Shape.body a)) "Wrong shape owner";
        near "density" 2. (Shape.density b);
        require
          (Body.find world (Shape.token a) = None)
          "A shape token resolved as a body";
        require
          (Shape.find world (Body.token body) = None)
          "A body token resolved as a shape";
        World.with_world (World.config ()) (fun other ->
            require
              (Body.find other (Body.token body) = None)
              "Found a foreign body";
            require
              (Shape.find other (Shape.token a) = None)
              "Found a foreign shape");
        let one_mass = Float.pi /. 4. in
        near "two circle masses" (3. *. one_mass) (Body.mass body);
        Shape.destroy a;
        Shape.destroy a;
        near "mass after shape removal" (2. *. one_mass) (Body.mass body);
        require
          (Shape.find world (Shape.token a) = None)
          "Destroyed shape resolved again";
        expect_invalid "Shape.body" (fun () -> Shape.body a);
        require_shape world b;
        let c = Shape.create body shape_config circle in
        require (not (Shape.equal a c)) "Reused a destroyed shape token";
        Body.destroy body;
        Body.destroy body;
        require
          (Body.find world (Body.token body) = None)
          "Destroyed body resolved again";
        List.iter
          (fun shape ->
            require
              (Shape.find world (Shape.token shape) = None)
              "Body destruction left a live shape";
            expect_invalid "Shape.density" (fun () -> Shape.density shape);
            Shape.destroy shape)
          [ b; c ];
        expect_invalid "Body.set_linear_velocity" (fun () ->
            Body.set_linear_velocity body Vec2.zero);
        let next = Body.create world (Body.config ()) in
        require (not (Body.equal body next)) "Reused a destroyed body token";
        (next, Shape.create next shape_config circle))
  in
  Gc.full_major ();
  expect_invalid "Body.position" (fun () -> Body.position body);
  expect_invalid "Shape.body" (fun () -> Shape.body shape);
  require (Body.token body < Shape.token shape) "Closed identities changed";
  Body.destroy body;
  Shape.destroy shape

let test_registry_growth () =
  World.with_world (World.config ()) (fun world ->
      let make i =
        let body =
          Body.create world
            (Body.config ~position:(Vec2.v (3. *. float i) 0.) ())
        in
        (body, Shape.create body shape_config circle)
      in
      let kept = Array.init 128 make in
      for round = 1 to 6 do
        let removed = Array.init 128 (fun i -> make ((round * 256) + i)) in
        Array.iter
          (fun (body, shape) ->
            require_body world body;
            require_shape world shape;
            Body.destroy body)
          removed;
        Array.iter
          (fun (body, shape) ->
            require
              (Body.find world (Body.token body) = None)
              "Removed body survived table churn";
            require
              (Shape.find world (Shape.token shape) = None)
              "Removed shape survived table churn")
          removed;
        Array.iter
          (fun (body, shape) ->
            require_body world body;
            require_shape world shape)
          kept
      done)

let test_wrong_domain () =
  World.with_world (World.config ()) (fun world ->
      let body = Body.create world (Body.config ()) in
      let shape = Shape.create body shape_config circle in
      let body_token = Body.token body in
      let shape_token = Shape.token shape in
      Domain.spawn (fun () ->
          expect_invalid "Body.position" (fun () -> Body.position body);
          expect_invalid "Body.destroy" (fun () -> Body.destroy body);
          expect_invalid "Body.find" (fun () -> Body.find world body_token);
          expect_invalid "Shape.create" (fun () ->
              Shape.create body shape_config circle);
          expect_invalid "Shape.destroy" (fun () -> Shape.destroy shape);
          expect_invalid "Shape.find" (fun () -> Shape.find world shape_token);
          expect_invalid "Shape.token" (fun () -> Shape.token shape))
      |> Domain.join;
      require_body world body;
      require_shape world shape)

let test_motion () =
  World.with_world (World.config ~gravity:Vec2.zero ()) (fun world ->
      let static = Body.create world (Body.config ()) in
      require (Body.kind static = Static) "Default kind was not static";
      Body.set_linear_velocity static (Vec2.v 4. 5.);
      Body.set_angular_velocity static 2.;
      near "static velocity" 0. (Vec2.x (Body.linear_velocity static));
      near "static angular velocity" 0. (Body.angular_velocity static);
      let mover = Body.create world (Body.config ~kind:Kinematic ()) in
      require (Body.kind mover = Kinematic) "Wrong kinematic kind";
      Body.set_transform mover (Transform.v ~position:(Vec2.v 1. 2.) ~angle:0.5);
      near "teleport y" 2. (Vec2.y (Body.position mover));
      near ~tolerance:0.001 "teleport angle" 0.5
        (Transform.angle (Body.transform mover));
      Body.set_linear_velocity mover (Vec2.v 2. 0.);
      Body.set_angular_velocity mover 0.5;
      near "kinematic angular velocity" 0.5 (Body.angular_velocity mover);
      for _ = 1 to 60 do
        step world
      done;
      near ~tolerance:0.01 "kinematic translation" 3.
        (Vec2.x (Body.position mover));
      near ~tolerance:0.01 "kinematic rotation" 1.
        (Transform.angle (Body.transform mover));
      let dynamic =
        Body.create world
          (Body.config ~kind:Dynamic ~position:(Vec2.v 5. 0.) ())
      in
      ignore (Shape.create dynamic shape_config circle);
      require (Body.kind dynamic = Dynamic) "Wrong dynamic kind";
      let mass = Body.mass dynamic in
      near "circle inertia" (mass *. 0.125) (Body.rotational_inertia dynamic);
      Body.update_mass_from_shapes dynamic;
      let point = Body.position dynamic in
      Body.apply_linear_impulse dynamic
        ~impulse:(Vec2.v (2. *. mass) 0.)
        ~point ~wake:true;
      near "velocity after impulse" 2. (Vec2.x (Body.linear_velocity dynamic));
      Body.apply_force dynamic ~force:(Vec2.v (6. *. mass) 0.) ~point ~wake:true;
      step world;
      near "velocity after force" 2.1 (Vec2.x (Body.linear_velocity dynamic)));
  World.with_world
    (World.config ~gravity:(Vec2.v 0. (-9.81)) ~workers:2 ())
    (fun world ->
      let body =
        Body.create world
          (Body.config ~kind:Dynamic ~position:(Vec2.v 0. 10.) ())
      in
      ignore (Shape.create body shape_config circle);
      for _ = 1 to 60 do
        step world
      done;
      near ~tolerance:0.04 "free fall position" 5.095
        (Vec2.y (Body.position body));
      near ~tolerance:0.01 "free fall velocity" (-9.81)
        (Vec2.y (Body.linear_velocity body)))

let test_contacts () =
  let drop ~sensor =
    World.with_world (World.config ~workers:2 ()) (fun world ->
        let floor =
          Body.create world (Body.config ~position:(Vec2.v 0. (-2.)) ())
        in
        let floor_circle = Geometry.circle ~center:Vec2.zero ~radius:2. in
        ignore (Shape.create floor (Shape.config ~sensor ()) floor_circle);
        let ball =
          Body.create world
            (Body.config ~kind:Dynamic ~position:(Vec2.v 0. 3.) ())
        in
        ignore (Shape.create ball shape_config circle);
        for _ = 1 to 180 do
          step world
        done;
        (Vec2.y (Body.position ball), Vec2.y (Body.linear_velocity ball)))
  in
  let y, vy = drop ~sensor:false in
  near ~tolerance:0.03 "resting height" 0.5 y;
  near ~tolerance:0.01 "resting velocity" 0. vy;
  let y, _ = drop ~sensor:true in
  require (y < -2.) "A sensor supplied collision response"

let () =
  test_numerics ();
  test_lifetime ();
  test_registry_growth ();
  test_wrong_domain ();
  test_motion ();
  test_contacts ();
  Gc.full_major ();
  print_endline "Body and circle smoke tests passed"
