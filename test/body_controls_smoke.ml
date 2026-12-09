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

let sphere = Geometry.circle ~center:Vec2.zero ~radius:0.5

let add_shape body geometry = Shape.create body (Shape.config ()) geometry

let tick world = World.step world ~dt:(1. /. 60.) ~substeps:4

let steps world count =
  for _ = 1 to count do
    tick world
  done

let unlocked : Body.motion_locks =
  { linear_x = false; linear_y = false; angular_z = false }

let test_config () =
  World.with_world (World.config ()) (fun world ->
      let plain = Body.create world (Body.config ()) in
      near "default linear damping" 0. (Body.linear_damping plain);
      near "default angular damping" 0. (Body.angular_damping plain);
      near "default gravity scale" 1. (Body.gravity_scale plain);
      require
        (Body.motion_locks plain = unlocked)
        "Default body has motion locks";
      require
        (Body.is_enabled plain && Body.sleep_enabled plain
        && not (Body.is_bullet plain))
        "Unexpected default body flags";
      let locks = { unlocked with linear_y = true; angular_z = true } in
      let configured =
        Body.create world
          (Body.config ~kind:Dynamic ~linear_damping:0.5 ~angular_damping:1.25
             ~gravity_scale:(-0.75) ~motion_locks:locks ~sleep:false ~awake:true
             ~enabled:false ~bullet:true ())
      in
      near "configured linear damping" 0.5 (Body.linear_damping configured);
      near "configured angular damping" 1.25 (Body.angular_damping configured);
      near "configured gravity scale" (-0.75) (Body.gravity_scale configured);
      require
        (Body.motion_locks configured = locks)
        "Wrong configured motion locks";
      require
        ((not (Body.is_enabled configured))
        && (not (Body.is_awake configured))
        && (not (Body.sleep_enabled configured))
        && Body.is_bullet configured)
        "Wrong configured body flags";
      let sleeping =
        Body.create world (Body.config ~kind:Dynamic ~awake:false ())
      in
      require (not (Body.is_awake sleeping)) "Body ignored awake=false";
      List.iter
        (fun damping ->
          expect_invalid "Body.config" (fun () ->
              Body.config ~linear_damping:damping ());
          expect_invalid "Body.set_angular_damping" (fun () ->
              Body.set_angular_damping plain damping))
        [ -1.; nan; infinity; 1e-300; 1e45 ];
      List.iter
        (fun scalar ->
          expect_invalid "Body.config" (fun () ->
              Body.config ~gravity_scale:scalar ());
          expect_invalid "Body.set_gravity_scale" (fun () ->
              Body.set_gravity_scale plain scalar);
          expect_invalid "Body.apply_torque" (fun () ->
              Body.apply_torque plain ~torque:scalar ~wake:true);
          expect_invalid "Body.apply_angular_impulse" (fun () ->
              Body.apply_angular_impulse plain ~impulse:scalar ~wake:true))
        [ nan; neg_infinity; -1e-300; 1e45 ];
      near "gravity scale after rejection" 1. (Body.gravity_scale plain))

let test_damping_and_gravity () =
  World.with_world (World.config ~gravity:Vec2.zero ~sleep:false ())
    (fun world ->
      let body = Body.create world (Body.config ~kind:Dynamic ()) in
      ignore (add_shape body sphere);
      Body.set_linear_velocity body (Vec2.v 3. 0.);
      Body.set_angular_velocity body 2.;
      Body.set_linear_damping body 2.;
      Body.set_angular_damping body 3.;
      near "linear damping readback" 2. (Body.linear_damping body);
      near "angular damping readback" 3. (Body.angular_damping body);
      steps world 60;
      near ~tolerance:0.015 "linear damping response"
        (3. *. exp (-2.))
        (Vec2.x (Body.linear_velocity body));
      near ~tolerance:0.015 "angular damping response"
        (2. *. exp (-3.))
        (Body.angular_velocity body));
  World.with_world (World.config ()) (fun world ->
      let body =
        Body.create world (Body.config ~kind:Dynamic ~gravity_scale:0. ())
      in
      ignore (add_shape body sphere);
      steps world 15;
      near "no gravity at scale zero" 0. (Vec2.y (Body.position body));
      Body.set_gravity_scale body (-1.);
      steps world 30;
      near "reverse gravity readback" (-1.) (Body.gravity_scale body);
      near ~tolerance:0.01 "reverse gravity response" 5.
        (Vec2.y (Body.linear_velocity body)))

