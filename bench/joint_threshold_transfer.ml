open Box2d
module Threshold = Event.Joint_threshold

let prepare world rows =
  let disk = Geometry.circle ~center:Vec2.zero ~radius:0.25 in
  let shape = Shape.config () and joint = Joint.Distance.config () in
  for i = 0 to rows - 1 do
    let x = float i *. 5. in
    let a = Body.create world (Body.config ~position:(Vec2.v x 0.) ()) in
    let b =
      Body.create world
        (Body.config ~kind:Dynamic ~position:(Vec2.v (x +. 1.) 0.) ())
    in
    ignore (Shape.create b shape disk);
    Joint.Distance.create ~body_a:a ~body_b:b joint |> Joint.Distance.to_joint
    |> fun handle -> Joint.set_force_threshold handle (Some 0.)
  done;
  World.step world ~dt:(1. /. 60.) ~substeps:4;
  if Threshold.count world <> rows then failwith "Unexpected joint event count"

let measure rows operation iterations f =
  Gc.full_major ();
  let bytes = Gc.allocated_bytes () in
  let start = Unix.gettimeofday () in
  for _ = 1 to iterations do
    f ()
  done;
  let elapsed = Unix.gettimeofday () -. start in
  let allocated = Gc.allocated_bytes () -. bytes in
  let n = float iterations in
  Printf.printf "%d,%s,%d,%.3f,%.3f\n" rows operation iterations
    (elapsed *. 1e6 /. n)
    (allocated /. n)

let () =
  let rows =
    match Sys.argv with
    | [| _; rows |] -> int_of_string rows
    | _ -> invalid_arg "Use joint_threshold_transfer <joint count>"
  in
  if rows < 1 then invalid_arg "joint count must be positive";
  let config =
    World.config ~gravity:Vec2.zero ~sleep:false ~continuous:false ()
  in
  World.with_world config (fun world ->
      prepare world rows;
      let buffer = Threshold.create ~capacity:rows in
      let copy () =
        match Threshold.copy_into world buffer with
        | Copied count when count = rows -> ()
        | _ -> failwith "Unexpected joint event copy result"
      in
      for _ = 1 to 100 do
        copy ()
      done;
      measure rows "copy_into" 200_000 copy;
      measure rows "read" 1_000 (fun () ->
          ignore (Sys.opaque_identity (Threshold.read world))))
