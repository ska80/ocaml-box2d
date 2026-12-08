let check_version () =
  match Box2d.version () with
  | { major = 3; minor = 2; revision = 0 } ->
      print_endline "Box2D 3.2.0 (single precision)"
  | _ -> failwith "Unexpected Box2D version"

let check_rejection expected =
  match Box2d.version () with
  | exception
      Box2d.Error
        {
          operation = "Box2d.version";
          kind = Incompatible_native_library;
          message;
        }
    when message = expected ->
      print_endline message
  | _ -> failwith ("Expected an incompatible library error: " ^ expected)

let () =
  match Array.to_list Sys.argv with
  | [ _ ] -> check_version ()
  | [ _; "--expect-incompatible"; message ] -> check_rejection message
  | _ -> invalid_arg "Use version_smoke [--expect-incompatible MESSAGE]"