let test_awake_and_angular_forces () =
  World.with_world (World.config ~gravity:Vec2.zero ()) (fun world ->
      let body = Body.create world (Body.config ~kind:Dynamic ()) in
      ignore (add_shape body sphere);
      let inertia = Body.rotational_inertia body in
      Body.set_awake body false;
      require (not (Body.is_awake body)) "Body did not go to sleep";
      let impulse = 2. *. inertia in
      Body.apply_angular_impulse body ~impulse ~wake:false;
      Body.apply_torque body ~torque:inertia ~wake:false;
      near "sleeping angular velocity" 0. (Body.angular_velocity body);
      require (not (Body.is_awake body)) "A no-wake operation woke the sleeper";
      Body.apply_angular_impulse body ~impulse ~wake:true;
      require (Body.is_awake body) "A wake impulse did not wake the body";
      near "angular impulse response" 2. (Body.angular_velocity body);
      Body.apply_torque body ~torque:(3. *. inertia) ~wake:false;
      tick world;
      near "torque response" 2.05 (Body.angular_velocity body);
      tick world;
      near "torque cleared after step" 2.05 (Body.angular_velocity body);
      Body.set_awake body false;
      require (not (Body.is_awake body)) "Body did not return to sleep";
      Body.set_sleep_enabled body false;
      require
        (Body.is_awake body && not (Body.sleep_enabled body))
        "Disabling sleep did not wake the body")

let test_motion_locks () =
  World.with_world (World.config ~gravity:Vec2.zero ()) (fun world ->
      let body = Body.create world (Body.config ~kind:Dynamic ()) in
      ignore (add_shape body sphere);
      let inertia = Body.rotational_inertia body in
      Body.set_linear_velocity body (Vec2.v 1. 2.);
      Body.set_angular_velocity body 2.;
      let locks = { unlocked with linear_x = true; angular_z = true } in
      Body.set_motion_locks body locks;
      require
        (Body.motion_locks body = locks)
        "Motion lock readback changed flags";
      near "locked x velocity" 0. (Vec2.x (Body.linear_velocity body));
      near "locked angular velocity" 0. (Body.angular_velocity body);
      near "locked inertia" 0. (Body.rotational_inertia body);
      Body.set_linear_velocity body (Vec2.v 1. 2.);
      Body.set_angular_velocity body 2.;
      steps world 60;
      near "locked x position" 0. (Vec2.x (Body.position body));
      near "free y position" 2. (Vec2.y (Body.position body));
      near "locked rotation" 0. (Transform.angle (Body.transform body));
      Body.set_motion_locks body unlocked;
      near "restored inertia" inertia (Body.rotational_inertia body))

let test_enabled_and_kind () =
  World.with_world (World.config ~gravity:Vec2.zero ()) (fun world ->
      let body = Body.create world (Body.config ~kind:Dynamic ()) in
      let shape = add_shape body sphere in
      let body_token = Body.token body and shape_token = Shape.token shape in
      let mass = Body.mass body in
      Body.set_linear_velocity body (Vec2.v 3. 0.);
      Body.set_enabled body false;
      require (not (Body.is_enabled body)) "Disable did not take effect";
      steps world 20;
      near "disabled position" 0. (Vec2.x (Body.position body));
      Body.set_kind body Static;
      require
        (Body.kind body = Static)
        "Kind change did not take effect while disabled";
      near "static mass" 0. (Body.mass body);
      Body.set_enabled body true;
      require (Body.is_enabled body) "Enable did not take effect";
      Body.set_kind body Kinematic;
      Body.set_linear_velocity body (Vec2.v 2. 0.);
      steps world 30;
      near "kinematic position after re-enable" 1. (Vec2.x (Body.position body));
      Body.set_kind body Dynamic;
      near "dynamic mass after kind changes" mass (Body.mass body);
      require
        (Body.token body = body_token
        && Shape.token shape = shape_token
        && Option.is_some (Body.find world body_token)
        && Option.is_some (Shape.find world shape_token)
        && Body.equal body (Shape.body shape))
        "A state change discarded a body or shape identity")

