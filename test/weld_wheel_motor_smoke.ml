open Box2d
module Weld = Joint.Weld
module Wheel = Joint.Wheel
module Motor = Joint.Motor

let require condition message = if not condition then failwith message

let near ?(tolerance = 0.002) expected actual =
  if not (Float.abs (actual -. expected) <= tolerance) then
    failwith (Printf.sprintf "Expected %.6g, got %.6g" expected actual)

let invalid operation f =
  match f () with
  | exception Invalid_argument message
    when String.starts_with ~prefix:(operation ^ ":") message ->
      ()
  | _ -> failwith ("Expected Invalid_argument from " ^ operation)

let config = World.config ~gravity:Vec2.zero ~sleep:false ()

let frame x y angle = Transform.v ~position:(Vec2.v x y) ~angle

let circle = Geometry.circle ~center:Vec2.zero ~radius:0.5

let body world ?(kind = Body.Static) ?(angle = 0.) x y =
  Body.create world (Body.config ~kind ~angle ~position:(Vec2.v x y) ())

let dynamic world ?angle x y =
  let body = body world ~kind:Dynamic ?angle x y in
  ignore (Shape.create body (Shape.config ()) circle);
  body

let tick world count =
  for _ = 1 to count do
    World.step world ~dt:(1. /. 60.) ~substeps:4
  done

let frame_error a b local_a local_b =
  let a_pose = Body.transform a and b_pose = Body.transform b in
  let pa = Transform.apply a_pose (Transform.position local_a) in
  let pb = Transform.apply b_pose (Transform.position local_b) in
  let radians =
    Transform.angle b_pose +. Transform.angle local_b -. Transform.angle a_pose
    -. Transform.angle local_a
  in
  ( Float.hypot (Vec2.x pa -. Vec2.x pb) (Vec2.y pa -. Vec2.y pb),
    Float.abs radians )

let test_validation () =
  invalid "Joint.Weld.tuning" (fun () ->
      Weld.tuning ~hertz:(-1.) ~damping_ratio:0.);
  invalid "Joint.Weld.tuning" (fun () ->
      Weld.tuning ~hertz:2. ~damping_ratio:nan);
  invalid "Joint.Wheel.spring" (fun () ->
      Wheel.spring ~hertz:0. ~damping_ratio:(-1.));
  invalid "Joint.Wheel.limits" (fun () ->
      Wheel.limits ~lower_translation:0. ~upper_translation:(-1.));
  invalid "Joint.Wheel.motor" (fun () ->
      Wheel.motor ~speed:1. ~max_torque:(-1.));
  invalid "Joint.Motor.velocity" (fun () ->
      Motor.velocity ~linear:(Vec2.v 1e-100 0.) ~angular:0. ~max_force:1.
        ~max_torque:0.);
  invalid "Joint.Motor.velocity" (fun () ->
      Motor.velocity ~linear:Vec2.zero ~angular:0. ~max_force:1.
        ~max_torque:(-1.));
  invalid "Joint.Motor.linear_spring" (fun () ->
      Motor.linear_spring ~hertz:1. ~damping_ratio:0. ~max_force:(-1.));
  invalid "Joint.Motor.angular_spring" (fun () ->
      Motor.angular_spring ~hertz:infinity ~damping_ratio:0. ~max_torque:0.)

