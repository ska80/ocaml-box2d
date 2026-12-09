open Box2d

let require condition message = if not condition then failwith message

let near label expected actual =
  if not (abs_float (actual -. expected) <= 1e-4) then
    failwith
      (Printf.sprintf "%s: expected %.8g, got %.8g" label expected actual)

let expect_invalid operation f =
  match f () with
  | exception Invalid_argument message
    when String.starts_with ~prefix:(operation ^ ":") message ->
      ()
  | _ -> failwith ("Expected Invalid_argument from " ^ operation)

let same_material a b =
  Material.friction a = Material.friction b
  && Material.restitution a = Material.restitution b

let same_filter a b =
  Filter.category_bits a = Filter.category_bits b
  && Filter.mask_bits a = Filter.mask_bits b
  && Filter.group_index a = Filter.group_index b

let circle = Geometry.circle ~center:Vec2.zero ~radius:0.5

let box = Geometry.box ~half_width:0.5 ~half_height:0.5

let step world = World.step world ~dt:(1. /. 60.) ~substeps:4

let steps world count =
  for _ = 1 to count do
    step world
  done

let test_configuration () =
  let max_single = Int32.float_of_bits 0x7f7fffffl in
  List.iter
    (fun value ->
      expect_invalid "Material.v" (fun () -> Material.v ~friction:value ());
      expect_invalid "Material.v" (fun () -> Material.v ~restitution:value ()))
    [ nan; infinity; -1.; 1e-300; Float.succ max_single ];
  expect_invalid "Material.v" (fun () -> Material.v ~friction:1e20 ());
  World.with_world (World.config ()) (fun world ->
      let body = Body.create world (Body.config ()) in
      let plain = Shape.create body (Shape.config ()) circle in
      require
        (same_material Material.default (Shape.material plain))
        "Material default differs from Box2D";
      require
        (same_filter Filter.default (Shape.filter plain))
        "Filter default differs from Box2D";
      let material = Material.v ~friction:1.25 ~restitution:1.5 () in
      let filter =
        Filter.v ~category_bits:Int64.min_int ~mask_bits:0xc123_4567_89ab_cdefL
          ~group_index:Int32.min_int ()
      in
      let shape =
        Shape.create body (Shape.config ~material ~filter ()) circle
      in
      require
        (same_material material (Shape.material shape))
        "Creation changed material coefficients";
      require
        (same_filter filter (Shape.filter shape))
        "Creation changed filter bits or group";
      let token = Shape.token shape in
      let replacement =
        Filter.v ~category_bits:0xfedc_ba98_7654_3210L ~mask_bits:Int64.min_int
          ~group_index:Int32.max_int ()
      in
      Shape.set_filter shape replacement;
      require
        (same_filter replacement (Shape.filter shape))
        "Filter setter changed filter bits or group";
      Shape.set_material shape (Material.v ~friction:0. ~restitution:0.5 ());
      near "changed friction" 0. (Material.friction (Shape.material shape));
      near "changed restitution" 0.5
        (Material.restitution (Shape.material shape));
      require
        (same_filter replacement (Shape.filter shape))
        "Material edit changed the filter";
      require
        (Shape.token shape = token && Option.is_some (Shape.find world token))
        "Editing properties changed the shape identity")

let test_density () =
  let capsule =
    Geometry.capsule ~center1:(Vec2.v (-1.) 0.) ~center2:(Vec2.v 1. 0.)
      ~radius:0.25
  in
  let polygon =
    Geometry.convex_polygon [| Vec2.zero; Vec2.v 2. 0.; Vec2.v 0. 2. |]
  in
  let segment = Geometry.segment ~point1:Vec2.zero ~point2:(Vec2.v 1. 0.) in
  World.with_world (World.config ()) (fun world ->
      List.iter
        (fun (geometry, mass) ->
          let body = Body.create world (Body.config ~kind:Dynamic ()) in
          let shape =
            Shape.create body (Shape.config ~sensor:true ()) geometry
          in
          near "initial shape mass" mass (Body.mass body);
          Shape.set_density shape 2.25;
          near "updated density" 2.25 (Shape.density shape);
          near "updated body mass" (2.25 *. mass) (Body.mass body);
          Shape.set_density shape 0.;
          near "zero density" 0. (Shape.density shape);
          near "mass after zero density" 0. (Body.mass body);
          Body.destroy body)
        [
          (circle, Float.pi /. 4.);
          (capsule, 1. +. (Float.pi /. 16.));
          (box, 1.);
          (polygon, 2.);
          (segment, 0.);
        ];
      let body = Body.create world (Body.config ~kind:Dynamic ()) in
      let unit_circle = Geometry.circle ~center:Vec2.zero ~radius:1. in
      let large =
        Shape.create body (Shape.config ~density:6e37 ()) unit_circle
      in
      Shape.set_density large 7e37;
      let light = Shape.create body (Shape.config ()) unit_circle in
      let mass = Body.mass body in
      require
        (mass > 2.1e38 && mass < 2.3e38)
        "Replacing density did not update the body mass";
      List.iter
        (fun density ->
          expect_invalid "Shape.set_density" (fun () ->
              Shape.set_density light density))
        [
          nan;
          infinity;
          -1.;
          1e-300;
          1e-40;
          Int32.float_of_bits 0x7f7fffffl;
          4e37;
        ];
      require
        (Body.mass body = mass && Shape.density light = 1.)
        "Rejected density changed the shape or body mass";
      Shape.set_density large 0.;
      near "mass after removing the heavier contribution" Float.pi
        (Body.mass body))

