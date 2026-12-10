open Box2d
open Property_support

type case =
  | Circle of float * float
  | Polygon of int * float * float * float * float * int
  | Edge of float * float
  | Invalid_number of float
  | Oversized_circle of float

let generate rng =
  let pick values = values.(Random.State.int rng (Array.length values)) in
  let range hi = Random.State.float rng hi in
  List.init 40 (fun i ->
      match i mod 5 with
      | 0 -> Circle (0.125 +. range 2., pick [| 0.; 0.25; 1.; 3.5 |])
      | 1 ->
          let n =
            3 + Random.State.int rng (Geometry.max_polygon_vertices - 2)
          in
          Polygon
            ( n,
              0.75 +. range 2.,
              range (2. *. Float.pi),
              range 6. -. 3.,
              range 6. -. 3.,
              Random.State.int rng n )
      | 2 ->
          Edge
            ( pick [| 0.; 1.; 1024.; 16777216. |],
              pick [| 0.; 0.0049; 0.005; 0.0051; 0.006; 0.25; 1.; 2. |] )
      | 3 ->
          Invalid_number
            (pick [| nan; infinity; neg_infinity; -0.25; 1e-100; 1e300 |])
      | _ -> Oversized_circle (1e20 *. (1. +. range 10.)))

let describe = function
  | Circle (radius, density) ->
      Printf.sprintf "circle radius=%.17g density=%.17g" radius density
  | Polygon (n, radius, angle, x, y, start) ->
      Printf.sprintf
        "polygon n=%d radius=%.17g angle=%.17g x=%.17g y=%.17g start=%d" n
        radius angle x y start
  | Edge (origin, span) ->
      Printf.sprintf "edge origin=%.17g span=%.17g" origin span
  | Invalid_number n -> Printf.sprintf "invalid number %.17g" n
  | Oversized_circle radius ->
      Printf.sprintf "oversized circle radius=%.17g" radius

let single f = Int32.float_of_bits (Int32.bits_of_float f)

let circle radius = Geometry.circle ~center:Vec2.zero ~radius

let near rule expected actual =
  require
    (abs_float (expected -. actual) <= 0.0005 *. max 1. (abs_float expected))
    rule

let attached body density geometry f =
  let shape = Shape.create body (Shape.config ~density ()) geometry in
  Fun.protect ~finally:(fun () -> Shape.destroy shape) f

let test_case body = function
  | Circle (radius, density) ->
      let radius = single radius in
      let mass = Float.pi *. radius *. radius *. density in
      attached body density (circle radius) (fun () ->
          near "Circle mass differs from its area times density" mass
            (Body.mass body);
          near "Circle inertia differs from its analytic value"
            (0.5 *. mass *. radius *. radius)
            (Body.rotational_inertia body))
  | Polygon (n, radius, angle, x, y, start) ->
      let stride = 2. *. Float.pi /. float n in
      let points =
        Array.init n (fun i ->
            let theta = angle +. (float ((start + i) mod n) *. stride) in
            Vec2.v (x +. (radius *. cos theta)) (y +. (radius *. sin theta)))
      in
      let geometry = Geometry.convex_polygon points in
      let reversed = Array.init n (fun i -> points.(n - 1 - i)) in
      invalid "Geometry.convex_polygon" (fun () ->
          Geometry.convex_polygon reversed);
      Array.fill points 0 n Vec2.zero;
      let area = 0.5 *. float n *. radius *. radius *. sin stride in
      attached body 1. geometry (fun () ->
          near "Copied cyclic polygon has the wrong mass" area (Body.mass body))
  | Edge (origin, span) ->
      let a = Vec2.v origin 0. and b = Vec2.v (origin +. span) 0. in
      let spacing = abs_float (single (origin +. span) -. single origin) in
      let segment () = Geometry.segment ~point1:a ~point2:b in
      let capsule () = Geometry.capsule ~center1:a ~center2:b ~radius:0.25 in
      if spacing > single 0.005 then (
        let edge = segment () and hull = capsule () in
        if origin <= 1. then (
          attached body 1. edge (fun () ->
              require (Body.mass body = 0.) "Segment contributed mass");
          attached body 1. hull (fun () ->
              near "Capsule mass differs from its analytic area"
                ((0.5 *. spacing) +. (Float.pi /. 16.))
                (Body.mass body))))
      else (
        invalid "Geometry.segment" segment;
        invalid "Geometry.capsule" capsule)
  | Invalid_number n ->
      invalid "Geometry.circle" (fun () -> circle n);
      invalid "Shape.config" (fun () -> Shape.config ~density:n ())
  | Oversized_circle radius ->
      attached body 1. (circle 0.5) (fun () ->
          let mass = Body.mass body
          and inertia = Body.rotational_inertia body in
          let candidate = circle radius in
          invalid "Shape.create" (fun () ->
              Shape.create body (Shape.config ()) candidate);
          require
            (Body.mass body = mass && Body.rotational_inertia body = inertia)
            "Rejecting a native geometry changed body mass")

let exercise cases =
  World.with_world (World.config ()) (fun world ->
      let body = Body.create world (Body.config ~kind:Dynamic ()) in
      List.iter
        (fun case ->
          test_case body case;
          require
            (Body.mass body = 0.)
            "Geometry cleanup did not restore zero mass")
        cases)

let run seed =
  Property_support.run ~suite:"geometry" ~seed ~generate ~check:exercise
    ~describe
