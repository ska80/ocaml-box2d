open Box2d

let require condition message = if not condition then failwith message

let expect_invalid f =
  match f () with
  | exception Invalid_argument _ -> ()
  | _ -> failwith "Expected Invalid_argument"

let test_values () =
  let v = Vec2.v 1. 2. in
  let w = Vec2.v 3. (-4.) in
  let sum = Vec2.add v w in
  require (Vec2.x sum = 4. && Vec2.y sum = -2.) "Wrong vector sum";
  let diff = Vec2.sub sum v in
  require (Vec2.x diff = 3. && Vec2.y diff = -4.) "Wrong vector difference";
  let scaled = Vec2.scale 2. v in
  require (Vec2.x scaled = 2. && Vec2.y scaled = 4.) "Wrong vector scale";
  let max_single = Int32.float_of_bits 0x7f7fffffl in
  let large = Vec2.v max_single (-.max_single) in
  List.iter
    (fun x ->
      expect_invalid (fun () -> Vec2.v x 0.);
      expect_invalid (fun () -> Vec2.v 0. x);
      expect_invalid (fun () -> Vec2.scale x v))
    [
      nan;
      infinity;
      neg_infinity;
      Float.succ max_single;
      -.Float.succ max_single;
    ];
  expect_invalid (fun () -> Vec2.add large large);
  expect_invalid (fun () -> Vec2.sub large (Vec2.scale (-1.) large));
  let t = Transform.v ~position:(Vec2.v 3. 4.) ~angle:(2.5 *. Float.pi) in
  let p = Transform.apply t (Vec2.v 2. 0.) in
  require
    (abs_float (Vec2.x p -. 3.) < 1e-12 && abs_float (Vec2.y p -. 6.) < 1e-12)
    "Wrong wrapped rotation or translation";
  let t = Transform.v ~position:Vec2.zero ~angle:Float.pi in
  require
    (Transform.angle t = -.Float.pi)
    "The upper angle endpoint is not wrapped";
  let p = Transform.apply Transform.identity v in
  require
    (Vec2.x p = Vec2.x v && Vec2.y p = Vec2.y v)
    "Wrong identity transform";
  expect_invalid (fun () -> Transform.v ~position:v ~angle:nan);
  expect_invalid (fun () -> Transform.v ~position:v ~angle:infinity);
  expect_invalid (fun () ->
      Transform.apply (Transform.v ~position:large ~angle:0.) large)

let test_destroy () =
  let config = World.config () in
  let first = World.create config in
  let token = World.token first in
  require (token > 0L) "Expected a positive binding token";
  World.destroy first;
  World.destroy first;
  let next_token = ref token in
  for _ = 1 to 256 do
    World.with_world config (fun next ->
        require (not (World.equal first next)) "Reused a stale world token";
        require (World.equal next next) "A world must equal itself";
        let token = World.token next in
        require (token > !next_token) "World tokens must increase";
        next_token := token;
        expect_invalid (fun () -> World.step first ~dt:(1. /. 60.) ~substeps:4);
        World.destroy first;
        World.step next ~dt:(1. /. 60.) ~substeps:4)
  done;
  require (World.token first = token) "Destroying a world changed its token"

let test_step () =
  require (World.max_workers = 32) "Unexpected Box2D worker limit";
  List.iter
    (fun workers -> expect_invalid (fun () -> World.config ~workers ()))
    [ -1; 0; World.max_workers + 1; max_int ];
  List.iter
    (fun workers ->
      let config =
        World.config ~gravity:Vec2.zero ~workers ~sleep:false ~continuous:false
          ()
      in
      World.with_world config (fun world ->
          World.step world ~dt:(1. /. 60.) ~substeps:1;
          World.step world ~dt:(1. /. 60.) ~substeps:64;
          List.iter
            (fun substeps ->
              expect_invalid (fun () -> World.step world ~dt:0.01 ~substeps))
            [ min_int; 0; 65; max_int ];
          List.iter
            (fun dt ->
              expect_invalid (fun () -> World.step world ~dt ~substeps:4))
            [ -1.; -0.; 0.; nan; infinity; 1e50; 1e-300; 1e-40; 1e-38 ];
          World.step world ~dt:(1. /. 60.) ~substeps:4))
    [ 1; 2; World.max_workers ]

let test_wrong_domain () =
  World.with_world (World.config ()) (fun world ->
      Domain.spawn (fun () ->
          expect_invalid (fun () -> World.step world ~dt:0.01 ~substeps:1);
          expect_invalid (fun () -> World.destroy world);
          expect_invalid (fun () -> World.token world);
          expect_invalid (fun () -> World.equal world world))
      |> Domain.join;
      World.step world ~dt:0.01 ~substeps:1)

let () =
  test_values ();
  test_destroy ();
  test_step ();
  test_wrong_domain ();
  Gc.full_major ();
  print_endline "World and value smoke tests passed"
