## #2051 — a string literal as a payload sub-pattern is compared by its bytes.
## expect: run 42
name := fn(o : Option(str)) -> u64 {
  match o { Some("ab") => 1; Some("cd") => 2; Some(s) => s.len(); None => 9 }
}
main := fn() -> u64 {
  if name(Option(str).Some("ab")) != 1 { return 1 }
  if name(Option(str).Some("cd")) != 2 { return 2 }
  if name(Option(str).Some("xyzw")) != 4 { return 3 }
  if name(Option(str).None) != 9 { return 4 }
  42
}
