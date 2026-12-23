## `comptime for` types its range by the same rule as `for` (Control Flow §6, CF-13; Comptime §8.3): a
## signed and an unsigned bound have no common type. A named constant is a binding of its own type, not a
## constant expression (Comptime §1.1).
## Parent `89cf5a14` (x86_64, omen): accepted, ran to 4.
N : u64 = 5
M : i64 = 1
main := fn() -> u64 {
  mut s : u64 = 0
  comptime for i in M..N { s = s + 1 }
  s
}
## expect: reject "integers of opposite signedness" "at line 9"
