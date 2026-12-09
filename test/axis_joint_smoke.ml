open Box2d
module Hinge = Joint.Revolute
module Slider = Joint.Prismatic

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

let body world ?(kind = Body.Static) x y =
  Body.create world (Body.config ~kind ~position:(Vec2.v x y) ())

let dynamic world x y =
  let body = body world ~kind:Dynamic x y in
  ignore (Shape.create body (Shape.config ()) circle);
  body

let tick world count =
  for _ = 1 to count do
    World.step world ~dt:(1. /. 60.) ~substeps:4
  done

let test_validation () =
  List.iter
    (fun (lower_angle, upper_angle) ->
      invalid "Joint.Revolute.limits" (fun () ->
          Hinge.limits ~lower_angle ~upper_angle))
    [ (1., 0.); (-.Float.pi, 0.); (0., Float.pi); (nan, 0.) ];
  invalid "Joint.Revolute.spring" (fun () ->
      Hinge.spring ~hertz:1. ~damping_ratio:0. ~target_angle:4. ());
  invalid "Joint.Revolute.spring" (fun () ->
      Hinge.spring ~hertz:(-1.) ~damping_ratio:0. ());
  invalid "Joint.Revolute.motor" (fun () ->
      Hinge.motor ~speed:0. ~max_torque:(-1.));
  invalid "Joint.Prismatic.limits" (fun () ->
      Slider.limits ~lower_translation:2. ~upper_translation:1.);
  invalid "Joint.Prismatic.limits" (fun () ->
      Slider.limits ~lower_translation:0. ~upper_translation:infinity);
  invalid "Joint.Prismatic.spring" (fun () ->
      Slider.spring ~hertz:1. ~damping_ratio:(-1.) ());
  invalid "Joint.Prismatic.spring" (fun () ->
      Slider.spring ~hertz:1. ~damping_ratio:1. ~target_translation:1e-100 ());
  invalid "Joint.Prismatic.motor" (fun () ->
      Slider.motor ~speed:nan ~max_force:10.)

let test_settings () =
  World.with_world config (fun world ->
      let a = body world 0. 0. and b = dynamic world 2. 0. in
      let hinge =
        Hinge.create ~body_a:a ~body_b:b
          (Hinge.config ~local_frame_a:(frame 0. 0. 0.25)
             ~spring:
               (Hinge.spring ~hertz:3. ~damping_ratio:0.75 ~target_angle:0.5 ())
             ~limits:(Hinge.limits ~lower_angle:(-0.75) ~upper_angle:1.)
             ~motor:(Hinge.motor ~speed:(-2.) ~max_torque:30.)
             ())
      in
      let slider =
        Slider.create ~body_a:b ~body_b:a
          (Slider.config ~local_frame_a:(frame 0.5 0. 0.)
             ~collide_connected:true
             ~spring:
               (Slider.spring ~hertz:4. ~damping_ratio:0.75
                  ~target_translation:(-0.25) ())
             ~limits:
               (Slider.limits ~lower_translation:(-2.5) ~upper_translation:0.5)
             ~motor:(Slider.motor ~speed:(-3.) ~max_force:40.)
             ())
      in
      require
        (Hinge.spring_settings hinge = Some (3., 0.75, 0.5)
        && Hinge.angle_limits hinge = Some (-0.75, 1.)
        && Hinge.motor_settings hinge = Some (-2., 30.)
        && Slider.spring_settings slider = Some (4., 0.75, -0.25)
        && Slider.translation_limits slider = Some (-2.5, 0.5)
        && Slider.motor_settings slider = Some (-3., 40.))
        "Configured joint settings did not round trip";
      let revolute = Hinge.to_joint hinge
      and prismatic = Slider.to_joint slider in
      require
        ((not (Joint.collide_connected revolute))
        && Joint.collide_connected prismatic)
        "Joint collision setting was not applied";
      near ~tolerance:0.004 (-0.25) (Hinge.current_angle hinge);
      near (-2.5) (Slider.current_translation slider);
      let a', b' = Joint.bodies prismatic in
      require
        (Body.equal a' b && Body.equal b' a)
        "Prismatic joint reordered the bodies";
      let single f = Int32.float_of_bits (Int32.bits_of_float f) in
      let bound = single (single 0.99 *. single Float.pi) in
      Hinge.set_limits hinge
        (Some (Hinge.limits ~lower_angle:(-.bound) ~upper_angle:bound));
      Hinge.set_spring hinge
        (Some
           (Hinge.spring ~hertz:4. ~damping_ratio:0.5 ~target_angle:Float.pi ()));
      require
        (Hinge.angle_limits hinge = Some (-.bound, bound)
        && Hinge.spring_settings hinge = Some (4., 0.5, single Float.pi))
        "Native angular bounds did not round trip";
      Hinge.set_limits hinge None;
      Hinge.set_motor hinge None;
      Hinge.set_spring hinge None;
      Slider.set_limits slider None;
      Slider.set_motor slider None;
      Slider.set_spring slider None;
      require
        (Hinge.angle_limits hinge = None
        && Hinge.motor_settings hinge = None
        && Hinge.spring_settings hinge = None
        && Slider.translation_limits slider = None
        && Slider.motor_settings slider = None
        && Slider.spring_settings slider = None)
        "Joint settings did not disable")

