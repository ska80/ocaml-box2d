exception Violation of string

let require condition rule = if not condition then raise (Violation rule)

let invalid operation f =
  match f () with
  | exception Invalid_argument message
    when String.starts_with ~prefix:(operation ^ ":") message ->
      ()
  | _ -> raise (Violation ("Expected Invalid_argument from " ^ operation))

let failure check cases =
  match check cases with
  | () -> None
  | exception Violation rule -> Some ("Property failed: " ^ rule)
  | exception exn -> Some ("Unexpected exception: " ^ Printexc.to_string exn)

(* Check every single deletion, restarting after each successful reduction.
   This gives a one-deletion-minimal witness, not a globally smallest one. *)
let minimize still_fails cases =
  let rec remove prefix = function
    | [] -> List.rev prefix
    | head :: tail ->
        let shorter = List.rev_append prefix tail in
        if still_fails shorter then remove [] shorter
        else remove (head :: prefix) tail
  in
  remove [] cases

let test_minimizer () =
  let check cases =
    (match List.drop_while (( <> ) 2) cases with
    | [] -> ()
    | _ :: tail -> require (not (List.mem 3 tail)) "Ordered failure");
    require (not (List.mem 1 cases)) "Unrelated failure"
  in
  let cases = [ 0; 3; 2; 1; 3; 2; 0 ] in
  let target = Some "Property failed: Ordered failure" in
  require
    (failure check cases = target)
    "Failure minimizer fixture did not fail";
  require
    (minimize (fun trial -> failure check trial = target) cases = [ 2; 3 ])
    "Failure minimizer lost the required order or kept a different failure"

let run ~suite ~seed ~generate ~check ~describe =
  let cases = generate (Random.State.make [| seed |]) in
  match failure check cases with
  | None -> List.length cases
  | Some problem ->
      Printf.eprintf "%s (suite %s, seed 0x%x)\n" problem suite seed;
      Printf.eprintf "Replay with --suite %s --seed 0x%x\n%!" suite seed;
      let witness =
        minimize (fun trial -> failure check trial = Some problem) cases
      in
      Printf.eprintf "Reduced case: %d of %d entries\n" (List.length witness)
        (List.length cases);
      List.iter (fun input -> Printf.eprintf "  %s\n" (describe input)) witness;
      failwith "A seeded property failed"
