open Box2d
module Hit = Event.Contact_hit

let prepare world rows =
  let disk = Geometry.circle ~center:Vec2.zero ~radius:0.5 in
  let fixed = Shape.config () and moving = Shape.config ~hit_events:true () in
  for i = 0 to rows - 1 do
    let x = float i *. 8. in
    let body kind x =
      Body.create world (Body.config ~kind ~position:(Vec2.v x 0.) ())
    in
    ignore (Shape.create (body Static x) fixed disk);
    let visitor = body Dynamic (x +. 0.95) in
    ignore (Shape.create visitor moving disk);
    Body.set_linear_velocity visitor (Vec2.v (-8.) 0.)
  done;
  World.step world ~dt:(1. /. 60.) ~substeps:4;
  if Hit.count world <> rows then failwith "Unexpected hit count"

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
    | _ -> invalid_arg "Use contact_transfer <pair count>"
  in
  if rows < 1 then invalid_arg "pair count must be positive";
  let config =
    World.config ~gravity:Vec2.zero ~sleep:false ~continuous:false ()
  in
  World.with_world config (fun world ->
      prepare world rows;
      let buffer = Hit.create ~capacity:rows in
      let copy () =
        match Hit.copy_into world buffer with
        | Copied n when n = rows -> ()
        | _ -> failwith "Unexpected contact copy result"
      in
      for _ = 1 to 100 do
        copy ()
      done;
      measure rows "copy_into" 200_000 copy;
      measure rows "read" 1_000 (fun () ->
          ignore (Sys.opaque_identity (Hit.read world))))