let make_scene world ~floor_config ~body_config ~geometry ~height =
  let ground =
    Body.create world (Body.config ~position:(Vec2.v 0. (-0.5)) ())
  in
  let floor = Geometry.box ~half_width:10. ~half_height:0.5 in
  let ground_shape = Shape.create ground floor_config floor in
  let moving =
    Body.create world
      (Body.config ~kind:Dynamic ~position:(Vec2.v 0. height) ())
  in
  let moving_shape = Shape.create moving body_config geometry in
  (ground_shape, moving, moving_shape)

let test_filter_response () =
  let floor_bit = Int64.min_int in
  let body_bit = 0x4000_0000_0000_0000L in
  let scene world floor filter =
    make_scene world
      ~floor_config:(Shape.config ~filter:floor ())
      ~body_config:(Shape.config ~filter ()) ~geometry:circle ~height:3.
  in
  let floor = Filter.v ~category_bits:floor_bit ~mask_bits:body_bit () in
  let filter = Filter.v ~category_bits:body_bit ~mask_bits:floor_bit () in
  let config = World.config ~sleep:false () in
  World.with_world config (fun world ->
      let _, body, shape = scene world floor filter in
      steps world 180;
      require
        (abs_float (Vec2.y (Body.position body) -. 0.5) < 0.03)
        "Matching high mask bits did not collide";
      Shape.set_filter shape (Filter.v ~mask_bits:0L ());
      steps world 60;
      require
        (Vec2.y (Body.position body) < -1.)
        "Changing the filter left the contact in place");
  World.with_world config (fun world ->
      let group = Int32.max_int in
      let floor =
        Filter.v ~category_bits:floor_bit ~mask_bits:0L ~group_index:group ()
      in
      let filter =
        Filter.v ~category_bits:body_bit ~mask_bits:0L ~group_index:group ()
      in
      let _, body, _ = scene world floor filter in
      steps world 180;
      require
        (abs_float (Vec2.y (Body.position body) -. 0.5) < 0.03)
        "Positive group did not override empty masks");
  World.with_world config (fun world ->
      let group = Int32.min_int in
      let floor =
        Filter.v ~category_bits:floor_bit ~mask_bits:body_bit ~group_index:group
          ()
      in
      let filter =
        Filter.v ~category_bits:body_bit ~mask_bits:floor_bit ~group_index:group
          ()
      in
      let _, body, _ = scene world floor filter in
      steps world 90;
      require
        (Vec2.y (Body.position body) < -1.)
        "Negative group did not override matching masks")

let test_material_response () =
  let smooth = Shape.config ~material:(Material.v ~friction:0. ()) () in
  World.with_world (World.config ~sleep:false ()) (fun world ->
      let ground, body, shape =
        make_scene world ~floor_config:smooth ~body_config:smooth ~geometry:box
          ~height:3.
      in
      steps world 180;
      Body.set_linear_velocity body (Vec2.v 3. 0.);
      steps world 20;
      near "frictionless sliding velocity" 3.
        (Vec2.x (Body.linear_velocity body));
      Shape.set_material ground Material.default;
      Shape.set_material shape Material.default;
      steps world 20;
      require
        (Vec2.x (Body.linear_velocity body) < 2.)
        "Material edit did not affect an existing contact");
  World.with_world (World.config ()) (fun world ->
      let _, body, shape =
        make_scene world ~floor_config:smooth ~body_config:smooth
          ~geometry:circle ~height:3.
      in
      Shape.set_material shape (Material.v ~friction:0. ~restitution:0.8 ());
      let fastest_up = ref 0. in
      for _ = 1 to 90 do
        step world;
        fastest_up := max !fastest_up (Vec2.y (Body.linear_velocity body))
      done;
      require (!fastest_up > 2.) "Restitution change did not produce a bounce")

let test_access_checks () =
  World.with_world (World.config ()) (fun world ->
      let body = Body.create world (Body.config ()) in
      let shape = Shape.create body (Shape.config ()) circle in
      let reject () =
        expect_invalid "Shape.material" (fun () -> Shape.material shape);
        expect_invalid "Shape.filter" (fun () -> Shape.filter shape);
        expect_invalid "Shape.set_material" (fun () ->
            Shape.set_material shape Material.default);
        expect_invalid "Shape.set_filter" (fun () ->
            Shape.set_filter shape Filter.default);
        expect_invalid "Shape.set_density" (fun () ->
            Shape.set_density shape 2.)
      in
      Domain.join (Domain.spawn reject);
      near "density after wrong-domain calls" 1. (Shape.density shape);
      Shape.destroy shape;
      reject ())

let () =
  test_configuration ();
  test_density ();
  test_filter_response ();
  test_material_response ();
  test_access_checks ();
  Gc.full_major ();
  print_endline "Shape property tests passed"
