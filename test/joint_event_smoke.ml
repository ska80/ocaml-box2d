open Box2d
module Threshold = Event.Joint_threshold

let require condition message = if not condition then failwith message

let invalid operation f =
  match f () with
  | exception Invalid_argument message
    when String.starts_with ~prefix:(operation ^ ":") message ->
      ()
  | _ -> failwith ("Expected Invalid_argument from " ^ operation)

let config = World.config ~gravity:Vec2.zero ~sleep:false ()

let step world = World.step world ~dt:(1. /. 60.) ~substeps:4

let disk = Geometry.circle ~center:Vec2.zero ~radius:0.25

let position x = Vec2.v x 0.

let bodies world x =
  let a = Body.create world (Body.config ~position:(position x) ()) in
  let b =
    Body.create world
      (Body.config ~kind:Dynamic ~position:(position (x +. 1.)) ())
  in
  ignore (Shape.create b (Shape.config ()) disk);
  (a, b)

let distance world x =
  let a, b = bodies world x in
  let joint =
    Joint.Distance.create ~body_a:a ~body_b:b (Joint.Distance.config ())
  in
  (Joint.Distance.to_joint joint, b)

let event joint = Threshold.{ joint_token = Joint.token joint }

let test_threshold_settings () =
  World.with_world config (fun world ->
      let joint, moving = distance world 0. in
      require
        (Joint.force_threshold joint = None
        && Joint.torque_threshold joint = None)
        "Thresholds did not default to disabled";
      Joint.set_force_threshold joint (Some 10.);
      Joint.set_torque_threshold joint (Some 1.25);
      List.iter
        (fun limit ->
          invalid "Joint.set_force_threshold" (fun () ->
              Joint.set_force_threshold joint (Some limit)))
        [ -1.; nan; infinity; Int32.float_of_bits 0x7f7fffffl; 1e-100 ];
      invalid "Joint.set_torque_threshold" (fun () ->
          Joint.set_torque_threshold joint (Some (-0.25)));
      require
        (Joint.force_threshold joint = Some 10.
        && Joint.torque_threshold joint = Some 1.25)
        "Rejected threshold input changed a previous setting";
      let highest_enabled = Int32.float_of_bits 0x7f7ffffel in
      Joint.set_torque_threshold joint (Some highest_enabled);
      require
        (Joint.torque_threshold joint = Some highest_enabled)
        "Highest enabled threshold did not round trip";
      Joint.set_force_threshold joint None;
      require
        (Joint.force_threshold joint = None
        && Joint.torque_threshold joint = Some highest_enabled)
        "Disabling a threshold changed the other threshold";
      Domain.join
        (Domain.spawn (fun () ->
             invalid "Joint.force_threshold" (fun () ->
                 Joint.force_threshold joint);
             invalid "Joint.set_torque_threshold" (fun () ->
                 Joint.set_torque_threshold joint None)));
      Body.destroy moving;
      invalid "Joint.torque_threshold" (fun () -> Joint.torque_threshold joint);
      invalid "Joint.set_force_threshold" (fun () ->
          Joint.set_force_threshold joint (Some 0.)))

let test_force_and_torque () =
  World.with_world config (fun world ->
      let joint, body = distance world 0. in
      let a, b = bodies world 8. in
      let frame = Transform.v ~position:(position 1.) ~angle:0. in
      let weld =
        Joint.Weld.create ~body_a:a ~body_b:b
          (Joint.Weld.config ~local_frame_a:frame ())
        |> Joint.Weld.to_joint
      in
      let press body =
        Body.apply_force body ~force:(Vec2.v 40. 0.) ~point:(Body.position body)
          ~wake:true
      in
      let push () =
        press body;
        step world
      in
      push ();
      require
        (Threshold.count world = 0)
        "A disabled threshold generated a report";
      Joint.set_force_threshold joint (Some 80.);
      push ();
      require
        (Threshold.count world = 0)
        "A load below the force threshold generated a report";
      Joint.set_force_threshold joint (Some 10.);
      for _ = 1 to 2 do
        push ();
        require
          (Threshold.read world = [| event joint |])
          "Sustained force did not report the joint on both steps"
      done;
      require
        (Option.is_some (Joint.find world (Joint.token joint)))
        "Threshold report destroyed the joint";
      Joint.set_force_threshold joint None;
      push ();
      require
        (Threshold.count world = 0)
        "Disabling force did not stop joint reports";
      let twist () = Body.apply_torque b ~torque:8. ~wake:true in
      Joint.set_torque_threshold weld (Some 2.);
      twist ();
      step world;
      require
        (Threshold.read world = [| event weld |])
        "An enabled torque threshold did not report the weld";
      Joint.set_force_threshold weld (Some 5.);
      press b;
      twist ();
      step world;
      require
        (Threshold.read world = [| event weld |])
        "Force and torque did not yield one native report";
      Joint.set_force_threshold weld None;
      Joint.set_torque_threshold weld None;
      twist ();
      step world;
      require
        (Threshold.count world = 0)
        "Disabling torque did not stop joint reports")

