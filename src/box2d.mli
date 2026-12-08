(** OCaml bindings for Box2D. *)

type version = { major : int; minor : int; revision : int }

type error_kind = Incompatible_native_library

type error = { operation : string; kind : error_kind; message : string }

exception Error of error

val version : unit -> version
(** Return the version of the loaded Box2D library. Raise [Error] if the library
    reports a version other than 3.2.0 or uses double precision. This function
    does not create a world. *)
