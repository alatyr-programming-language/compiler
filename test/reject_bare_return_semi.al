## `return;` in a body with a result `-> T` leaves the result unwritten (Functions §3.4, Control Flow §7.3).
pick := fn(v : u64) -> u64 {
  if v == 1 { return; }
  42
}
main := fn() -> u64 { pick(1) }
## expect: reject "a BARE `return` in a body with a result" "at line 3"
