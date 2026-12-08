type version = { major : int; minor : int; revision : int }

type error_kind = Incompatible_native_library

type error = { operation : string; kind : error_kind; message : string }

exception Error of error

external runtime_info : unit -> int * int * int * bool
  = "ocaml_box2d_runtime_info"

let version () =
  let major, minor, revision, double_precision = runtime_info () in
  let incompatible message =
    raise
      (Error
         {
           operation = "Box2d.version";
           kind = Incompatible_native_library;
           message;
         })
  in
  if (major, minor, revision) <> (3, 2, 0) then
    incompatible
      (Printf.sprintf "Loaded Box2D %d.%d.%d, but 3.2.0 is required." major
         minor revision);
  if double_precision then
    incompatible
      "Loaded double-precision Box2D, but single precision is required.";
  { major; minor; revision }