let test_wake () =
  let config = World.config ~gravity:Vec2.zero () in
  World.with_world config (fun world ->
      let joint, moving = distance world 0. in
      Body.set_awake moving false;
      Joint.set_force_threshold joint (Some 0.);
      require (not (Body.is_awake moving)) "Setting a threshold woke the body";
      step world;
      require
        (Threshold.count world = 0)
        "A sleeping joint reported a threshold";
      Joint.wake_bodies joint;
      step world;
      require
        (Threshold.read world = [| event joint |])
        "Zero threshold did not report the awake joint")

let test_capacity_and_lifetime () =
  invalid "Event.Joint_threshold.create" (fun () ->
      Threshold.create ~capacity:(-1));
  invalid "Event.Joint_threshold.create" (fun () ->
      Threshold.create ~capacity:max_int);
  let buffer, token, previous =
    World.with_world config (fun world ->
        let token = Some (World.token world) in
        let add_joint x =
          let joint, moving = distance world x in
          Joint.set_force_threshold joint (Some 0.);
          (joint, moving)
        in
        let a, _ = add_joint 0. in
        let zero = Threshold.create ~capacity:0
        and short = Threshold.create ~capacity:1 in
        require
          (Threshold.capacity zero = 0
          && Threshold.length zero = 0
          && Threshold.world_token zero = None
          && Threshold.step_sequence zero = None)
          "Wrong initial joint event metadata";
        require
          (Threshold.count world = 0
          && Threshold.copy_into world zero = Copied 0
          && Threshold.world_token zero = token
          && Threshold.step_sequence zero = None)
          "Wrong copy before the first step";
        step world;
        require
          (Threshold.copy_into world short = Copied 1
          && Threshold.rows short = [| event a |])
          "Could not copy the initial threshold event";
        let b, moving = add_joint 8. and c, _ = add_joint 16. in
        step world;
        require
          (Threshold.copy_into world short = Need_capacity 3
          && Threshold.rows short = [| event a |]
          && Threshold.world_token short = token
          && Threshold.step_sequence short = Some 1L)
          "Refused joint copy modified the older rows or metadata";
        let exact = Threshold.create ~capacity:3 in
        let expected = Threshold.read world in
        require
          (Threshold.copy_into world exact = Copied 3
          && Threshold.length exact = 3
          && Threshold.rows exact = expected
          && Threshold.world_token exact = token
          && Threshold.step_sequence exact = Some 2L
          && World.step_sequence world = 2L)
          "Exact joint capacity retry did not copy the current events";
        Array.iteri
          (fun i (row : Threshold.row) ->
            require
              ((Threshold.joints exact).{i} = row.joint_token)
              "Joint token column differed from the rows")
          expected;
        Domain.join
          (Domain.spawn (fun () ->
               invalid "Event.Joint_threshold.count" (fun () ->
                   Threshold.count world);
               invalid "Event.Joint_threshold.copy_into" (fun () ->
                   Threshold.copy_into world exact)));
        Joint.destroy a;
        Body.destroy moving;
        Joint.destroy c;
        require
          (Joint.find world (Joint.token a) = None
          && Joint.find world (Joint.token b) = None
          && Threshold.read world = expected)
          "Destroying joints changed the snapshot or left a live token";
        step world;
        require
          (Threshold.copy_into world zero = Copied 0
          && Threshold.step_sequence zero = Some 3L)
          "The next step did not replace the live joint snapshot";
        World.destroy world;
        invalid "Event.Joint_threshold.count" (fun () -> Threshold.count world);
        invalid "Event.Joint_threshold.copy_into" (fun () ->
            Threshold.copy_into world exact);
        (exact, token, expected))
  in
  Gc.full_major ();
  require
    (Threshold.rows buffer = previous
    && Threshold.world_token buffer = token
    && Threshold.step_sequence buffer = Some 2L)
    "Closing the world changed a caller-owned joint buffer"

let () =
  test_threshold_settings ();
  test_force_and_torque ();
  test_wake ();
  test_capacity_and_lifetime ();
  Gc.full_major ();
  print_endline "Joint threshold event tests passed"
