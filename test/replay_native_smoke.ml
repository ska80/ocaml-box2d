external replay_native : int -> Replay_fixture.plan -> bytes -> int
  = "ocaml_box2d_test_replay_native"

let () =
  let reference, _ = Replay_fixture.run ~workers:1 () in
  List.iter
    (fun workers ->
      let plan = Replay_fixture.plan in
      let bytes = Replay_fixture.create_trace plan in
      let used = replay_native workers plan bytes in
      let trace = Bytes.sub bytes 0 used in
      let label = Printf.sprintf "Direct C replay with %d worker(s)" workers in
      Replay_fixture.compare ~label reference trace;
      Printf.printf "%s matched OCaml: %s (%d bytes)\n" label
        (Replay_fixture.digest trace)
        used)
    [ 1; 4 ];
  Gc.full_major ()
