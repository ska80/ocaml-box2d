open Box2d
module Move = Event.Movement

external clock : unit -> int = "ocaml_box2d_bench_clock" [@@noalloc]

external counter : int -> int = "ocaml_box2d_bench_counter" [@@noalloc]

external native_bytes : unit -> int = "ocaml_box2d_bench_native_bytes"

let prepare world count active =
  let shape = Shape.config () in
  let circle = Geometry.circle ~center:Vec2.zero ~radius:0.25 in
  let velocity = Vec2.v 1.5 0.25 in
  let mixed = active < count in
  for i = 0 to count - 1 do
    let moving = i < active in
    (* The idle grid is outside the path of the moving grid. *)
    let row = if moving then i else i - active in
    let band = if moving then 0 else 2048 in
    let position =
      Vec2.v (float (row mod 256 * 3)) (float ((row / 256 * 3) + band))
    in
    let definition =
      if mixed && moving then
        Body.config ~kind:Dynamic ~position ~sleep:false ()
      else Body.config ~kind:Dynamic ~position ()
    in
    let body = Body.create world definition in
    ignore (Shape.create body shape circle);
    if moving then Body.set_linear_velocity body velocity
    else (
      Body.set_awake body false;
      if Body.is_awake body then failwith "Could not set the idle body asleep")
  done

let process buffer count =
  let x = Move.x buffer and y = Move.y buffer in
  let cosine = Move.cosine buffer and sine = Move.sine buffer in
  let tokens = Move.bodies buffer and flags = Move.fell_asleep buffer in
  let sum = ref 0. in
  for i = 0 to count - 1 do
    if tokens.{i} <= 0L then failwith "Invalid movement identity";
    let row =
      x.{i} +. y.{i} +. cosine.{i} +. sine.{i} +. Int32.to_float flags.{i}
    in
    sum := !sum +. row
  done;
  !sum

let () =
  let count, warmup, ticks, workers, active_percent =
    match Sys.argv with
    | [| _; n; warm; ticks; workers; active_percent |] ->
        ( int_of_string n,
          int_of_string warm,
          int_of_string ticks,
          int_of_string workers,
          int_of_string active_percent )
    | _ ->
        invalid_arg
          "Use free_motion <bodies> <warmup ticks> <measured ticks> <workers> \
           <active percent>"
  in
  if
    count < 1 || count > 100_000 || warmup < 2 || ticks < 1 || ticks > 100_000
    || active_percent < 0 || active_percent > 100
  then invalid_arg "Unsupported benchmark sizes";
  let active = count * active_percent / 100 in
  let config =
    World.config ~workers ~gravity:Vec2.zero ~sleep:(active < count)
      ~continuous:false ()
  in
  let native = Array.make ticks 0 and capture = Array.make ticks 0 in
  let step_total = Array.make ticks 0 and transfer = Array.make ticks 0 in
  let application = Array.make ticks 0 and total = Array.make ticks 0 in
  let checksum, summary =
    World.with_world config (fun world ->
        prepare world count active;
        let start = clock () in
        let destination = Move.create ~capacity:active in
        let caller_alloc = clock () - start in
        let copy () =
          match Move.copy_into world destination with
          | Copied n when n = active -> ()
          | _ -> failwith "Wrong movement row count"
        in
        let step () = World.step world ~dt:(1. /. 60.) ~substeps:4 in
        for _ = 1 to warmup do
          step ();
          copy ();
          ignore (process destination active)
        done;
        let warm_bytes = native_bytes () in
        let grows = counter 2
        and stage_bytes = counter 3
        and growth_ns = counter 4 in
        Gc.full_major ();
        let checksum = ref 0. in
        let before = Gc.quick_stat () in
        (* quick_stat's byte counters can lag until the next collection. *)
        let before_bytes = Gc.allocated_bytes () in
        for i = 0 to ticks - 1 do
          let t0 = clock () in
          step ();
          let t1 = clock () in
          copy ();
          let t2 = clock () in
          checksum := !checksum +. process destination active;
          let t3 = clock () in
          native.(i) <- counter 0;
          capture.(i) <- counter 1;
          step_total.(i) <- t1 - t0;
          transfer.(i) <- t2 - t1;
          application.(i) <- t3 - t2;
          total.(i) <- t3 - t0
        done;
        let loop_bytes = int_of_float (Gc.allocated_bytes () -. before_bytes) in
        let after = Gc.quick_stat () in
        let end_bytes = native_bytes () in
        if counter 2 <> grows then failwith "Snapshot grew during measurement";
        for i = 0 to ticks - 1 do
          if
            native.(i) <= 0
            || capture.(i) <= 0
            || native.(i) + capture.(i) > step_total.(i)
            || transfer.(i) <= 0
            || application.(i) <= 0
          then failwith "Invalid component timing"
        done;
        let probes = 1_000 in
        Gc.full_major ();
        let copy_before = Gc.allocated_bytes () in
        for _ = 1 to probes do
          copy ()
        done;
        let copy_bytes = int_of_float (Gc.allocated_bytes () -. copy_before) in
        ( !checksum,
          [
            warm_bytes;
            end_bytes;
            grows;
            stage_bytes;
            growth_ns;
            caller_alloc;
            loop_bytes;
            after.minor_collections - before.minor_collections;
            after.major_collections - before.major_collections;
            after.compactions - before.compactions;
            probes;
            copy_bytes;
          ] ))
  in
  let summary = summary @ [ native_bytes () ] in
  Printf.printf "summary,%.17g,%s\n" checksum
    (String.concat "," (List.map string_of_int summary));
  for i = 0 to ticks - 1 do
    Printf.printf "%d,%d,%d,%d,%d,%d\n" native.(i) capture.(i) step_total.(i)
      transfer.(i) application.(i) total.(i)
  done
