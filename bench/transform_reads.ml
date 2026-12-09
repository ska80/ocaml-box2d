open Box2d
open Bigarray
module Batch = Transform_buffer

let measure rows name iterations f =
  Gc.full_major ();
  let bytes = Gc.allocated_bytes () in
  let start = Unix.gettimeofday () in
  for _ = 1 to iterations do
    f ()
  done;
  let elapsed = Unix.gettimeofday () -. start in
  let allocated = Gc.allocated_bytes () -. bytes in
  let n = float iterations in
  Printf.printf "%d,%s,%d,%.3f,%.3f\n" rows name iterations
    (elapsed *. 1e6 /. n)
    (allocated /. n)

let () =
  let n =
    match Sys.argv with
    | [| _; rows |] -> int_of_string rows
    | _ -> invalid_arg "Use transform_reads <body count>"
  in
  if n <= 0 then invalid_arg "body count must be positive";
  World.with_world (World.config ()) (fun world ->
      let bodies =
        Array.init n (fun i ->
            Body.create world
              (Body.config
                 ~position:(Vec2.v (float (i mod 1000)) (float (i / 1000)))
                 ~angle:(float (i mod 10) *. 0.3)
                 ()))
      in
      let tokens = Array1.create int64 c_layout n in
      Array.iteri (fun i body -> tokens.{i} <- Body.token body) bodies;
      let buffer = Batch.create ~capacity:n in
      let bulk () =
        match Batch.read_into world ~tokens buffer with
        | Copied count when count = n -> ()
        | _ -> failwith "Unexpected bulk read result"
      in
      let scalar () =
        for i = 0 to n - 1 do
          ignore (Sys.opaque_identity (Body.transform bodies.(i)))
        done
      in
      for _ = 1 to 20 do
        scalar ();
        bulk ()
      done;
      let iterations = max 1 (2_000_000 / n) in
      measure n "scalar" iterations scalar;
      measure n "bulk" iterations bulk)
