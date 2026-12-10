open Box2d

(* Field order matches the test-only C reader. Ticks are numbered from one. *)
type plan = {
  lanes : int;
  ticks : int;
  dt : float;
  substeps : int;
  impulse_tick : int;
  replace_tick : int;
  remove_joint_tick : int;
}

let plan =
  {
    lanes = 128;
    ticks = 144;
    dt = 1. /. 60.;
    substeps = 4;
    impulse_tick = 18;
    replace_tick = 72;
    remove_joint_tick = 108;
  }

(* Keep the comparison exact, not just a comparison of hashes. Each frame
   starts with its byte length (including the length word itself). *)
let create_trace plan = Bytes.create (plan.ticks * ((512 * plan.lanes) + 64))

type writer = { data : bytes; mutable offset : int }

let bits writer word =
  Bytes.set_int32_le writer.data writer.offset word;
  writer.offset <- writer.offset + 4

let integer writer n = bits writer (Int32.of_int n)

let single writer x = bits writer (Int32.bits_of_float x)

let flag writer yes = integer writer (if yes then 1 else 0)

let finish writer = Bytes.sub writer.data 0 writer.offset

let digest trace = Digest.to_hex (Digest.bytes trace)

let compare ~label expected actual =
  if not (Bytes.equal expected actual) then (
    let shared = min (Bytes.length expected) (Bytes.length actual) in
    let byte = ref 0 in
    while !byte < shared && Bytes.get expected !byte = Bytes.get actual !byte do
      incr byte
    done;
    let rec frame tick start =
      if start + 4 > Bytes.length expected then (tick, start)
      else
        let size = Int32.to_int (Bytes.get_int32_le expected start) in
        if size < 4 then failwith "Invalid replay frame length";
        if !byte < start + size then (tick, start)
        else frame (tick + 1) (start + size)
    in
    let tick, start = frame 1 0 in
    let byte_at trace =
      if !byte >= Bytes.length trace then "end of trace"
      else Printf.sprintf "0x%02x" (Char.code (Bytes.get trace !byte))
    in
    failwith
      (Printf.sprintf
         "%s diverged at tick %d, frame byte %d: expected %s, got %s (%s \
          versus %s)"
         label tick (!byte - start) (byte_at expected) (byte_at actual)
         (digest expected) (digest actual)))

module Movement = Event.Movement
module Sensor_begin = Event.Sensor_begin
module Sensor_end = Event.Sensor_end
module Contact_begin = Event.Contact_begin
module Contact_end = Event.Contact_end
module Contact_hit = Event.Contact_hit
module Threshold = Event.Joint_threshold
module Bulk = Transform_buffer
module Distance = Joint.Distance

(* Shapes: floor, sensor, disk, bob, replacement disk. The old and new
   disk identities stay distinct, even if Box2D reuses the native slot. *)
type lane = { bodies : Body.t array; disk : Shape.t; joint : Joint.t }

let static world x y = Body.create world (Body.config ~position:(Vec2.v x y) ())

let dynamic world x y =
  Body.create world (Body.config ~kind:Body.Dynamic ~position:(Vec2.v x y) ())

let disk radius = Geometry.circle ~center:Vec2.zero ~radius

let visitor =
  Shape.config ~sensor_events:true ~contact_events:true ~hit_events:true ()

let build_lane world register_body register_shape register_joint i =
  let x = float i *. 8. in
  let floor = static world x (-0.25) in
  let floor_shape =
    Shape.create floor (Shape.config ())
      (Geometry.box ~half_width:1.5 ~half_height:0.25)
  in
  let sensor =
    Shape.create floor
      (Shape.config ~sensor:true ~sensor_events:true ())
      (Geometry.circle ~center:(Vec2.v 0. 1.) ~radius:1.)
  in
  let falling = dynamic world x 2.5 in
  let drop = Shape.create falling visitor (disk 0.5) in
  let anchor = static world (x +. 3.) 4. in
  let bob = dynamic world (x +. 3.) 3. in
  let bob_shape = Shape.create bob (Shape.config ()) (disk 0.25) in
  let joint =
    Distance.create ~body_a:anchor ~body_b:bob (Distance.config ())
    |> Distance.to_joint
  in
  Joint.set_force_threshold joint (Some 0.);
  let bodies = [| floor; falling; anchor; bob |] in
  Array.iteri
    (fun j body -> register_body (Body.token body) ((4 * i) + j + 1))
    bodies;
  Array.iteri
    (fun j shape -> register_shape (Shape.token shape) ((5 * i) + j + 1))
    [| floor_shape; sensor; drop; bob_shape |];
  register_joint (Joint.token joint) (i + 1);
  { bodies; disk = drop; joint }

let apply_commands plan lanes register_shape tick =
  if tick = plan.impulse_tick then
    Array.iteri
      (fun i lane ->
        let bob = lane.bodies.(3) in
        let impulse = Vec2.v (float ((i mod 7) - 3) *. 0.03125) 0. in
        Body.apply_linear_impulse bob ~impulse ~point:(Body.position bob)
          ~wake:true)
      lanes;
  if tick = plan.replace_tick then
    Array.iteri
      (fun i lane ->
        Shape.destroy lane.disk;
        let body = lane.bodies.(1) in
        Body.set_transform body
          (Transform.v ~position:(Vec2.v (float i *. 8.) 2.5) ~angle:0.);
        Body.set_linear_velocity body Vec2.zero;
        Body.set_angular_velocity body 0.;
        let replacement = Shape.create body visitor (disk 0.375) in
        register_shape (Shape.token replacement) ((5 * i) + 5))
      lanes;
  if tick = plan.remove_joint_tick then
    Array.iteri
      (fun i lane -> if i mod 4 = 0 then Joint.destroy lane.joint)
      lanes