let test_settings () =
  World.with_world config (fun world ->
      let a = body world 0. 0. and b = dynamic world 2. 0. in
      let weld =
        Weld.create ~body_a:a ~body_b:b
          (Weld.config
             ~linear:(Weld.tuning ~hertz:2. ~damping_ratio:0.5)
             ~angular:(Weld.tuning ~hertz:3. ~damping_ratio:0.75)
             ())
      in
      require
        (Weld.linear_settings weld = (2., 0.5)
        && Weld.angular_settings weld = (3., 0.75))
        "Weld tuning did not round trip";
      Weld.set_linear_tuning weld (Weld.tuning ~hertz:0. ~damping_ratio:0.);
      Weld.set_angular_tuning weld (Weld.tuning ~hertz:4. ~damping_ratio:1.);
      require
        (Weld.linear_settings weld = (0., 0.)
        && Weld.angular_settings weld = (4., 1.))
        "Weld tuning update changed the wrong channel";
      Joint.destroy (Weld.to_joint weld);
      let wheel =
        Wheel.create ~body_a:a ~body_b:b
          (Wheel.config ~collide_connected:true ())
      in
      require
        (Wheel.spring_settings wheel
         = Some (1., Int32.float_of_bits (Int32.bits_of_float 0.7))
        && Wheel.translation_limits wheel = None
        && Wheel.motor_settings wheel = None
        && Joint.collide_connected (Wheel.to_joint wheel))
        "Wheel did not preserve native defaults";
      Wheel.set_spring wheel (Some (Wheel.spring ~hertz:6. ~damping_ratio:0.5));
      Wheel.set_limits wheel
        (Some (Wheel.limits ~lower_translation:(-2.) ~upper_translation:3.));
      Wheel.set_motor wheel (Some (Wheel.motor ~speed:(-5.) ~max_torque:25.));
      require
        (Wheel.spring_settings wheel = Some (6., 0.5)
        && Wheel.translation_limits wheel = Some (-2., 3.)
        && Wheel.motor_settings wheel = Some (-5., 25.))
        "Wheel settings did not round trip";
      Wheel.set_spring wheel None;
      Wheel.set_limits wheel None;
      Wheel.set_motor wheel None;
      require
        (Wheel.spring_settings wheel = None
        && Wheel.translation_limits wheel = None
        && Wheel.motor_settings wheel = None)
        "Wheel settings did not disable";
      Joint.destroy (Wheel.to_joint wheel);
      let motor =
        Motor.create ~body_a:a ~body_b:b
          (Motor.config
             ~velocity:
               (Motor.velocity ~linear:(Vec2.v 2. (-3.)) ~angular:4.
                  ~max_force:10. ~max_torque:5.)
             ~linear_spring:
               (Motor.linear_spring ~hertz:2. ~damping_ratio:0.5 ~max_force:20.)
             ~angular_spring:
               (Motor.angular_spring ~hertz:3. ~damping_ratio:0.75
                  ~max_torque:8.)
             ())
      in
      require
        (Motor.velocity_settings motor = (Vec2.v 2. (-3.), 4., 10., 5.)
        && Motor.linear_spring_settings motor = (2., 0.5, 20.)
        && Motor.angular_spring_settings motor = (3., 0.75, 8.))
        "Motor settings did not round trip";
      Motor.set_velocity motor
        (Motor.velocity ~linear:Vec2.zero ~angular:(-2.) ~max_force:0.
           ~max_torque:1.);
      Motor.set_linear_spring motor
        (Motor.linear_spring ~hertz:0. ~damping_ratio:0. ~max_force:0.);
      Motor.set_angular_spring motor
        (Motor.angular_spring ~hertz:1. ~damping_ratio:0.25 ~max_torque:2.);
      require
        (Motor.velocity_settings motor = (Vec2.zero, -2., 0., 1.)
        && Motor.linear_spring_settings motor = (0., 0., 0.)
        && Motor.angular_spring_settings motor = (1., 0.25, 2.))
        "Motor updates changed the wrong channel")

