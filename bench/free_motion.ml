open Box2d
module Move = Event.Movement

external clock : unit -> int = "ocaml_box2d_bench_clock" [@@noalloc]

external counter : int -> int = "ocaml_box2d_bench_counter" [@@noalloc]

external native_bytes : unit -> int = "ocaml_box2d_bench_native_bytes"

type scene = Motion | Stacking | Events

let prepare_motion world count active =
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

(* One static floor and columns of up to five boxes. Use binary-exact
   dimensions and placements in both drivers. *)
let stack_x i = 3. *. float (i / 5)

let stack_rest_y i = 0.4375 +. (0.875 *. float (i mod 5))

let stack_start_y i = stack_rest_y i +. (0.03125 *. float ((i mod 5) + 1))

let prepare_stacks world count =
  let columns = (count + 4) / 5 in
  let half_span = 1.5 *. float (columns - 1) in
  let floor =
    Body.create world (Body.config ~position:(Vec2.v half_span (-0.25)) ())
  in
  let shape = Shape.config () in
  ignore
    (Shape.create floor shape
       (Geometry.box ~half_width:(half_span +. 1.25) ~half_height:0.25));
  let box = Geometry.box ~half_width:0.4375 ~half_height:0.4375 in
  let ids = Hashtbl.create count in
  for i = 0 to count - 1 do
    let position = Vec2.v (stack_x i) (stack_start_y i) in
    let body = Body.create world (Body.config ~kind:Dynamic ~position ()) in
    ignore (Shape.create body shape box);
    Hashtbl.add ids (Body.token body) i
  done;
  ids

let stability ids buffer count =
  let x = Move.x buffer and y = Move.y buffer in
  let c = Move.cosine buffer and s = Move.sine buffer in
  let tokens = Move.bodies buffer in
  let seen = Array.make count false in
  let drift = ref 0. and height_error = ref 0. and tilt = ref 0. in
  for row = 0 to count - 1 do
    let i = Hashtbl.find ids tokens.{row} in
    if seen.(i) || c.{row} <= 0. then
      failwith "Duplicate row or overturned box in the stack";
    seen.(i) <- true;
    drift := max !drift (Float.abs (x.{row} -. stack_x i));
    height_error := max !height_error (Float.abs (y.{row} -. stack_rest_y i));
    tilt := max !tilt (Float.abs s.{row})
  done;
  if !drift > 0.1 || !height_error > 0.05 || !tilt > 0.05 then
    failwith
      (Printf.sprintf
         "Unstable stack: drift %.6f m, height error %.6f m, tilt sine %.6f"
         !drift !height_error !tilt);
  (* Preserve the measured maxima, rounded up to the indicated units. *)
  List.map
    (fun value -> int_of_float (ceil (value *. 1e6)))
    [ !drift; !height_error; !tilt ]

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
  let count, warmup, ticks, workers, active_percent, scene =
    match Sys.argv with
    | [| _; n; warm; ticks; workers; active_percent; scene |] ->
        let scene =
          match scene with
          | "motion" -> Motion
          | "stacking" -> Stacking
          | "events" -> Events
          | _ -> invalid_arg "Unknown benchmark scene"
        in
        ( int_of_string n,
          int_of_string warm,
          int_of_string ticks,
          int_of_string workers,
          int_of_string active_percent,
          scene )
    | _ ->
        invalid_arg
          "Use free_motion <bodies> <warmup ticks> <measured ticks> <workers> \
           <active percent> <scene>"
  in
  if
    count < 1 || count > 100_000 || warmup < 2 || ticks < 1 || ticks > 100_000
    || active_percent < 0 || active_percent > 100
  then invalid_arg "Unsupported benchmark sizes";
  if scene <> Motion && active_percent <> 100 then
    invalid_arg "The scene requires every dynamic body to be active";
  if scene = Events && count mod 4 <> 0 then
    invalid_arg "The event scene needs a multiple of four visitors";
  let active = count * active_percent / 100 in
  let gravity =
    match scene with
    | Motion | Events -> Vec2.zero
    | Stacking -> Vec2.v 0. (-10.)
  in
  let config =
    World.config ~workers ~gravity ~sleep:(active < count) ~continuous:false ()
  in
  let native = Array.make ticks 0 and capture = Array.make ticks 0 in
  let step_total = Array.make ticks 0 and transfer = Array.make ticks 0 in
  let application = Array.make ticks 0 and total = Array.make ticks 0 in
  let checksum, summary, quality, warm_fingerprint, end_fingerprint =
    World.with_world config (fun world ->
        let stack_ids, event_scene =
          match scene with
          | Motion ->
              prepare_motion world count active;
              (None, None)
          | Stacking -> (Some (prepare_stacks world count), None)
          | Events -> (None, Some (Event_workload.prepare world count))
        in
        let start = clock () in
        let destination = Move.create ~capacity:active in
        let event_outputs =
          Option.map
            (fun scenario -> (scenario, Event_workload.create_buffers scenario))
            event_scene
        in
        let place tick =
          Option.iter
            (fun scenario -> Event_workload.place scenario tick)
            event_scene
        in
        let fingerprint () =
          match event_outputs with
          | None -> 0l
          | Some (scenario, buffers) ->
              Event_workload.fingerprint scenario buffers
        in
        let check_stability () =
          match stack_ids with
          | None -> [ -1; -1; -1 ]
          | Some ids -> stability ids destination count
        in
        let caller_alloc = clock () - start in
        let copy tick =
          (match Move.copy_into world destination with
          | Copied n when n = active -> ()
          | _ -> failwith "Wrong movement row count");
          match event_outputs with
          | None -> ()
          | Some (scenario, buffers) ->
              Event_workload.copy_into world scenario ~tick buffers
        in
        let process_all () =
          let movement = process destination active in
          match event_outputs with
          | None -> movement
          | Some (_, buffers) -> movement +. Event_workload.process buffers
        in
        let step () = World.step world ~dt:(1. /. 60.) ~substeps:4 in
        for tick = 1 to warmup do
          place tick;
          step ();
          copy tick;
          ignore (process_all ())
        done;
        let warm_quality = check_stability () in
        let warm_fingerprint = fingerprint () in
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
          let tick = i + warmup + 1 in
          place tick;
          let t0 = clock () in
          step ();
          let t1 = clock () in
          copy tick;
          let t2 = clock () in
          checksum := !checksum +. process_all ();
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
        let end_quality = check_stability () in
        let end_fingerprint = fingerprint () in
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
          copy (warmup + ticks)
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
          ],
          warm_quality @ end_quality,
          warm_fingerprint,
          end_fingerprint ))
  in
  let summary = summary @ [ native_bytes () ] @ quality in
  Printf.printf "summary,%.17g,%s,%08lx,%08lx\n" checksum
    (String.concat "," (List.map string_of_int summary))
    warm_fingerprint end_fingerprint;
  for i = 0 to ticks - 1 do
    Printf.printf "%d,%d,%d,%d,%d,%d\n" native.(i) capture.(i) step_total.(i)
      transfer.(i) application.(i) total.(i)
  done
