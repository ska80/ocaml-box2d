open Box2d
module SB = Event.Sensor_begin
module SE = Event.Sensor_end
module CB = Event.Contact_begin
module CE = Event.Contact_end
module Hit = Event.Contact_hit

type visitor = {
  body : Body.t;
  inside : Transform.t;
  outside : Transform.t;
  impact : Vec2.t;
}

type scene = { visitors : visitor array; labels : (int64, int) Hashtbl.t }

type buffers = {
  sensor_begin : SB.buffer;
  sensor_end : SE.buffer;
  contact_begin : CB.buffer;
  contact_end : CE.buffer;
  contact_hit : Hit.buffer;
}

let prepare world count =
  let geometry = Geometry.circle ~center:Vec2.zero ~radius:0.5 in
  let sensor = Shape.config ~sensor:true ~sensor_events:true () in
  let solid = Shape.config ~contact_events:true ~hit_events:true () in
  let visitor_shape =
    Shape.config ~sensor_events:true ~contact_events:true ~hit_events:true ()
  in
  let impact = Vec2.v 0. (-4.) in
  let labels = Hashtbl.create (2 * count) in
  let visitors =
    Array.init count (fun i ->
        let x = float (i mod 256 * 4) and y = float (i / 256 * 4) in
        let sensing = i mod 4 >= 2 in
        let fixed = Body.create world (Body.config ~position:(Vec2.v x y) ()) in
        let target =
          Shape.create fixed (if sensing then sensor else solid) geometry
        in
        let outside_position = Vec2.v x (y +. 2.) in
        let body =
          Body.create world
            (Body.config ~kind:Dynamic ~position:outside_position ())
        in
        let shape = Shape.create body visitor_shape geometry in
        Hashtbl.add labels (Shape.token target) ((2 * i) + 1);
        Hashtbl.add labels (Shape.token shape) ((2 * i) + 2);
        {
          body;
          inside = Transform.v ~position:(Vec2.v x (y +. 0.875)) ~angle:0.;
          outside = Transform.v ~position:outside_position ~angle:0.;
          impact = (if sensing then Vec2.zero else impact);
        })
  in
  { visitors; labels }

let place scene tick =
  Array.iteri
    (fun i visitor ->
      let inside = (i + tick) mod 2 <> 0 in
      Body.set_transform visitor.body
        (if inside then visitor.inside else visitor.outside);
      Body.set_linear_velocity visitor.body
        (if inside then visitor.impact else Vec2.zero))
    scene.visitors

let create_buffers scene =
  let capacity = Array.length scene.visitors / 4 in
  {
    sensor_begin = SB.create ~capacity;
    sensor_end = SE.create ~capacity;
    contact_begin = CB.create ~capacity;
    contact_end = CE.create ~capacity;
    contact_hit = Hit.create ~capacity;
  }

let expect label expected = function
  | Copied count when count = expected -> ()
  | Copied count ->
      failwith
        (Printf.sprintf "%s: expected %d rows, copied %d" label expected count)
  | Need_capacity count ->
      failwith (Printf.sprintf "%s: needed capacity %d" label count)

let copy_into world scene ~tick buffers =
  let begins = Array.length scene.visitors / 4 in
  let ends = if tick = 1 then 0 else begins in
  expect "Sensor begin" begins (SB.copy_into world buffers.sensor_begin);
  expect "Sensor end" ends (SE.copy_into world buffers.sensor_end);
  expect "Contact begin" begins (CB.copy_into world buffers.contact_begin);
  expect "Contact end" ends (CE.copy_into world buffers.contact_end);
  expect "Contact hit" begins (Hit.copy_into world buffers.contact_hit)

let pairs f b =
  f (SB.length b.sensor_begin)
    (SB.sensors b.sensor_begin)
    (SB.visitors b.sensor_begin);
  f (SE.length b.sensor_end) (SE.sensors b.sensor_end)
    (SE.visitors b.sensor_end);
  f
    (CB.length b.contact_begin)
    (CB.shapes_a b.contact_begin)
    (CB.shapes_b b.contact_begin);
  f (CE.length b.contact_end)
    (CE.shapes_a b.contact_end)
    (CE.shapes_b b.contact_end)

let process buffers =
  let sum = ref 0. in
  pairs
    (fun count a b ->
      for i = 0 to count - 1 do
        if a.{i} <= 0L || b.{i} <= 0L then
          failwith "Invalid copied event identity";
        sum := !sum +. 1.
      done)
    buffers;
  let hits = buffers.contact_hit in
  let a = Hit.shapes_a hits and b = Hit.shapes_b hits in
  let px = Hit.point_x hits and py = Hit.point_y hits in
  let nx = Hit.normal_x hits
  and ny = Hit.normal_y hits
  and speed = Hit.approach_speed hits in
  for i = 0 to Hit.length hits - 1 do
    if a.{i} <= 0L || b.{i} <= 0L then failwith "Invalid copied hit identity";
    let row = 1. +. px.{i} +. py.{i} +. nx.{i} +. ny.{i} +. speed.{i} in
    sum := !sum +. row
  done;
  !sum

let fingerprint scene buffers =
  let hash = ref 0x811c9dc5l in
  let word x = hash := Int32.mul (Int32.logxor !hash x) 16_777_619l in
  let label token = word (Int32.of_int (Hashtbl.find scene.labels token)) in
  pairs
    (fun count a b ->
      word (Int32.of_int count);
      for i = 0 to count - 1 do
        label a.{i};
        label b.{i}
      done)
    buffers;
  let h = buffers.contact_hit in
  let a = Hit.shapes_a h and b = Hit.shapes_b h in
  let px = Hit.point_x h and py = Hit.point_y h in
  let nx = Hit.normal_x h
  and ny = Hit.normal_y h
  and speed = Hit.approach_speed h in
  word (Int32.of_int (Hit.length h));
  for i = 0 to Hit.length h - 1 do
    label a.{i};
    label b.{i};
    word (Int32.bits_of_float px.{i});
    word (Int32.bits_of_float py.{i});
    word (Int32.bits_of_float nx.{i});
    word (Int32.bits_of_float ny.{i});
    word (Int32.bits_of_float speed.{i})
  done;
  !hash