let test_weld_motion () =
  World.with_world config (fun world ->
      let a = body world 0. 0. and b = dynamic world 1. 0. in
      let local_frame_a = frame 0.25 0. 0.
      and local_frame_b = frame (-0.75) 0. 0. in
      let weld =
        Weld.create ~body_a:a ~body_b:b
          (Weld.config ~local_frame_a ~local_frame_b ())
      in
      require
        (Weld.linear_settings weld = (0., 0.)
        && Weld.angular_settings weld = (0., 0.))
        "Wrong rigid weld defaults";
      Body.set_linear_velocity b (Vec2.v 3. 4.);
      Body.set_angular_velocity b 5.;
      tick world 120;
      let rigid_m, rigid_rad = frame_error a b local_frame_a local_frame_b in
      near ~tolerance:0.02 0. rigid_m;
      near ~tolerance:0.02 0. rigid_rad;
      Weld.set_linear_tuning weld (Weld.tuning ~hertz:4. ~damping_ratio:1.);
      Weld.set_angular_tuning weld (Weld.tuning ~hertz:3. ~damping_ratio:1.);
      Body.set_transform b (frame 1.8 0.3 0.4);
      tick world 120;
      let soft_m, soft_rad = frame_error a b local_frame_a local_frame_b in
      near ~tolerance:0.02 0. soft_m;
      near ~tolerance:0.02 0. soft_rad;
      Printf.printf
        "Weld frame errors: rigid %.6f m, %.6f rad; soft %.6f m, %.6f rad\n"
        rigid_m rigid_rad soft_m soft_rad)

let test_wheel_motion () =
  World.with_world config (fun world ->
      let a = body world 4. 5. and b = dynamic world 4. 5.5 in
      let wheel =
        Wheel.create ~body_a:a ~body_b:b
          (Wheel.config
             ~local_frame_a:(frame 0. 0. (Float.pi /. 2.))
             ~spring:(Wheel.spring ~hertz:4. ~damping_ratio:0.75)
             ~limits:
               (Wheel.limits ~lower_translation:(-0.5) ~upper_translation:0.75)
             ~motor:(Wheel.motor ~speed:3. ~max_torque:0.25)
             ())
      in
      tick world 1;
      near ~tolerance:0.001 0.25 (Wheel.motor_torque wheel);
      tick world 120;
      let translation () = Vec2.y (Body.position b) -. 5. in
      let suspension = translation () in
      near ~tolerance:0.02 0. suspension;
      near ~tolerance:0.02 3. (Body.angular_velocity b);
      require
        (Float.abs (Transform.angle (Body.transform b)) > 0.4)
        "Wheel motor did not rotate the wheel";
      Wheel.set_spring wheel None;
      let drive force =
        for _ = 1 to 120 do
          Body.apply_force b ~force:(Vec2.v 0. force) ~point:(Body.position b)
            ~wake:true;
          tick world 1
        done;
        translation ()
      in
      let upper = drive 20. in
      let lower = drive (-20.) in
      near ~tolerance:0.02 0.75 upper;
      near ~tolerance:0.02 (-0.5) lower;
      near ~tolerance:0.02 4. (Vec2.x (Body.position b));
      near ~tolerance:0.02 3. (Body.angular_velocity b);
      Printf.printf "Wheel lower %.6f, upper %.6f, spring %.6f m\n" lower upper
        suspension)

let test_motor_motion () =
  World.with_world config (fun world ->
      let a = body world ~angle:(Float.pi /. 2.) 0. 0.
      and b = dynamic world 2. 0. in
      let motor = Motor.create ~body_a:a ~body_b:b (Motor.config ()) in
      Motor.set_velocity motor
        (Motor.velocity ~linear:(Vec2.v 2. (-0.5)) ~angular:1.25 ~max_force:60.
           ~max_torque:30.);
      tick world 120;
      let v = Body.linear_velocity b and speed = Body.angular_velocity b in
      near ~tolerance:0.02 2. (Vec2.x v);
      near ~tolerance:0.02 (-0.5) (Vec2.y v);
      near ~tolerance:0.02 1.25 speed;
      Printf.printf "Motor velocity %.6f, %.6f m/s; angular %.6f rad/s\n"
        (Vec2.x v) (Vec2.y v) speed);
  World.with_world config (fun world ->
      let a = body world ~angle:0.25 2. (-1.)
      and b = dynamic world ~angle:(-0.5) 4. 0. in
      let local_frame_a = frame 0.5 0.25 (-0.5)
      and local_frame_b = frame (-0.25) 0.5 0.375 in
      let motor =
        Motor.create ~body_a:a ~body_b:b
          (Motor.config ~local_frame_a ~local_frame_b ())
      in
      Motor.set_linear_spring motor
        (Motor.linear_spring ~hertz:4. ~damping_ratio:1. ~max_force:200.);
      Motor.set_angular_spring motor
        (Motor.angular_spring ~hertz:4. ~damping_ratio:1. ~max_torque:100.);
      tick world 160;
      let meters, radians = frame_error a b local_frame_a local_frame_b in
      near ~tolerance:0.02 0. meters;
      near ~tolerance:0.02 0. radians;
      Printf.printf "Motor spring frame errors %.6f m, %.6f rad\n" meters
        radians)

