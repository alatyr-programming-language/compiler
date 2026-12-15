## Issue #452 / Stdlib appendix §3.6 — an external package must reach the fifth enumerated `str`
## operation through its public QUALIFIED path. §3.6 lists it as
## `str_at(in p : ptr(u8), in n : usize) -> str` — "raw view: the `n` bytes at `p`", the raw
## inverse of `bytes`, viewing the bytes at a pointer in ONE step
## (`ptr(u8)` -> `[u8]` -> `str`) so a scanner walking a buffer (`base +
## offset`) names a lexeme without the three-line pointer dance. §8.2 items 2 and 6 make the
## enumerated operations required v1 content, and Modules §3 fixes a library's public API as exactly
## the pub-chain-to-root-reachable surface.
##
## Failure-first on parent 71ea8df (default build path, no ALATYR_OSPLIT): the qualified
## `base::str::str_at(...)` is rejected with `check: invalid at line 46 in main` (rc=1) because the
## declaration carries no visibility marker.
##
## #2055 / STD-14 (spec 1.15.0): the first parameter is now a `ptr(u8)`, so EVERY call below passes the
## pointer `b.ptr`, and the scanner row offsets it by MEM-17's byte arithmetic, `a + 1 : ptr(u8)`. The
## signature, not the spelling, is what this fixture states; the int↔pointer seam that once made a
## pointer row assert nothing (#529) is why a row's argument type is chosen to match the declared one.
##
## The two CONTROL rows are the unqualified and UFCS spellings. What they prove is reachability of
## the operation through the notation the appendix itself writes — Stdlib §1 injects the base prelude
## unqualified and Grammar §3.4 fixes `a.f(args)` == `f(a, args)`. They already resolved on the
## parent, through the unqualified arm's missing visibility test (#403), and must keep resolving:
## they are conformance coverage of the specified spelling, not the red measurement.
##
## Every rejection code is distinct and below 126 (WASI `proc_exit` rejects anything above), so no
## two failures can alias one another and none can be confused with the success value 42. Codes 3
## and 4 are deliberately unused: they belonged to a second qualified row that passed `b.ptr`, which
## was removed for the reason given above. The remaining codes are NOT renumbered, so this file's
## history stays readable against that removal.

main := fn() -> u64 {
  s := "hello"
  b := base::str::bytes(s)

  ## the qualified §3.6 path, argument spelled as §3.6 spells it — the address as a `ptr(u8)`
  a := b.ptr
  v := base::str::str_at(a, b.len)
  if v.len != 5 { return 1 }
  if v != "hello" { return 2 }

  ## `n` is honoured, so the view is a length-bounded window and not the whole string
  h := base::str::str_at(a, 4)
  if h.len != 4 { return 5 }
  if h != "hell" { return 6 }

  ## the `base + offset` scanner shape §3.6 names as the motivation: a byte offset on the pointer
  ## (Memory §4.5, MEM-17), viewed as three bytes
  o := base::str::str_at(unchecked (a + 1), 3)
  if o.len != 3 { return 7 }
  if o != "ell" { return 8 }

  ## CONTROL — the bare prelude spelling (Stdlib §1), carrying the specified `ptr(u8)` argument
  x := str_at(a, b.len)
  if x.len != 5 { return 9 }
  if x != "hello" { return 10 }

  ## CONTROL — the UFCS spelling the appendix intro writes (`a.f(args)` == `f(a, args)`,
  ## Grammar §3.4), also over the specified `ptr(u8)` argument
  y := a.str_at(b.len)
  if y.len != 5 { return 11 }
  if y != "hello" { return 12 }

  42
}