let test_hinge_motion () =
  World.with_world config (fun world ->
      let pivot = body world 0. 0. and arm = dynamic world 1. 0. in
      let hinge =
        Hinge.create ~body_a:pivot ~body_b:arm
          (Hinge.config ~local_frame_b:(frame (-1.) 0. 0.)
             ~limits:(Hinge.limits ~lower_angle:(-0.375) ~upper_angle:0.625)
             ~motor:(Hinge.motor ~speed:1.5 ~max_torque:25.)
             ())
      in
      tick world 10;
      near ~tolerance:0.05 1.5 (Hinge.current_speed hinge);
      tick world 120;
      let upper = Hinge.current_angle hinge in
      near ~tolerance:0.02 0.625 upper;
      near ~tolerance:0.05 25. (Hinge.motor_torque hinge);
      let anchor = Transform.apply (Body.transform arm) (Vec2.v (-1.) 0.) in
      near ~tolerance:0.02 0. (Vec2.x anchor);
      near ~tolerance:0.02 0. (Vec2.y anchor);
      Hinge.set_motor hinge (Some (Hinge.motor ~speed:(-1.5) ~max_torque:25.));
      tick world 120;
      let lower = Hinge.current_angle hinge in
      near ~tolerance:0.02 (-0.375) lower;
      Hinge.set_motor hinge None;
      Hinge.set_limits hinge None;
      Hinge.set_spring hinge
        (Some (Hinge.spring ~hertz:4. ~damping_ratio:0.75 ~target_angle:0.25 ()));
      tick world 120;
      let settled = Hinge.current_angle hinge in
      near ~tolerance:0.02 0.25 settled;
      Printf.printf "Hinge lower %.6f, upper %.6f, spring %.6f rad\n" lower
        upper settled)

let test_slider_motion () =
  World.with_world config (fun world ->
      let rail = body world 4. 5. and block = dynamic world 4. 5.5 in
      let local_frame_a = frame 0. 0. (Float.pi /. 2.) in
      let slider =
        Slider.create ~body_a:rail ~body_b:block
          (Slider.config ~local_frame_a ~local_frame_b:local_frame_a
             ~limits:
               (Slider.limits ~lower_translation:(-0.75) ~upper_translation:1.25)
             ~motor:(Slider.motor ~speed:2. ~max_force:50.)
             ())
      in
      near 0.5 (Slider.current_translation slider);
      Body.set_angular_velocity block 2.;
      tick world 8;
      near ~tolerance:0.05 2. (Slider.current_speed slider);
      tick world 120;
      let upper = Slider.current_translation slider in
      near ~tolerance:0.02 1.25 upper;
      near ~tolerance:0.05 50. (Slider.motor_force slider);
      near ~tolerance:0.02 4. (Vec2.x (Body.position block));
      near ~tolerance:0.02 0. (Transform.angle (Body.transform block));
      Slider.set_motor slider (Some (Slider.motor ~speed:(-2.) ~max_force:50.));
      tick world 120;
      let lower = Slider.current_translation slider in
      near ~tolerance:0.02 (-0.75) lower;
      Slider.set_motor slider None;
      Slider.set_limits slider None;
      Slider.set_spring slider
        (Some
           (Slider.spring ~hertz:4. ~damping_ratio:0.75
              ~target_translation:0.375 ()));
      tick world 120;
      let settled = Slider.current_translation slider in
      near ~tolerance:0.02 0.375 settled;
      Printf.printf "Slider lower %.6f, upper %.6f, spring %.6f m\n" lower upper
        settled)

