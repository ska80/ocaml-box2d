let () =
  let open Box2d in
  let gravity = Vec2.v 0. (-9.81) in
  World.with_world (World.config ~gravity ()) (fun world ->
      let body =
        Body.create world
          (Body.config ~kind:Dynamic ~position:(Vec2.v 0. 10.) ())
      in
      ignore
        (Shape.create body (Shape.config ())
           (Geometry.circle ~center:Vec2.zero ~radius:0.5));
      for _ = 1 to 60 do
        World.step world ~dt:(1. /. 60.) ~substeps:4
      done;
      Printf.printf "After 1 second: y = %.3f m, vy = %.3f m/s\n"
        (Vec2.y (Body.position body))
        (Vec2.y (Body.linear_velocity body)))