let test_lifetime () =
  World.with_world config (fun world ->
      let a = body world 0. 0.
      and b = dynamic world 1. 0.
      and c = dynamic world 2. 0. in
      let weld = Weld.create ~body_a:a ~body_b:b (Weld.config ()) in
      let wheel = Wheel.create ~body_a:b ~body_b:a (Wheel.config ()) in
      let motor = Motor.create ~body_a:c ~body_b:a (Motor.config ()) in
      let survivor =
        Joint.Revolute.create ~body_a:b ~body_b:c (Joint.Revolute.config ())
        |> Joint.Revolute.to_joint
      in
      let w, r, m =
        (Weld.to_joint weld, Wheel.to_joint wheel, Motor.to_joint motor)
      in
      let lookup joint = Option.get (Joint.find world (Joint.token joint)) in
      require
        (Option.is_some (Weld.of_joint (lookup w))
        && Option.is_some (Wheel.of_joint (lookup r))
        && Option.is_some (Motor.of_joint (lookup m)))
        "A token lookup lost a joint kind";
      require
        (Weld.of_joint r = None
        && Wheel.of_joint m = None
        && Motor.of_joint w = None
        && Joint.Revolute.of_joint m = None)
        "A joint conversion accepted a different kind";
      invalid "Joint.Wheel.create" (fun () ->
          Wheel.create ~body_a:a ~body_b:a (Wheel.config ()));
      World.with_world config (fun other ->
          invalid "Joint.Weld.create" (fun () ->
              Weld.create ~body_a:a ~body_b:(body other 0. 0.) (Weld.config ())));
      Domain.join
        (Domain.spawn (fun () ->
             invalid "Joint.Motor.velocity_settings" (fun () ->
                 Motor.velocity_settings motor)));
      Body.destroy a;
      List.iter
        (fun joint ->
          require
            (Joint.find world (Joint.token joint) = None)
            "Mixed joint cascade left a live token";
          Joint.destroy joint)
        [ w; r; m ];
      invalid "Joint.Motor.create" (fun () ->
          Motor.create ~body_a:b ~body_b:a (Motor.config ()));
      let replacement = Motor.create ~body_a:b ~body_b:c (Motor.config ()) in
      let changed =
        Motor.velocity ~linear:Vec2.zero ~angular:5. ~max_force:0.
          ~max_torque:1.
      in
      invalid "Joint.Motor.set_velocity" (fun () ->
          Motor.set_velocity motor changed);
      invalid "Joint.Weld.set_linear_tuning" (fun () ->
          Weld.set_linear_tuning weld (Weld.tuning ~hertz:2. ~damping_ratio:1.));
      invalid "Joint.Wheel.set_spring" (fun () -> Wheel.set_spring wheel None);
      require
        (Motor.velocity_settings replacement = (Vec2.zero, 0., 0., 0.)
        && Option.is_some (Joint.find world (Joint.token survivor)))
        "Stale operations affected a replacement or unrelated joint";
      Joint.destroy (Motor.to_joint replacement))

let () =
  test_validation ();
  test_settings ();
  test_weld_motion ();
  test_wheel_motion ();
  test_motor_motion ();
  test_lifetime ();
  Gc.full_major ();
  print_endline "Weld, wheel, and motor joint tests passed"
