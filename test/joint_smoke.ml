open Box2d
module Distance = Joint.Distance

let require condition message = if not condition then failwith message

let near ?(tolerance = 0.001) expected actual =
  if not (Float.abs (actual -. expected) <= tolerance) then
    failwith (Printf.sprintf "Expected %.6g, got %.6g" expected actual)

let invalid operation f =
  match f () with
  | exception Invalid_argument message
    when String.starts_with ~prefix:(operation ^ ":") message ->
      ()
  | _ -> failwith ("Expected Invalid_argument from " ^ operation)

let config = World.config ~gravity:Vec2.zero ~sleep:false ()

let tick world = World.step world ~dt:(1. /. 60.) ~substeps:4

let frame x y angle = Transform.v ~position:(Vec2.v x y) ~angle

let circle = Geometry.circle ~center:Vec2.zero ~radius:0.5

let body world kind x =
  Body.create world (Body.config ~kind ~position:(Vec2.v x 0.) ())

let dynamic world x =
  let body = body world Body.Dynamic x in
  ignore (Shape.create body (Shape.config ()) circle);
  body

let join a b = Distance.create ~body_a:a ~body_b:b (Distance.config ())

let test_validation () =
  List.iter
    (fun rest_length ->
      invalid "Joint.Distance.config" (fun () ->
          Distance.config ~rest_length ()))
    [ nan; infinity; 0.; -1.; 0.004; 100_001. ];
  invalid "Joint.Distance.limits" (fun () ->
      Distance.limits ~min_length:2. ~max_length:1.);
  invalid "Joint.Distance.limits" (fun () ->
      Distance.limits ~min_length:0.004 ~max_length:1.);
  invalid "Joint.Distance.spring" (fun () ->
      Distance.spring ~hertz:(-1.) ~damping_ratio:0. ());
  invalid "Joint.Distance.spring" (fun () ->
      Distance.spring ~hertz:1. ~damping_ratio:infinity ());
  invalid "Joint.Distance.spring" (fun () ->
      Distance.spring ~hertz:1. ~damping_ratio:1. ~force_range:(2., 1.) ());
  invalid "Joint.Distance.motor" (fun () ->
      Distance.motor ~speed:1e-90 ~max_force:1.);
  invalid "Joint.Distance.motor" (fun () ->
      Distance.motor ~speed:1. ~max_force:(-1.));
  World.with_world config (fun world ->
      let a = body world Static 0. and b = dynamic world 1. in
      invalid "Joint.Distance.create" (fun () -> join a a);
      World.with_world config (fun other ->
          let foreign = dynamic other 1. in
          invalid "Joint.Distance.create" (fun () -> join a foreign));
      Body.destroy b;
      invalid "Joint.Distance.create" (fun () -> join a b);
      invalid "Joint.Distance.create" (fun () -> join b a);
      let c = dynamic world 1. in
      let joint = join a c in
      let common = Distance.to_joint joint in
      Domain.join
        (Domain.spawn (fun () ->
             invalid "Joint.Distance.create" (fun () -> join a c);
             invalid "Joint.Distance.rest_length" (fun () ->
                 Distance.rest_length joint);
             invalid "Joint.destroy" (fun () -> Joint.destroy common);
             invalid "Joint.token" (fun () -> Joint.token common)));
      invalid "Joint.Distance.set_rest_length" (fun () ->
          Distance.set_rest_length joint 100_001.);
      near 1. (Distance.rest_length joint);
      Distance.set_rest_length joint 0.005;
      near ~tolerance:1e-8 0.005 (Distance.rest_length joint);
      Distance.set_rest_length joint 100_000.;
      near 100_000. (Distance.rest_length joint))

let test_frames_and_settings () =
  World.with_world config (fun world ->
      let a = body world Static 0. and b = dynamic world 2. in
      let spring =
        Distance.spring ~hertz:3. ~damping_ratio:0.75 ~force_range:(-20., 30.)
          ()
      in
      let limits = Distance.limits ~min_length:1. ~max_length:3. in
      let motor = Distance.motor ~speed:(-2.) ~max_force:50. in
      let joint =
        Distance.create ~body_a:a ~body_b:b
          (Distance.config ~local_frame_a:(frame 0.25 0. 0.2)
             ~local_frame_b:(frame (-0.25) 0. (-0.3)) ~rest_length:2. ~spring
             ~limits ~motor ())
      in
      let common = Distance.to_joint joint in
      let first, second = Joint.bodies common in
      require
        (Body.equal first a && Body.equal second b)
        "Wrong joint body order";
      require
        (not (Joint.collide_connected common))
        "Wrong native collision default";
      Joint.set_collide_connected common true;
      require
        (Joint.collide_connected common)
        "Did not allow connected bodies to collide";
      let frame_a = Joint.local_frame_a common
      and frame_b = Joint.local_frame_b common in
      near 0.25 (Vec2.x (Transform.position frame_a));
      near (-0.25) (Vec2.x (Transform.position frame_b));
      (* Compare to the scalar path through the same native rotation helpers. *)
      let native_angle angle =
        let sample = Body.create world (Body.config ~angle ()) in
        let observed = Transform.angle (Body.transform sample) in
        Body.destroy sample;
        observed
      in
      require
        (Transform.angle frame_a = native_angle 0.2
        && Transform.angle frame_b = native_angle (-0.3))
        "Frame rotations differed from scalar Box2D rotations";
      near 1.5 (Distance.current_length joint);
      Joint.set_local_frame_a common (frame 0.5 0. 0.);
      Joint.set_local_frame_b common (frame 0.25 0. 0.);
      near 1.75 (Distance.current_length joint);
      require
        (Distance.spring_settings joint = Some (3., 0.75, -20., 30.)
        && Distance.length_limits joint = Some (1., 3.)
        && Distance.motor_settings joint = Some (-2., 50.))
        "Wrong native distance settings";
      Distance.set_spring joint None;
      Distance.set_motor joint None;
      Distance.set_limits joint None;
      require
        (Distance.spring_settings joint = None
        && Distance.motor_settings joint = None
        && Distance.length_limits joint = None)
        "Distance settings did not disable";
      Distance.set_spring joint
        (Some (Distance.spring ~hertz:5. ~damping_ratio:1. ()));
      Distance.set_limits joint
        (Some (Distance.limits ~min_length:1.5 ~max_length:2.5));
      Distance.set_motor joint (Some (Distance.motor ~speed:0.5 ~max_force:10.));
      let hertz, damping, _, _ = Option.get (Distance.spring_settings joint) in
      require
        (hertz = 5. && damping = 1.
        && Distance.length_limits joint = Some (1.5, 2.5)
        && Distance.motor_settings joint = Some (0.5, 10.))
        "Changed settings did not round trip";
      Distance.set_rest_length joint 2.5;
      near 2.5 (Distance.rest_length joint);
      Joint.wake_bodies common)

