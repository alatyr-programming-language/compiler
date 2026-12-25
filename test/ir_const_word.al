## #1992: a function that reads a module constant with no `.data` cell (its initializer is computed, not a
## literal) is emitted from the shared IR on x86_64. The selector evaluates the initializer in the
## constant's own module and reads the word from a read-only cell of the function's.
##   * `chain`: a constant over constants, in dependency order (Declarations §7.1);
##   * `wrap`: a result defined only under `unchecked` (Comptime §2.6), and the least `i64`;
##   * `quot`: division and remainder of non-negative values;
##   * `narrow`: a constant read below a word, unsigned and signed;
##   * `query`: `resolves` and `compiles` answered as a `bool` constant (Comptime §6.1).
A : u64 = 7
B := A + 1
C := B * A - 6
W : u64 = unchecked (0 - 2)
L : i64 = 0 - 9223372036854775807 - 1
Q : u64 = 1000 / 7
R : u64 = 1000 % 7
N : u8 = 100 + 155
S : i8 = 0 - 100
HAS := resolves(helper)
NOT := compiles(helper(1, 2, 3))
helper := fn(x : u64) -> u64 { x }

chain := fn() -> u64 { C - B }
wrap := fn(k : u64) -> u64 { if L < 0 - 9223372036854775807 { W - k } else { 0 } }
quot := fn() -> u64 { Q * 10 + R }
narrow := fn() -> i64 { i64(N) + i64(S) }
query := fn() -> u64 { if HAS and not NOT { helper(3) } else { 0 } }
main := fn() -> u64 {
  if chain() != 42 { return 1 }
  if wrap(1) != 18446744073709551613 { return 2 }
  if quot() != 1426 { return 3 }
  if narrow() != 155 { return 4 }
  if query() != 3 { return 5 }
  42
}
## expect: run 42
