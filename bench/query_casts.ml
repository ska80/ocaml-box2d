open Box2d

let hit_count = 32

let prepare world =
  let shape = Shape.config () in
  let disk = Geometry.circle ~center:Vec2.zero ~radius:0.25 in
  for i = 0 to hit_count - 1 do
    let x = (float i *. 2.) +. 1. in
    let body = Body.create world (Body.config ~position:(Vec2.v x 0.) ()) in
    ignore (Shape.create body shape disk)
  done

let measure batch batches operation run =
  Gc.full_major ();
  let bytes = Gc.allocated_bytes () in
  let start = Unix.gettimeofday () in
  for _ = 1 to batches do
    run ()
  done;
  let elapsed = Unix.gettimeofday () -. start in
  let allocated = Gc.allocated_bytes () -. bytes in
  let n = float (batch * batches) in
  Printf.printf "%d,%s,%d,%.3f,%.3f\n" batch operation batches
    (elapsed *. 1e6 /. n)
    (allocated /. n)

let () =
  let batch =
    match Sys.argv with
    | [| _; batch |] -> int_of_string batch
    | _ -> invalid_arg "Use query_casts <casts per batch>"
  in
  if batch < 1 || batch > 100_000 then
    invalid_arg "casts per batch must be between 1 and 100000";
  World.with_world (World.config ~gravity:Vec2.zero ()) (fun world ->
      prepare world;
      let origin = Vec2.zero
      and translation = Vec2.v (float hit_count *. 2.) 0. in
      let buffer = Query.Hits.create ~capacity:hit_count in
      let closest () =
        match Query.cast_ray_closest world ~origin ~translation () with
        | Some _ -> ()
        | None -> failwith "Expected a closest hit"
      in
      let collect () =
        match Query.cast_ray_into world ~origin ~translation buffer with
        | Copied n when n = hit_count -> ()
        | _ -> failwith "Expected every hit"
      in
      let repeat cast () =
        for _ = 1 to batch do
          cast ()
        done
      in
      let closest_batch = repeat closest and all_hit_batch = repeat collect in
      for _ = 1 to 120 do
        closest ();
        collect ()
      done;
      let batches = 100_000 / batch in
      measure batch batches "closest" closest_batch;
      measure batch batches "all_hits" all_hit_batch)
