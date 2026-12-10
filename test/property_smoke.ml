let () =
  let seed = ref None and suite = ref None in
  let suites =
    [
      ("resources", Resource_properties.run);
      ("geometry", Geometry_properties.run);
      ("buffers", Buffer_properties.run);
    ]
  in
  Arg.parse
    [
      ( "--seed",
        Arg.Int
          (fun n ->
            if n < 0 then raise (Arg.Bad "Seed must be nonnegative");
            seed := Some n),
        "Seed Run a single seed (decimal or hexadecimal)" );
      ( "--suite",
        Arg.String
          (fun name ->
            if not (List.mem_assoc name suites) then
              raise (Arg.Bad ("Unknown suite: " ^ name));
            suite := Some name),
        "Suite Run resources, geometry, or buffers" );
    ]
    (fun arg -> raise (Arg.Bad ("Unexpected argument: " ^ arg)))
    "Run deterministic Box2d property tests";
  let seeds =
    match !seed with
    | Some n -> [ n ]
    | None -> List.init 32 (fun i -> 0x5100 + i)
  in
  let selected =
    match !suite with
    | Some name -> [ (name, List.assoc name suites) ]
    | None -> suites
  in
  Property_support.test_minimizer ();
  List.iter
    (fun (name, run) ->
      let inputs =
        List.fold_left (fun count seed -> count + run seed) 0 seeds
      in
      Printf.printf "Property %s: %d seed(s), %d inputs passed\n%!" name
        (List.length seeds) inputs)
    selected;
  Gc.full_major ()
