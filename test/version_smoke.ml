let check_version () =
  match Box2d.version () with
  | { major = 3; minor = 2; revision = 0 } ->
      let open Box2d in
      World.with_world (World.config ()) (fun world ->
          let body =
            Body.create world
              (Body.config ~kind:Dynamic ~linear_damping:0.25 ())
          in
          Body.set_gravity_scale body 0.75;
          let filter = Filter.v ~category_bits:Int64.min_int () in
          let shape =
            Shape.create body
              (Shape.config ~filter ~sensor_events:true ~contact_events:true
                 ~hit_events:true ())
              (Geometry.circle ~center:Vec2.zero ~radius:0.5)
          in
          Shape.set_density shape 2.;
          let ground = Body.create world (Body.config ()) in
          let sensor =
            Shape.create ground
              (Shape.config ~sensor:true ~sensor_events:true ())
              (Geometry.circle ~center:Vec2.zero ~radius:2.)
          in
          let solid =
            Shape.create ground (Shape.config ())
              (Geometry.circle ~center:(Vec2.v (-0.95) 0.) ~radius:0.5)
          in
          Body.set_linear_velocity body (Vec2.v (-8.) 0.);
          World.step world ~dt:(1. /. 60.) ~substeps:4;
          if not (Body.equal body (Shape.body shape)) then
            failwith "Wrong shape owner";
          if
            Shape.density shape <> 2.
            || Filter.category_bits (Shape.filter shape) <> Int64.min_int
            || Body.linear_damping body <> 0.25
            || Body.gravity_scale body <> 0.75
          then failwith "Wrong body or shape properties";
          let module Movement = Event.Movement in
          let movements = Movement.create ~capacity:1 in
          if
            Movement.copy_into world movements <> Copied 1
            || Movement.step_sequence movements <> Some 1L
            || (Movement.bodies movements).{0} <> Body.token body
          then failwith "Wrong installed movement snapshot";
          let module Sensor = Event.Sensor_begin in
          let overlaps = Sensor.create ~capacity:1 in
          if
            Sensor.copy_into world overlaps <> Copied 1
            || (Sensor.sensors overlaps).{0} <> Shape.token sensor
            || (Sensor.visitors overlaps).{0} <> Shape.token shape
          then failwith "Wrong installed sensor snapshot";
          let module Hit = Event.Contact_hit in
          let hits = Hit.create ~capacity:1 in
          if
            Hit.copy_into world hits <> Copied 1
            || Event.Contact_begin.count world <> 1
          then failwith "Wrong installed contact counts";
          let a = (Hit.shapes_a hits).{0} and b = (Hit.shapes_b hits).{0} in
          let first = Shape.token shape and second = Shape.token solid in
          if
            (not ((a = first && b = second) || (a = second && b = first)))
            || (Hit.approach_speed hits).{0} <= 0.
          then failwith "Wrong installed hit payload";
          let module Batch = Transform_buffer in
          let buffer = Batch.create ~capacity:1 in
          let tokens =
            Bigarray.Array1.of_array Bigarray.int64 Bigarray.c_layout
              [| Body.token body |]
          in
          if
            Batch.read_into world ~tokens buffer <> Copied 1
            || Batch.step_sequence buffer <> Some 1L
            || (Batch.bodies buffer).{0} <> Body.token body
            || (Batch.x buffer).{0} <> Vec2.x (Body.position body)
          then failwith "Wrong installed bulk transform read";
          let module Distance = Joint.Distance in
          let distance =
            Distance.create ~body_a:ground ~body_b:body
              (Distance.config ~rest_length:1.5 ())
          in
          let joint = Distance.to_joint distance in
          let a, b = Joint.bodies joint in
          if
            (not (Body.equal a ground && Body.equal b body))
            || Distance.rest_length distance <> 1.5
          then failwith "Wrong installed distance joint";
          Joint.destroy joint;
          let module Hinge = Joint.Revolute in
          let hinge =
            Hinge.create ~body_a:ground ~body_b:body
              (Hinge.config
                 ~limits:(Hinge.limits ~lower_angle:(-0.5) ~upper_angle:0.5)
                 ())
          in
          if Hinge.angle_limits hinge <> Some (-0.5, 0.5) then
            failwith "Wrong installed revolute limits";
          Joint.destroy (Hinge.to_joint hinge);
          let module Slider = Joint.Prismatic in
          let slider =
            Slider.create ~body_a:ground ~body_b:body
              (Slider.config ~motor:(Slider.motor ~speed:1.5 ~max_force:8.) ())
          in
          if
            Slider.motor_settings slider <> Some (1.5, 8.)
            || Slider.current_translation slider <> Vec2.x (Body.position body)
            || Hinge.of_joint (Slider.to_joint slider) <> None
          then failwith "Wrong installed prismatic joint";
          Joint.destroy (Slider.to_joint slider);
          let module Weld = Joint.Weld in
          let weld = Weld.create ~body_a:ground ~body_b:body (Weld.config ()) in
          Weld.set_angular_tuning weld
            (Weld.tuning ~hertz:2. ~damping_ratio:0.5);
          if Weld.angular_settings weld <> (2., 0.5) then
            failwith "Wrong installed weld joint";
          Joint.destroy (Weld.to_joint weld);
          let module Wheel = Joint.Wheel in
          let wheel =
            Wheel.create ~body_a:ground ~body_b:body
              (Wheel.config ~motor:(Wheel.motor ~speed:1.5 ~max_torque:8.) ())
          in
          if Wheel.motor_settings wheel <> Some (1.5, 8.) then
            failwith "Wrong installed wheel joint";
          Joint.destroy (Wheel.to_joint wheel);
          let module Motor = Joint.Motor in
          let motor =
            Motor.create ~body_a:ground ~body_b:body (Motor.config ())
          in
          let linear = Vec2.v 1. (-2.) in
          Motor.set_velocity motor
            (Motor.velocity ~linear ~angular:3. ~max_force:10. ~max_torque:8.);
          if Motor.velocity_settings motor <> (linear, 3., 10., 8.) then
            failwith "Wrong installed motor joint";
          let joint = Motor.to_joint motor in
          Joint.set_force_threshold joint (Some 0.);
          Joint.wake_bodies joint;
          World.step world ~dt:(1. /. 60.) ~substeps:4;
          let module Threshold = Event.Joint_threshold in
          let events = Threshold.create ~capacity:1 in
          if
            Joint.force_threshold joint <> Some 0.
            || Threshold.copy_into world events <> Copied 1
            || (Threshold.joints events).{0} <> Joint.token joint
            || Threshold.step_sequence events <> Some 2L
          then failwith "Wrong installed joint threshold event";
          Joint.destroy joint;
          let target =
            Shape.create ground (Shape.config ())
              (Geometry.circle ~center:(Vec2.v 10. 0.) ~radius:0.5)
          in
          let origin = Vec2.v 8. 0. and translation = Vec2.v 4. 0. in
          let buffer = Query.Hits.create ~capacity:1 in
          if
            Query.cast_ray_into world ~origin ~translation buffer <> Copied 1
            || (Query.Hits.shapes buffer).{0} <> Shape.token target
            || Query.Hits.step_sequence buffer <> Some 2L
          then failwith "Wrong installed ray collector";
          (match Query.cast_ray_closest world ~origin ~translation () with
          | Some hit when hit.shape_token = Shape.token target -> ()
          | _ -> failwith "Wrong installed closest ray query");
          match Debug.capture ~capacity:8 world with
          | Captured snapshot
            when Debug.length snapshot = 4
                 && Debug.step_sequence snapshot = Some 2L ->
              ()
          | _ -> failwith "Wrong installed debug snapshot");
      print_endline "Box2D 3.2.0 (single precision)"
  | _ -> failwith "Unexpected Box2D version"

let incompatible operation expected f =
  match f () with
  | exception
      Box2d.Error
        { operation = op; kind = Incompatible_native_library; message }
    when op = operation && message = expected ->
      ()
  | _ ->
      failwith
        (operation ^ ": expected an incompatible library error: " ^ expected)

let check_rejection expected =
  incompatible "World.create" expected (fun () ->
      Box2d.World.create (Box2d.World.config ()));
  incompatible "Box2d.version" expected Box2d.version;
  print_endline expected

let () =
  (match Array.to_list Sys.argv with
  | [ _ ] -> check_version ()
  | [ _; "--expect-incompatible"; message ] -> check_rejection message
  | _ -> invalid_arg "Use version_smoke [--expect-incompatible MESSAGE]");
  (* Run custom-block finalizers before LeakSanitizer examines the process. *)
  Gc.full_major ()
