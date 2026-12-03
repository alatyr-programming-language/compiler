## e2e / #1960 — the shared IR reads a `mut` global of a niche-folded type, `Option(ptr(T))`, whole.
##
## Types §6.2: `Option(ptr(T))` is exactly pointer-width and `None` is the all-zero word, so the global is
## one cell (#823). The builder reads it as a fresh one-word object copied from the global's address,
## in every position an aggregate takes: a return, a `match` scrutinee, an initializer, an argument.
## Before #1960 each reader below was refused at its first use of the global's name, and x86_64 took
## them from the legacy emitter. Now `check_ir_took` holds that x86_64 selects them from the IR. The
## stores stay legacy (`set`, `clear`), so every IR read meets a legacy store's word.
##
## `shadow` names a PARAMETER like the global: the local binding must win, so it reads its own `u64`.
##
## 42 means every read held. Each miss owns its own code from 100 up.
N := struct { v : u64, next : Option(ptr(mut N)) }
mut GB : Option(ptr(mut N)) = Option.None
mut GT : Option(ptr(mut N)) = Option(ptr(mut N)).None

val := fn(o : Option(ptr(mut N))) -> u64 { match o { Some(q) => { return deref(q).v }; None => { return 0 } }; 0 }
set := fn(q : ptr(mut N)) { GB = Option(ptr(mut N)).Some(q) }
clear := fn() { GB = Option.None }

cur := fn() -> Option(ptr(mut N)) { GB }
by_match := fn() -> u64 { match GB { Some(q) => { deref(q).v }; None => { 1 } } }
by_init := fn() -> u64 {
  o : Option(ptr(mut N)) = GB
  val(o)
}
by_arg := fn() -> u64 { val(GB) }
typed_none := fn() -> bool { match GT { Some(q) => { false }; None => { true } } }
shadow := fn(GB : u64) -> u64 { GB + 1 }

main := fn() -> u8 {
  mut b := N(v = 40, next = Option.None)
  if by_match() != 1 { return 100 }
  if by_arg() != 0 { return 101 }
  if not typed_none() { return 102 }
  set(ptr(mut b))
  if by_match() != 40 { return 103 }
  if by_init() != 40 { return 104 }
  if by_arg() != 40 { return 105 }
  if val(cur()) != 40 { return 106 }
  clear()
  if by_init() != 0 { return 107 }
  if val(cur()) != 0 { return 108 }
  u8(shadow(1) + by_match() + 39)
}
## expect: run 42
