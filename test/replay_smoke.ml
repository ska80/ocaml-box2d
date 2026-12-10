let () =
  let reference, totals = Replay_fixture.run ~workers:1 () in
  let repeat label workers =
    let trace, _ = Replay_fixture.run ~workers () in
    Replay_fixture.compare ~label reference trace
  in
  repeat "Repeated one-worker replay" 1;
  repeat "Four-worker replay" 4;
  repeat "Repeated four-worker replay" 4;
  let plan = Replay_fixture.plan in
  Printf.printf
    "Replay %d lanes, %d ticks, workers 1/4: %s (%d bytes), events %s\n"
    plan.lanes plan.ticks
    (Replay_fixture.digest reference)
    (Bytes.length reference)
    (String.concat "," (List.map string_of_int (Array.to_list totals)));
  Gc.full_major ()
