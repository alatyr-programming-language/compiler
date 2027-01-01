## Epic #1992 — `str` values the shared IR builds: a `match` with `str` arms (Control Flow §5), the `str`
## field of a constant struct and a `str` module constant, which are their literals (Comptime §1.1), and an element of a fixed array of `str`
## (Types §6.4, §7), its index checked.
## expect: run 42
App := struct { id : usize, version : str }
APP := App(id = 7, version = "1.2.3")
ver := fn() -> str { v : str = APP.version; v }
verlen := fn() -> usize { APP.version.len + APP.id }
NAME := "const"
cname := fn() -> str { n := NAME; n }
clen := fn() -> usize { NAME.len }
pick := fn(i : usize) -> str { names := ["zero", "", "abc"]; names[i] }
last := fn() -> usize { names := ["zero", "", "abc"]; s := names[2]; s.len }
help := fn(k : usize) -> str {
  t := match k { 0 => { "none" }; 1 => { APP.version }; _ => { "many!" } }
  t
}
Kind := enum { Ka, Kb(usize), Kc }
kname := fn(k : Kind) -> str {
  s : str = match k { Ka => { "a" }; Kb(n) => { pick(n) }; Kc => { "" } }
  s
}
same := fn(a : str, b : str) -> bool { a == b }
main := fn() -> i32 {
  if not same(ver(), "1.2.3") or verlen() != 12 { return 1 }
  if not same(pick(0), "zero") or not same(pick(1), "") or not same(pick(2), "abc") or last() != 3 { return 2 }
  if not same(help(0), "none") or not same(help(1), "1.2.3") or not same(help(9), "many!") { return 3 }
  if not same(kname(Kind.Ka), "a") or not same(kname(Kind.Kb(2)), "abc") or not same(kname(Kind.Kc), "") { return 4 }
  if not same(cname(), "const") or not same(NAME, cname()) or clen() != 5 { return 5 }
  42
}