let test_lifetime () =
  World.with_world config (fun world ->
      let a = body world 0. 0.
      and b = dynamic world 1. 0.
      and c = dynamic world 2. 0. in
      let make_hinge a b = Hinge.create ~body_a:a ~body_b:b (Hinge.config ()) in
      let make_slider a b =
        Slider.create ~body_a:a ~body_b:b (Slider.config ())
      in
      let hinge = make_hinge a b and slider = make_slider c a in
      let revolute = Hinge.to_joint hinge
      and prismatic = Slider.to_joint slider in
      let survivor =
        Joint.Distance.create ~body_a:b ~body_b:c (Joint.Distance.config ())
        |> Joint.Distance.to_joint
      in
      let lookup joint = Option.get (Joint.find world (Joint.token joint)) in
      require
        (Option.is_some (Hinge.of_joint (lookup revolute))
        && Option.is_some (Slider.of_joint (lookup prismatic)))
        "Live joint lookup did not preserve the kind";
      require
        (Slider.of_joint revolute = None
        && Hinge.of_joint prismatic = None
        && Joint.Distance.of_joint revolute = None
        && Joint.Distance.of_joint prismatic = None
        && Slider.of_joint survivor = None
        && Hinge.of_joint survivor = None)
        "Joint conversion accepted another kind";
      invalid "Joint.Revolute.create" (fun () -> make_hinge a a);
      World.with_world config (fun other ->
          invalid "Joint.Prismatic.create" (fun () ->
              make_slider b (body other 1. 0.)));
      Domain.join
        (Domain.spawn (fun () ->
             invalid "Joint.Revolute.current_angle" (fun () ->
                 Hinge.current_angle hinge);
             invalid "Joint.Prismatic.set_limits" (fun () ->
                 Slider.set_limits slider None)));
      Body.destroy a;
      require
        (Joint.find world (Joint.token revolute) = None
        && Joint.find world (Joint.token prismatic) = None
        && Option.is_some (Joint.find world (Joint.token survivor)))
        "Mixed joint cascade left invalid joint identities";
      invalid "Joint.Revolute.create" (fun () -> make_hinge b a);
      let replacement = make_slider b c in
      invalid "Joint.Revolute.set_motor" (fun () ->
          Hinge.set_motor hinge (Some (Hinge.motor ~speed:5. ~max_torque:10.)));
      invalid "Joint.Prismatic.set_spring" (fun () ->
          Slider.set_spring slider
            (Some (Slider.spring ~hertz:5. ~damping_ratio:0.5 ())));
      require
        (Slider.motor_settings replacement = None
        && Slider.spring_settings replacement = None)
        "Stale joints affected a replacement";
      Joint.destroy revolute;
      Joint.destroy prismatic;
      Joint.destroy (Slider.to_joint replacement);
      require
        (Option.is_some (Joint.find world (Joint.token survivor)))
        "Explicit destruction closed a separate joint")

let () =
  test_validation ();
  test_settings ();
  test_hinge_motion ();
  test_slider_motion ();
  test_lifetime ();
  Gc.full_major ();
  print_endline "Revolute and prismatic joint tests passed"