let test_simulation () =
  World.with_world config (fun world ->
      let a = body world Static 0. and b = dynamic world 3. in
      let joint =
        Distance.create ~body_a:a ~body_b:b
          (Distance.config ~rest_length:2.
             ~spring:(Distance.spring ~hertz:5. ~damping_ratio:0.75 ())
             ())
      in
      for _ = 1 to 120 do
        tick world
      done;
      near ~tolerance:0.02 2. (Distance.current_length joint);
      Distance.set_spring joint
        (Some (Distance.spring ~hertz:0. ~damping_ratio:0. ()));
      Distance.set_limits joint
        (Some (Distance.limits ~min_length:1.25 ~max_length:2.5));
      let drive speed =
        Distance.set_motor joint (Some (Distance.motor ~speed ~max_force:100.));
        for _ = 1 to 120 do
          tick world
        done
      in
      drive 3.;
      near ~tolerance:0.02 2.5 (Distance.current_length joint);
      drive (-3.);
      near ~tolerance:0.02 1.25 (Distance.current_length joint);
      Distance.set_spring joint None;
      for _ = 1 to 120 do
        tick world
      done;
      near ~tolerance:0.02 2. (Distance.current_length joint))

let test_contact_permission () =
  World.with_world config (fun world ->
      let a = body world Static 0. and b = body world Dynamic 0.95 in
      let _ = Shape.create a (Shape.config ()) circle in
      let _ = Shape.create b (Shape.config ~contact_events:true ()) circle in
      tick world;
      require
        (Event.Contact_begin.count world = 1)
        "Missing contact before creating a joint";
      let joint = Distance.to_joint (join a b) in
      tick world;
      require
        (Event.Contact_end.count world = 1)
        "A noncolliding joint did not end the contact";
      Joint.set_collide_connected joint true;
      Body.set_transform b (frame 0.95 0. 0.);
      tick world;
      require
        (Event.Contact_begin.count world = 1)
        "Enabling joint collision did not allow a new contact")

let test_lifetime () =
  let closed =
    World.with_world config (fun world ->
        let a = body world Static 0.
        and b = dynamic world 3.
        and c = dynamic world 6. in
        let create a b = Distance.to_joint (join a b) in
        let first = create a b and second = create c a in
        let middle = create a c in
        let survivor = create b c in
        let first_token = Joint.token first in
        let from_token = Option.get (Joint.find world first_token) in
        require
          (Joint.equal first from_token
          && Option.is_some (Distance.of_joint from_token))
          "Token lookup did not recreate the same typed joint";
        Joint.destroy middle;
        Joint.destroy middle;
        require
          (Joint.find world (Joint.token middle) = None)
          "Direct destruction kept a live token";
        Body.destroy a;
        List.iter
          (fun joint ->
            require
              (Joint.find world (Joint.token joint) = None)
              "Body cascade did not invalidate a joint";
            invalid "Joint.bodies" (fun () -> Joint.bodies joint);
            Joint.destroy joint)
          [ first; second ];
        require
          (Body.find world (Body.token b) <> None
          && Body.find world (Body.token c) <> None
          && Joint.find world (Joint.token survivor) <> None)
          "Cascade destroyed a separate resource";
        for _ = 1 to 256 do
          let temporary = body world Static 0. in
          let replacement = create temporary b in
          require
            ((not (Joint.equal replacement first))
            && Joint.find world first_token = None)
            "Reused a joint token after native churn";
          invalid "Joint.set_collide_connected" (fun () ->
              Joint.set_collide_connected first true);
          require
            (not (Joint.collide_connected replacement))
            "A stale joint changed the replacement's collision permission";
          Body.destroy temporary;
          invalid "Joint.bodies" (fun () -> Joint.bodies replacement)
        done;
        World.with_world config (fun foreign ->
            require
              (Joint.find foreign (Joint.token survivor) = None)
              "A foreign world resolved the joint");
        survivor)
  in
  Joint.destroy closed;
  invalid "Joint.bodies" (fun () -> Joint.bodies closed)

let () =
  test_validation ();
  test_frames_and_settings ();
  test_simulation ();
  test_contact_permission ();
  test_lifetime ();
  Gc.full_major ();
  print_endline "Distance joint and lifetime tests passed"
