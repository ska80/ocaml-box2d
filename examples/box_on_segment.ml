let () =
  let open Box2d in
  World.with_world (World.config ()) (fun world ->
      let ground = Body.create world (Body.config ()) in
      let floor =
        Geometry.segment ~point1:(Vec2.v (-5.) 0.) ~point2:(Vec2.v 5. 0.)
      in
      ignore (Shape.create ground (Shape.config ()) floor);
      let body =
        Body.create world
          (Body.config ~kind:Dynamic ~position:(Vec2.v 0. 3.) ())
      in
      let box = Geometry.box ~half_width:0.5 ~half_height:0.5 in
      ignore (Shape.create body (Shape.config ()) box);
      for _ = 1 to 180 do
        World.step world ~dt:(1. /. 60.) ~substeps:4
      done;
      Printf.printf "After 3 seconds: y = %.3f m, vy = %.3f m/s\n"
        (Vec2.y (Body.position body))
        (Vec2.y (Body.linear_velocity body)))
