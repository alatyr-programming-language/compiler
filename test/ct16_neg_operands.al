## e2e / issue #2058 — Comptime §1.1 (CT-16): in an integer constant expression, `/`, `%`, `&`, `|`,
## `^` and `~` give the answers of the SIGNED run-time operators with no width, whatever the context
## type: `/` truncates toward zero, `%` takes the dividend's sign, and the bitwise operators act on the
## unbounded two's complement (`~n` is `-n - 1`). Only the result is checked against the context.
## The bitwise lines spell their negative operand as a literal (`-8`, not `(0 - 8)`): the formatter
## drops the parentheses of `(0 - n) & m`, which re-parses as `0 - (n & m)` and changes the meaning
## (a separate formatter defect), so the fmt-corpus walk needs a spelling it leaves meaning-stable.
##
## On the parent the IR builder refused to fold a negative operand of a bitwise step and never folded
## `/` or `%`, so each unsigned line below was built at its context type, where `0 - 7` is an unsigned
## subtraction that traps: the program trapped on x86_64, aarch64, riscv64 and wasm (measured on omen).
main := fn() -> u64 {
  a : u64 = -8 & 255               ## 248
  b : u64 = ~(-43)                 ## 42
  c : u8 = -1 ^ -43                ## 42
  d : u64 = (0 - 7) / 2 + 10       ## -3 + 10 = 7
  e : u64 = (0 - 7) % 2 + 10       ## -1 + 10 = 9
  f : u64 = 7 / (0 - 2) + 10       ## -3 + 10 = 7
  g : i64 = ~7 + (-8 & 255) + (-1 ^ 5)   ## -8 + 248 - 6 = 234
  a + b + u64(c) + d + e + f + u64(g) - 547
}
## expect: run 42
