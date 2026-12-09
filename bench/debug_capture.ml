open Box2d

let prepare world rows =
  let shape = Shape.config () in
  let disk = Geometry.circle ~center:Vec2.zero ~radius:0.25 in
  for i = 0 to rows - 1 do
    let body =
      Body.create world (Body.config ~position:(Vec2.v (float i *. 2.) 0.) ())
    in
    ignore (Shape.create body shape disk)
  done

let measure rows operation iterations run =
  Gc.full_major ();
  let before = Gc.allocated_bytes () in
  let start = Unix.gettimeofday () in
  for _ = 1 to iterations do
    run ()
  done;
  let elapsed = Unix.gettimeofday () -. start in
  let allocated = Gc.allocated_bytes () -. before in
  let n = float iterations in
  Printf.printf "%d,%s,%d,%.3f,%.3f\n" rows operation iterations
    (elapsed *. 1e6 /. n)
    (allocated /. n)

let () =
  let rows =
    match Sys.argv with
    | [| _; rows |] -> int_of_string rows
    | _ -> invalid_arg "Use debug_capture <circle count>"
  in
  if rows <= 0 then invalid_arg "circle count must be positive";
  World.with_world (World.config ()) (fun world ->
      prepare world rows;
      let count () =
        match Debug.capture ~capacity:0 world with
        | Need_capacity n when n = rows -> ()
        | _ -> failwith "Wrong debug primitive count"
      in
      let copy () =
        match Debug.capture ~capacity:rows world with
        | Captured snapshot when Debug.length snapshot = rows -> ()
        | _ -> failwith "Wrong debug snapshot length"
      in
      for _ = 1 to 20 do
        count ();
        copy ()
      done;
      let iterations = max 100 (100_000 / rows) in
      measure rows "count_only" iterations count;
      measure rows "capture" iterations copy)
