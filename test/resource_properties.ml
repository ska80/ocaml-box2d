open Box2d
open Property_support

type command =
  | Create_body of int * int * Body.kind
  | Attach of int * int
  | Connect of int * int * int * bool
  | Destroy_body of int
  | Destroy_shape of int
  | Destroy_joint of int
  | Step of int

let slots = 8

let config = World.config ~gravity:Vec2.zero ~sleep:false ()

let circle = Geometry.circle ~center:Vec2.zero ~radius:0.25

let shape_config = Shape.config ()

let generate rng =
  let number n = Random.State.int rng n in
  let slot () = number slots in
  let connect () = Random.State.bool rng in
  let kind () =
    match number 3 with
    | 0 -> Body.Static
    | 1 -> Dynamic
    | _ -> Kinematic
  in
  let rest =
    List.init 128 (fun _ ->
        match number 12 with
        | 0 | 1 | 2 -> Create_body (number 2, slot (), kind ())
        | 3 | 4 -> Attach (slot (), slot ())
        | 5 | 6 -> Connect (slot (), slot (), slot (), connect ())
        | 7 | 8 -> Destroy_body (slot ())
        | 9 -> Destroy_shape (slot ())
        | 10 -> Destroy_joint (slot ())
        | _ -> Step (number 2))
  in
  (* Seed a live pair, a rejected cross-world joint, and slot reuse. Shrinking
     can remove any of these commands; absent slots are no-ops. *)
  [
    Create_body (0, 0, Dynamic);
    Create_body (0, 1, Static);
    Create_body (1, 2, kind ());
    Attach (0, 0);
    Connect (0, 1, 0, connect ());
    Connect (0, 2, 1, connect ());
    Destroy_body 0;
    Create_body (0, 0, kind ());
    Step 0;
  ]
  @ rest

let describe = function
  | Create_body (world, slot, kind) ->
      let kind =
        match kind with
        | Body.Static -> "static"
        | Dynamic -> "dynamic"
        | Kinematic -> "kinematic"
      in
      Printf.sprintf "body w%d b%d %s" world slot kind
  | Attach (body, shape) -> Printf.sprintf "shape b%d s%d" body shape
  | Connect (a, b, joint, weld) ->
      Printf.sprintf "%s b%d b%d j%d"
        (if weld then "weld" else "distance")
        a b joint
  | Destroy_body n -> Printf.sprintf "destroy b%d" n
  | Destroy_shape n -> Printf.sprintf "destroy s%d" n
  | Destroy_joint n -> Printf.sprintf "destroy j%d" n
  | Step n -> Printf.sprintf "step w%d" n

type body_state = {
  body : Body.t;
  body_token : int64;
  owner : int;
  kind : Body.kind;
  mutable body_live : bool;
}

type shape_state = {
  shape : Shape.t;
  shape_token : int64;
  parent : body_state;
  mutable shape_live : bool;
}

type joint_state = {
  joint : Joint.t;
  joint_token : int64;
  a : body_state;
  b : body_state;
  mutable joint_live : bool;
}

let shape_alive entry = entry.shape_live && entry.parent.body_live

let joint_alive entry =
  entry.joint_live && entry.a.body_live && entry.b.body_live

let available live = function
  | None -> true
  | Some entry -> not (live entry)

let found live equal expected = function
  | Some actual -> live && equal expected actual
  | None -> not live