let pair writer first second =
  integer writer first;
  integer writer second

let pose writer x y c s =
  single writer x;
  single writer y;
  single writer c;
  single writer s

let run ?(recipe = plan) ~workers () =
  let world_config =
    World.config ~gravity:(Vec2.v 0. (-10.)) ~workers ~sleep:false
      ~continuous:false ()
  in
  let writer = { data = create_trace recipe; offset = 0 } in
  let totals = Array.make 7 0 in
  World.with_world world_config (fun world ->
      let body_ids = Hashtbl.create (recipe.lanes * 4) in
      let shape_ids = Hashtbl.create (recipe.lanes * 5) in
      let joint_ids = Hashtbl.create recipe.lanes in
      let register_shape = Hashtbl.add shape_ids in
      let lanes =
        Array.init recipe.lanes
          (build_lane world (Hashtbl.add body_ids) register_shape
             (Hashtbl.add joint_ids))
      in
      let bodies =
        Array.init (4 * recipe.lanes) (fun i -> lanes.(i / 4).bodies.(i mod 4))
      in
      let tokens =
        Bigarray.Array1.of_array Bigarray.int64 Bigarray.c_layout
          (Array.map Body.token bodies)
      in
      let transforms = Bulk.create ~capacity:(Array.length bodies) in
      let append family rows write =
        let count = Array.length rows in
        totals.(family) <- totals.(family) + count;
        integer writer count;
        Array.iter write rows
      in
      let body token = Hashtbl.find body_ids token in
      let shape token = Hashtbl.find shape_ids token in
      let joint token = Hashtbl.find joint_ids token in
      let sensor (row : Event.sensor_event) =
        pair writer (shape row.sensor_token) (shape row.visitor_token)
      in
      let contact (row : Event.contact_event) =
        pair writer (shape row.shape_a_token) (shape row.shape_b_token)
      in
      let expect_old_disks family rows old_id =
        let ids = Array.map old_id rows in
        Array.sort Int.compare ids;
        let expected = Array.init recipe.lanes (fun i -> (5 * i) + 3) in
        if ids <> expected then
          failwith (family ^ " did not contain each replaced disk")
      in
      for tick = 1 to recipe.ticks do
        apply_commands recipe lanes register_shape tick;
        World.step world ~dt:recipe.dt ~substeps:recipe.substeps;
        if World.step_sequence world <> Int64.of_int tick then
          failwith "Wrong replay step sequence";
        let frame = writer.offset in
        integer writer 0;
        integer writer tick;
        integer writer (Array.length bodies);
        (match Bulk.read_into world ~tokens transforms with
        | Copied n when n = Array.length bodies -> ()
        | _ -> failwith "Wrong replay transform count");
        Array.iteri
          (fun i handle ->
            integer writer (body (Bulk.bodies transforms).{i});
            pose writer
              (Bulk.x transforms).{i}
              (Bulk.y transforms).{i}
              (Bulk.cosine transforms).{i}
              (Bulk.sine transforms).{i};
            let velocity = Body.linear_velocity handle in
            single writer (Vec2.x velocity);
            single writer (Vec2.y velocity);
            single writer (Body.angular_velocity handle);
            flag writer (Body.is_awake handle))
          bodies;
        append 0 (Movement.read world) (fun (row : Movement.row) ->
            integer writer (body row.body_token);
            pose writer row.x row.y row.cosine row.sine;
            flag writer row.fell_asleep);
        let sensor_ends = Sensor_end.read world
        and contact_ends = Contact_end.read world in
        if tick = recipe.replace_tick then (
          expect_old_disks "Sensor end" sensor_ends (fun row ->
              shape row.Event.visitor_token);
          expect_old_disks "Contact end" contact_ends (fun row ->
              let a = shape row.Event.shape_a_token in
              if a mod 5 = 3 then a else shape row.Event.shape_b_token));
        append 1 (Sensor_begin.read world) sensor;
        append 2 sensor_ends sensor;
        append 3 (Contact_begin.read world) contact;
        append 4 contact_ends contact;
        append 5 (Contact_hit.read world) (fun (row : Contact_hit.row) ->
            pair writer (shape row.shape_a_token) (shape row.shape_b_token);
            pose writer row.point_x row.point_y row.normal_x row.normal_y;
            single writer row.approach_speed);
        append 6 (Threshold.read world) (fun (row : Threshold.row) ->
            integer writer (joint row.joint_token));
        Bytes.set_int32_le writer.data frame
          (Int32.of_int (writer.offset - frame))
      done);
  Array.iteri
    (fun family n ->
      if n = 0 then
        failwith
          (Printf.sprintf "Replay did not exercise event family %d" family))
    totals;
  (finish writer, totals)
