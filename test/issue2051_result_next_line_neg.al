## #2051 / Grammar §2.6 (SYN-12) — a line that starts with `.` continues the one before, over a comment and a
## blank line too. So the `match` below is read by `.b` before `return` takes it, and is refused like any other
## aggregate used inside the function. It passed for the function's result and answered 0 for 3 on x86_64.
## expect: reject "whose value is a `str`, a struct or another aggregate" "at line 9"
S := struct { a : u64, b : u64, c : u64 }
mk := fn(x : u64) -> S { S(a = x, b = x, c = x) }
f := fn(o : Option(u64)) -> u64 {
  return match o {
    Some(1) => mk(1)
    _ => mk(3)
  }   # the middle field

    .b
}
main := fn() -> u64 { f(Option(u64).None) }
