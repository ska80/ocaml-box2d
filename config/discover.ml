module C = Configurator.V1

let required_version = "3.2.0"

let pkg_query c =
  let program =
    Sys.getenv_opt "PKG_CONFIG" |> Option.value ~default:"pkg-config"
  in
  let executable =
    match C.which c program with
    | Some path -> path
    | None ->
        C.die "Cannot find %s. Install pkg-config or set PKG_CONFIG." program
  in
  let extra_args =
    Sys.getenv_opt "PKG_CONFIG_ARGN"
    |> Option.value ~default:"" |> C.Flags.extract_blank_separated_words
  in
  fun flag ->
    let result = C.Process.run c executable (extra_args @ [ flag; "box2d" ]) in
    if result.exit_code <> 0 then
      C.die
        "pkg-config %s box2d failed. Install Box2D %s and set PKG_CONFIG_PATH.\n\
         %s"
        flag required_version
        (String.trim result.stderr);
    String.trim result.stdout

let () =
  C.main ~name:"box2d" (fun c ->
      let query = pkg_query c in
      let version = query "--modversion" in
      if version <> required_version then
        C.die "pkg-config reports Box2D %s, but %s is required." version
          required_version;
      let flags flag = query flag |> C.Flags.extract_blank_separated_words in
      let cflags = flags "--cflags" in
      let libs = flags "--libs" in
      let probe = In_channel.with_open_bin "probe.c" In_channel.input_all in
      let probe_flags =
        [
          "-std=c17";
          "-Wall";
          "-Wextra";
          "-Werror=implicit-function-declaration";
        ]
      in
      if not (C.c_test c ~c_flags:(cflags @ probe_flags) ~link_flags:libs probe)
      then
        C.die
          "Box2D ABI probe failed. Use matching headers and a single-precision \
           Box2D %s library."
          required_version;
      C.Flags.write_sexp "c_flags.sexp" cflags;
      C.Flags.write_sexp "c_library_flags.sexp" libs)
