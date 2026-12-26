## #1992: a function that reads a module constant with no `.data` cell (its initializer is computed, not a
## literal) is emitted from the shared IR on x86_64. The selector evaluates the initializer in the
## constant's own module and reads the word from a read-only cell of the function's.
##   * `chain`: a constant over constants, in dependency order (Declarations §7.1);
##   * `wrap`: a result defined only under `unchecked` (Comptime §2.6), and the least `i64`;
##   * `quot`: division and remainder of non-negative values;
##   * `narrow`: a constant read below a word, unsigned and signed;
##   * `wrapped`: quotient and remainder of a narrow constant that wrapped under `unchecked`, by its value
##     at the declared type, and by the type it takes from its initializer when it declares none;
##   * `kept`: a signed quotient, a comparison and a shift of a wrapped constant (these stay legacy);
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
U : u8 = 250
V : u8 = unchecked (U * 2)
VQ : u8 = V / 4
VR : u8 = V % 7
X := unchecked (U + U + 1)
XQ := X / 5
XW : u32 = 65535
XM : u32 = unchecked (XW * 65537 + 2)
XD : u32 = XM / 1 + 40
Y : i16 = 32767
YW : i16 = unchecked (Y + 1)
YQ : i16 = YW / 2
VC := V > 244
VS : u8 = shr(V, 2)
HAS := resolves(helper)
NOT := compiles(helper(1, 2, 3))
helper := fn(x : u64) -> u64 { x }

chain := fn() -> u64 { C - B }
wrap := fn(k : u64) -> u64 { if L < 0 - 9223372036854775807 { W - k } else { 0 } }
quot := fn() -> u64 { Q * 10 + R }
narrow := fn() -> i64 { i64(N) + i64(S) }
wrapped := fn() -> u64 {
  mut t : [u64; 64] = [0; 64]
  t[61] = 7
  t[usize(VQ)] * 1000 + u64(VR) * 100 + u64(XQ) + u64(XD)
}
kept := fn() -> u64 { if VC or i64(YQ) != 0 - 16384 { 0 } else { u64(VS) } }
query := fn() -> u64 { if HAS and not NOT { helper(3) } else { 0 } }
main := fn() -> u64 {
  if chain() != 42 { return 1 }
  if wrap(1) != 18446744073709551613 { return 2 }
  if quot() != 1426 { return 3 }
  if narrow() != 155 { return 4 }
  if query() != 3 { return 5 }
  if wrapped() != 7690 { return 6 }
  if kept() != 61 { return 7 }
  42
}
## expect: run 42
