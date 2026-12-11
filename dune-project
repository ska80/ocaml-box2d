(lang dune 3.25)

(name box2d)

(generate_opam_files true)

(implicit_transitive_deps false)

(authors "Kamil Shakirov")

(maintainers "Kamil Shakirov <kamils80@gmail.com>")

(license MIT)

(package
 (name box2d)
 (synopsis "OCaml bindings for Box2D 3.2.0")
 (description
  "Native bindings for the Box2D 2D physics engine, without graphics dependencies.")
 (depends
  (ocaml
   (and
    (>= 5.5.2)
    (< 6)))
  (dune
   (>= 3.25))
  (dune-configurator
   (>= 3.25))
  (conf-pkg-config :build)))
