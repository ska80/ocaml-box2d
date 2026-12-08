let () =
  let open Box2d in
  let config = World.config ~gravity:(Vec2.v 0. (-9.81)) ~workers:2 () in
  let ticks = 60 in
  World.with_world config (fun world ->
      for _ = 1 to ticks do
        World.step world ~dt:(1. /. 60.) ~substeps:4
      done;
      Printf.printf "Stepped world %Ld for %d ticks\n" (World.token world) ticks)
