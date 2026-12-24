## expect: run 40
## Issue #44, #2245, Control Flow §7.2: a labelled `break outer <expr>` carries a struct out of a nested loop,
## and the value loop has it whole. WAT trapped here while its scalar loop block was the only form, and
## x86_64 refused the program.
Pt := struct { x : u64, y : u64 }

main := fn() -> u64 {
  x := @label(outer) loop {
    loop { break outer Pt(x = 40, y = 2) }
    break Pt(x = 0, y = 0)
  }
  x.x
}
