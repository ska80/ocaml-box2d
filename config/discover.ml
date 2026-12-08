module C = Configurator.V1

let required_version = "3.2.0"

let use_checkout_install () =
  let custom_root =
    List.exists
      (fun var -> Option.is_some (Sys.getenv_opt var))
      [ "PKG_CONFIG_LIBDIR"; "PKG_CONFIG_SYSROOT_DIR" ]
  in
  match Sys.getenv_opt "DUNE_SOURCEROOT" with
  | Some root when not custom_root ->
      let dir = Filename.concat root ".box2d/lib/pkgconfig" in
      if Sys.file_exists (Filename.concat dir "box2d.pc") then (
        let path =
          match Sys.getenv_opt "PKG_CONFIG_PATH" with
          | None | Some "" -> dir
          | Some path -> path ^ ":" ^ dir
        in
        Unix.putenv "PKG_CONFIG_PATH" path;
        Some dir)
      else None
  | _ -> None

let canonical_path path =
  try Unix.realpath path with Unix.Unix_error _ -> path

let checkout_runpath local_dir query =
  match local_dir with
  | Some dir
    when canonical_path (query "--variable=pcfiledir") = canonical_path dir ->
      let libdir = query "--variable=libdir" in
      if Filename.is_relative libdir then
        C.die "The checkout's box2d.pc must report an absolute libdir.";
      [ "-Wl,-rpath," ^ canonical_path libdir ]
  | _ -> []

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
        "pkg-config %s box2d failed. Install Box2D %s with sh \
         scripts/install-box2d.sh, or set PKG_CONFIG_PATH.\n\
         %s"
        flag required_version
        (String.trim result.stderr);
    String.trim result.stdout

let () =
  C.main ~name:"box2d" (fun c ->
      let local_dir = use_checkout_install () in
      let query = pkg_query c in
      let version = query "--modversion" in
      if version <> required_version then
        C.die "pkg-config reports Box2D %s, but %s is required." version
          required_version;
      let flags flag = query flag |> C.Flags.extract_blank_separated_words in
      let cflags = flags "--cflags" in
      let libs = flags "--libs" @ checkout_runpath local_dir query in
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
