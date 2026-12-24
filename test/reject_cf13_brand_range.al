## A brand bound and a plain integer bound have no common type — a brand crossing is always explicit
## (Types §4.2, §4.3) — so the range is ill-formed (Control Flow §6, CF-13).
## Parent `89cf5a14` (x86_64, omen): accepted, ran to 3.
Id := brand(u64)
main := fn() -> u64 {
  lo : u64 = 0
  hi := Id(3)
  mut s : u64 = 0
  for i in lo..hi { s = s + 1 }
  s
}
## expect: reject "brand conversion" "at line 9"