let exercise commands =
  let body_history = ref []
  and shape_history = ref []
  and joint_history = ref [] in
  World.with_world config (fun first ->
      World.with_world config (fun second ->
          let worlds = [| first; second |] in
          let sequences = [| 0L; 0L |] in
          let bodies = Array.make slots None
          and shapes = Array.make slots None
          and joints = Array.make slots None in
          let issued = Hashtbl.create 32 in
          let remember token =
            require
              (token > 0L && not (Hashtbl.mem issued token))
              "Reissued a world or resource token";
            Hashtbl.add issued token ()
          in
          Array.iter (fun world -> remember (World.token world)) worlds;
          let check_model () =
            List.iter
              (fun entry ->
                require
                  (Body.token entry.body = entry.body_token)
                  "Body token changed";
                require
                  (found entry.body_live Body.equal entry.body
                     (Body.find worlds.(entry.owner) entry.body_token))
                  "Body lookup disagrees with lifetime model";
                require
                  (Option.is_none
                     (Body.find worlds.(1 - entry.owner) entry.body_token))
                  "Foreign body resolved";
                if entry.body_live then
                  require
                    (Body.kind entry.body = entry.kind)
                    "Body kind changed unexpectedly"
                else
                  invalid "Body.set_transform" (fun () ->
                      Body.set_transform entry.body Transform.identity))
              !body_history;
            List.iter
              (fun entry ->
                let owner = entry.parent.owner in
                let live = shape_alive entry in
                require
                  (Shape.token entry.shape = entry.shape_token)
                  "Shape token changed";
                require
                  (found live Shape.equal entry.shape
                     (Shape.find worlds.(owner) entry.shape_token))
                  "Shape lookup disagrees with lifetime model";
                require
                  (Option.is_none
                     (Shape.find worlds.(1 - owner) entry.shape_token))
                  "Foreign shape resolved";
                if live then
                  require
                    (Body.equal (Shape.body entry.shape) entry.parent.body)
                    "Shape owner changed"
                else
                  invalid "Shape.set_density" (fun () ->
                      Shape.set_density entry.shape 2.))
              !shape_history;
            List.iter
              (fun entry ->
                let owner = entry.a.owner in
                let live = joint_alive entry in
                require
                  (Joint.token entry.joint = entry.joint_token)
                  "Joint token changed";
                require
                  (found live Joint.equal entry.joint
                     (Joint.find worlds.(owner) entry.joint_token))
                  "Joint lookup disagrees with lifetime model";
                require
                  (Option.is_none
                     (Joint.find worlds.(1 - owner) entry.joint_token))
                  "Foreign joint resolved";
                if live then
                  let a, b = Joint.bodies entry.joint in
                  require
                    (Body.equal a entry.a.body && Body.equal b entry.b.body)
                    "Joint endpoints changed"
                else
                  invalid "Joint.set_collide_connected" (fun () ->
                      Joint.set_collide_connected entry.joint true))
              !joint_history
          in
          let create_joint a b weld live =
            if weld then
              let local_frame_a =
                if live then
                  Transform.v
                    ~position:
                      (Vec2.sub (Body.position b.body) (Body.position a.body))
                    ~angle:0.
                else Transform.identity
              in
              Joint.Weld.create ~body_a:a.body ~body_b:b.body
                (Joint.Weld.config ~local_frame_a ())
              |> Joint.Weld.to_joint
            else
              let rest_length =
                if live then
                  max 0.01
                    (abs_float
                       (Vec2.x (Body.position b.body)
                       -. Vec2.x (Body.position a.body)))
                else 1.
              in
              Joint.Distance.create ~body_a:a.body ~body_b:b.body
                (Joint.Distance.config ~rest_length ())
              |> Joint.Distance.to_joint
          in
          let apply = function
            | Create_body (owner, slot, kind) ->
                if available (fun b -> b.body_live) bodies.(slot) then (
                  let position = Vec2.v (8. *. float slot) 0. in
                  let body =
                    Body.create worlds.(owner) (Body.config ~kind ~position ())
                  in
                  let body_token = Body.token body in
                  remember body_token;
                  let entry =
                    { body; body_token; owner; kind; body_live = true }
                  in
                  bodies.(slot) <- Some entry;
                  body_history := entry :: !body_history)
            | Attach (body_slot, slot) -> (
                match bodies.(body_slot) with
                | Some parent when available shape_alive shapes.(slot) ->
                    let create () =
                      Shape.create parent.body shape_config circle
                    in
                    if parent.body_live then (
                      let shape = create () in
                      let shape_token = Shape.token shape in
                      remember shape_token;
                      let entry =
                        { shape; shape_token; parent; shape_live = true }
                      in
                      shapes.(slot) <- Some entry;
                      shape_history := entry :: !shape_history)
                    else invalid "Shape.create" create
                | _ -> ())
            | Connect (a_slot, b_slot, slot, weld) -> (
                match (bodies.(a_slot), bodies.(b_slot)) with
                | Some a, Some b when available joint_alive joints.(slot) ->
                    let live =
                      a.body_live && b.body_live && a.owner = b.owner
                      && a_slot <> b_slot
                    in
                    if live then (
                      let joint = create_joint a b weld live in
                      let joint_token = Joint.token joint in
                      remember joint_token;
                      let entry =
                        { joint; joint_token; a; b; joint_live = true }
                      in
                      joints.(slot) <- Some entry;
                      joint_history := entry :: !joint_history)
                    else
                      invalid
                        (if weld then "Joint.Weld.create"
                         else "Joint.Distance.create")
                        (fun () -> create_joint a b weld live)
                | _ -> ())
            | Destroy_body slot ->
                Option.iter
                  (fun entry ->
                    Body.destroy entry.body;
                    Body.destroy entry.body;
                    entry.body_live <- false)
                  bodies.(slot)
            | Destroy_shape slot ->
                Option.iter
                  (fun entry ->
                    Shape.destroy entry.shape;
                    Shape.destroy entry.shape;
                    entry.shape_live <- false)
                  shapes.(slot)
            | Destroy_joint slot ->
                Option.iter
                  (fun entry ->
                    Joint.destroy entry.joint;
                    Joint.destroy entry.joint;
                    entry.joint_live <- false)
                  joints.(slot)
            | Step owner ->
                World.step worlds.(owner) ~dt:(1. /. 60.) ~substeps:4;
                sequences.(owner) <- Int64.succ sequences.(owner);
                require
                  (World.step_sequence worlds.(owner) = sequences.(owner))
                  "Step sequence changed out of order"
          in
          List.iter
            (fun command ->
              apply command;
              check_model ())
            commands));
  List.iter
    (fun entry ->
      require
        (Body.token entry.body = entry.body_token)
        "Closing the world changed a body token";
      invalid "Body.kind" (fun () -> Body.kind entry.body);
      Body.destroy entry.body)
    !body_history;
  List.iter
    (fun entry ->
      invalid "Shape.body" (fun () -> Shape.body entry.shape);
      Shape.destroy entry.shape)
    !shape_history;
  List.iter
    (fun entry ->
      invalid "Joint.bodies" (fun () -> Joint.bodies entry.joint);
      Joint.destroy entry.joint)
    !joint_history

let run seed =
  Property_support.run ~suite:"resources" ~seed ~generate ~check:exercise
    ~describe