let test_continuous () =
  let crossing ~continuous ~bullet barrier_kind =
    World.with_world (World.config ~gravity:Vec2.zero ~continuous ~workers:2 ())
      (fun world ->
        let barrier = Body.create world (Body.config ~kind:barrier_kind ()) in
        ignore
          (add_shape barrier (Geometry.box ~half_width:0.025 ~half_height:2.));
        let body =
          Body.create world
            (Body.config ~kind:Dynamic ~position:(Vec2.v (-1.5) 0.) ())
        in
        ignore
          (add_shape body (Geometry.circle ~center:Vec2.zero ~radius:0.125));
        Body.set_bullet body bullet;
        require (Body.is_bullet body = bullet) "Wrong bullet flag";
        Body.set_linear_velocity body (Vec2.v 200. 0.);
        tick world;
        Vec2.x (Body.position body))
  in
  let discrete = crossing ~continuous:false ~bullet:false Static in
  let continuous = crossing ~continuous:true ~bullet:false Static in
  let normal = crossing ~continuous:true ~bullet:false Kinematic in
  let fast = crossing ~continuous:true ~bullet:true Kinematic in
  Printf.printf
    "CCD centers: static off %.3f, on %.3f; kinematic normal %.3f, bullet %.3f\n"
    discrete continuous normal fast;
  require
    (discrete > 0.5 && continuous < 0.)
    "Static barrier did not distinguish continuous collision";
  require
    (normal > 0.5 && fast < 0.)
    "Bullet flag did not extend continuous collision to a kinematic barrier"

let test_workers () =
  let fall workers =
    World.with_world (World.config ~workers ()) (fun world ->
        let bodies =
          Array.init 128 (fun i ->
              let position = Vec2.v (3. *. float i) 10. in
              let body =
                Body.create world (Body.config ~kind:Dynamic ~position ())
              in
              ignore (add_shape body sphere);
              body)
        in
        steps world 60;
        Array.map (fun body -> Vec2.y (Body.position body)) bodies)
  in
  let serial = fall 1 and parallel = fall 4 in
  require (serial = parallel)
    "One and four workers differ on the free-fall fixture";
  near ~tolerance:0.03 "free fall with four workers" 5. parallel.(0)

let test_access_checks () =
  World.with_world (World.config ()) (fun world ->
      let body = Body.create world (Body.config ~kind:Dynamic ()) in
      let reject () =
        expect_invalid "Body.set_kind" (fun () -> Body.set_kind body Static);
        expect_invalid "Body.set_enabled" (fun () ->
            Body.set_enabled body false);
        expect_invalid "Body.motion_locks" (fun () -> Body.motion_locks body);
        expect_invalid "Body.set_gravity_scale" (fun () ->
            Body.set_gravity_scale body 0.);
        expect_invalid "Body.apply_angular_impulse" (fun () ->
            Body.apply_angular_impulse body ~impulse:1. ~wake:true)
      in
      Domain.join (Domain.spawn reject);
      require
        (Body.is_enabled body && Body.kind body = Dynamic)
        "Wrong-domain controls changed the body";
      near "wrong-domain gravity scale" 1. (Body.gravity_scale body);
      Body.destroy body;
      reject ())

let () =
  test_config ();
  test_damping_and_gravity ();
  test_awake_and_angular_forces ();
  test_motion_locks ();
  test_enabled_and_kind ();
  test_continuous ();
  test_workers ();
  test_access_checks ();
  Gc.full_major ();
  print_endline "Body control tests passed"
