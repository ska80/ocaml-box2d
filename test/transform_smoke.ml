open Box2d
open Bigarray
module Batch = Transform_buffer

let config = World.config ~gravity:Vec2.zero ~sleep:false ()

let tick world = World.step world ~dt:(1. /. 60.) ~substeps:4

let tokens array = Array1.of_array int64 c_layout array

let require condition message = if not condition then failwith message

let expect_invalid message f =
  match f () with
  | exception Invalid_argument actual when actual = message -> ()
  | _ -> failwith ("Expected Invalid_argument: " ^ message)

let compare_scalar (row : Batch.row) body =
  let scalar = Body.transform body in
  let position = Transform.position scalar in
  let angle = Transform.angle scalar in
  require
    (row.body_token = Body.token body
    && row.x = Vec2.x position
    && row.y = Vec2.y position
    && abs_float (row.cosine -. cos angle) < 0.001
    && abs_float (row.sine -. sin angle) < 0.001)
    "Bulk transform did not match the scalar pose"

let test_order_and_lifetime () =
  let buffer, previous =
    World.with_world config (fun world ->
        let a =
          Body.create world (Body.config ~angle:2.6 ~position:(Vec2.v 2. 3.) ())
        in
        let b =
          Body.create world (Body.config ~kind:Kinematic ~angle:(-0.9) ())
        in
        let c =
          Body.create world
            (Body.config ~kind:Dynamic ~enabled:false
               ~position:(Vec2.v (-4.) 1.) ())
        in
        Body.set_linear_velocity b (Vec2.v 3. 4.);
        Body.set_angular_velocity b 1.5;
        let bodies = [| b; a; b; c |] in
        let input = tokens (Array.map Body.token bodies) in
        let buffer = Batch.create ~capacity:4 in
        require
          (Batch.capacity buffer = 4
          && Batch.length buffer = 0
          && Batch.world_token buffer = None
          && Batch.step_sequence buffer = None)
          "Wrong metadata on a new transform buffer";
        let check sequence =
          require
            (Batch.read_into world ~tokens:input buffer = Copied 4
            && Batch.length buffer = 4
            && Batch.world_token buffer = Some (World.token world)
            && Batch.step_sequence buffer = sequence)
            "Bulk transform read lost its metadata";
          let rows = Batch.rows buffer in
          Array.iter2 compare_scalar rows bodies;
          require
            (Batch.read world ~tokens:input = rows)
            "Allocating and reusable transform readers differ"
        in
        check None;
        tick world;
        check (Some 1L);
        let before = (Batch.x buffer).{0} in
        Body.set_transform b
          (Transform.v ~position:(Vec2.v 19. (-15.)) ~angle:0.7);
        require
          ((Batch.x buffer).{0} = before)
          "A teleport changed the caller's earlier copy";
        check (Some 1L);
        require
          ((Batch.x buffer).{0} = 19. && (Batch.y buffer).{0} = -15.)
          "Bulk read did not see a teleport";
        let previous = Batch.rows buffer in
        tick world;
        Body.destroy b;
        require
          (Batch.rows buffer = previous)
          "A step or destruction changed the caller's copy";
        (buffer, previous))
  in
  Gc.full_major ();
  require
    (Batch.rows buffer = previous && Batch.step_sequence buffer = Some 1L)
    "World destruction changed a copied transform buffer"

let test_refusal () =
  World.with_world config (fun world ->
      let a = Body.create world (Body.config ~position:(Vec2.v 5. 6.) ()) in
      let stale = Body.create world (Body.config ()) in
      let stale_token = Body.token stale in
      let a_token = Body.token a in
      Body.destroy stale;
      (* Reuse the lower native slot without reviving the stale binding token. *)
      let fresh = Body.create world (Body.config ()) in
      let good = tokens [| a_token; Body.token fresh; a_token |] in
      let short = Batch.create ~capacity:2 in
      let empty = Batch.create ~capacity:0 in
      let input = Array1.sub good 0 1 in
      require
        (Batch.read_into world ~tokens:input short = Copied 1)
        "Could not populate the short buffer";
      require
        (Batch.read_into world ~tokens:input empty = Need_capacity 1
        && Batch.world_token empty = None)
        "A refused zero-capacity copy changed metadata";
      (Batch.bodies short).{1} <- a_token;
      (Batch.x short).{1} <- 42.;
      let previous = Batch.rows short in
      tick world;
      require
        (Batch.read_into world ~tokens:good short = Need_capacity 3)
        "Wrong required capacity";
      require
        (Batch.read_into world
           ~tokens:(tokens [| a_token; stale_token; 0L |])
           short
        = Need_capacity 3)
        "An undersized buffer caused a lookup";
      let overlap =
        "Transform_buffer.read_into: the input token column overlaps the \
         destination"
      in
      expect_invalid overlap (fun () ->
          Batch.read_into world ~tokens:(Batch.bodies short) short);
      expect_invalid overlap (fun () ->
          Batch.read_into world
            ~tokens:(Array1.sub (Batch.bodies short) 1 1)
            short);
      let invalid_token =
        "Transform_buffer.read_into: each token must name a live body in this \
         world"
      in
      let shape =
        Shape.create a (Shape.config ())
          (Geometry.circle ~center:Vec2.zero ~radius:0.5)
      in
      World.with_world config (fun other ->
          let foreign = Body.create other (Body.config ()) in
          List.iter
            (fun token ->
              expect_invalid invalid_token (fun () ->
                  Batch.read_into world
                    ~tokens:(tokens [| a_token; token |])
                    short))
            [ stale_token; Body.token foreign; Shape.token shape; 0L; -1L ];
          expect_invalid invalid_token (fun () ->
              Batch.read_into other ~tokens:input short));
      Domain.join
        (Domain.spawn (fun () ->
             expect_invalid
               "Transform_buffer.read_into: world belongs to another domain"
               (fun () -> Batch.read_into world ~tokens:input short)));
      require
        (Batch.rows short = previous
        && (Batch.bodies short).{1} = a_token
        && (Batch.x short).{1} = 42.
        && Batch.world_token short = Some (World.token world)
        && Batch.step_sequence short = None)
        "A refused read changed the destination";
      let exact = Batch.create ~capacity:3 in
      require
        (Batch.read_into world ~tokens:good exact = Copied 3
        && Batch.step_sequence exact = Some 1L
        && World.step_sequence world = 1L)
        "Exact retry did not return the brand new transforms";
      let none = tokens [||] in
      require
        (Batch.read_into world ~tokens:none exact = Copied 0
        && Batch.length exact = 0)
        "An empty read did not replace the valid length";
      World.with_world config (fun other ->
          require
            (Batch.read_into other ~tokens:none exact = Copied 0
            && Batch.world_token exact = Some (World.token other)
            && Batch.step_sequence exact = None)
            "An empty read did not replace the previous source metadata");
      World.destroy world;
      expect_invalid "Transform_buffer.read_into: world is closed" (fun () ->
          Batch.read_into world ~tokens:none exact))

let () =
  List.iter
    (fun capacity ->
      expect_invalid
        "Transform_buffer.create: capacity is outside the supported range"
        (fun () -> Batch.create ~capacity))
    [ -1; (max_int / 24) + 1 ];
  test_order_and_lifetime ();
  test_refusal ();
  Gc.full_major ();
  print_endline "Bulk transform tests passed"
