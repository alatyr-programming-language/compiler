## e2e/fmt — Tooling §4.3.3, TOOL-29 (spec 1.13.0, kept in 1.15.0; #1988): a member chain, a postfix
## expression with two or more `.` postfixes, that overflows 100 columns breaks BEFORE each `.`: the
## receiver stays on the opening line and each link begins its own continuation line one level deeper,
## `.` first. One whose link is always multi-line (a `fn` value's braced body) breaks the same way at
## any width. fmt kept both chains on one line. The exit status checks that the broken chains still
## mean what they did: a line beginning with `.` continues the previous one (Grammar §2.6, SYN-12).
S := struct { val : u64 }
id := fn(s : S) -> S { s }
bump := fn(s : S, f : fn(u64) -> u64) -> S { S(val = f(s.val)) }
main := fn() -> u64 {
  s := S(val = 40)
  total := s.id().id().id().id().id().id().id().id().id().id().id().id().id().id().id().id().id().id().val
  short := s.bump(fn(v : u64) -> u64 { return v + 2 }).val
  if short != 42 { return 1 }
  total + 2
}
## expect: run 42
