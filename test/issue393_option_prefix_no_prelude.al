## e2e / issue #393 residual item 2 — a DEAD top-level binding whose name merely BEGINS with a
## scanned prelude trigger word must not decide whether an unrelated program compiles.
##
## `cli::ambient_paths` picks a file's ambient prelude by scanning the source TEXT. Every bare-name
## trigger in that block checks the LEADING word boundary; the option-type trigger had no
## TRAILING one, so `Option_marker_unused` — a binding declared here, never read, and of no interest
## to anything below — matched it and pulled the whole base closure in. The name this program
## uses, `sort`, lives in that closure and has no trigger of its own (`assert` and `min` did until #642), so on
## the parent compiler this file BUILDS and RUNS 42, and the very same file without its marker is
## refused. A never-read binding's spelling was the difference between a program and a diagnostic.
##
## With the trailing boundary in place the binding is inert and this file is refused, located on the
## first name it cannot resolve. That refusal is residual item 1 of the same issue surfacing
## honestly — injection is a text scan, and a bare `sort` is reachable by no trigger — not a new
## limit introduced here. The measured cost of the tightening was zero: over `package.al` plus every
## tracked `src/`, `lib/` and `test/` source, 885 result-type and 757 option-type trigger hits
## already carried a trailing boundary and not one fired by prefix match alone.
##
## Its sibling `test/issue393_result_prefix_no_prelude.al` is the same measurement on the other
## word; `test/bare_option_result.al` is the direction that must NOT change — a genuine bare mention,
## in every spelling a real use writes, still pulls the prelude and still runs 42.
Option_marker_unused := 0
mut W : [u64; 3] = [3, 1, 2]
main := fn() -> u64 {
  sort(u64, W[0..3])
  W[2] + 39
}
