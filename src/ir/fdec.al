## selfhost::ir::fdec — the bits of a floating-point literal, computed from its text.
##
## Types §9.1: a literal denotes the value of its binary format nearest to the number written, ties to
## even (Concurrency §7.6), and one outside the format's finite range is an error. The conversion is
## exact integer arithmetic: the literal is a fraction `num / den` of two big integers, and its
## significand is that fraction's quotient at the format's precision, rounded once on the remainder. An
## `f32` is therefore converted from the text itself, never from an already rounded `f64`, and the
## answer does not depend on the host's or the assembler's own conversion (Concurrency §7.1).
##
## A big integer is a `WBuf` of 32-bit limbs, least significant first, with no zero limb at the top;
## zero has no limbs. (A child module of `ir`: it reaches `ir.al`'s `WBuf` through the ancestor chain.)

## One of the two formats: `p` significand bits (the hidden one included), `emin` the exponent of the
## smallest normal number (negated: `2^-emin`), `ebits` the exponent field's width.
FdFmt := struct { p : usize, emin : i64, ebits : usize }
fd_fmt := fn(double : bool) -> FdFmt {
  if double { return FdFmt(p = 53, emin = 1022, ebits = 11) }
  FdFmt(p = 24, emin = 126, ebits = 8)
}
FD_LIMB : usize = 32

## ── big integers ──

## `w = w * m + c`, for `m` and `c` below 2^32.
fd_mul_add := fn(w : ptr(mut WBuf), in out a : rt::Arena, m : usize, c : usize) {
  mut cy := c
  mut i : usize = 0
  while i < wb_len(w) {
    t := wb_get(w, i) * m + cy
    k := wb_set(w, i, t % 4294967296)
    cy = t / 4294967296
    i += 1
  }
  if cy != 0 { k2 := wb_push(w, a, cy) }
}
## `w = w * 2^n`.
fd_shl := fn(w : ptr(mut WBuf), in out a : rt::Arena, n : usize) {
  if wb_len(w) == 0 { return }
  fd_mul_add(w, a, shl(usize(1), n % FD_LIMB), 0)
  limbs := n / FD_LIMB
  if limbs == 0 { return }
  old := wb_len(w)
  mut i : usize = 0
  while i < limbs { k := wb_push(w, a, 0); i += 1 }
  i = old
  while i > 0 {
    i = i - 1
    k2 := wb_set(w, i + limbs, wb_get(w, i))
  }
  i = 0
  while i < limbs { k3 := wb_set(w, i, 0); i += 1 }
}
## The number of bits of `w` (0 for zero).
fd_bitlen := fn(w : ptr(mut WBuf)) -> usize {
  n := wb_len(w)
  if n == 0 { return 0 }
  mut top := wb_get(w, n - 1)
  mut bits := (n - 1) * FD_LIMB
  while top != 0 { top = top / 2; bits += 1 }
  bits
}
## Is `x >= y`?
fd_ge := fn(x : ptr(mut WBuf), y : ptr(mut WBuf)) -> bool {
  n := wb_len(x)
  if n != wb_len(y) { return n > wb_len(y) }
  mut i := n
  while i > 0 {
    i = i - 1
    xi := wb_get(x, i)
    yi := wb_get(y, i)
    if xi != yi { return xi > yi }
  }
  true
}
## `x = x - y`, for `x >= y`.
fd_sub := fn(x : ptr(mut WBuf), y : ptr(mut WBuf)) {
  mut borrow : usize = 0
  mut i : usize = 0
  while i < wb_len(x) {
    mut yi := borrow
    if i < wb_len(y) { yi = yi + wb_get(y, i) }
    xi := wb_get(x, i)
    borrow = 0
    if xi < yi { borrow = 1 }
    k := wb_set(x, i, xi + borrow * 4294967296 - yi)
    i += 1
  }
  loop {
    n := wb_len(x)
    if n == 0 { break }
    if wb_get(x, n - 1) != 0 { break }
    k2 := wb_pop(x)
  }
}

## ── the conversion ──

## The bits of the format value nearest to `num / den` (`den` not zero), ties to even; `None` when it
## rounds past the largest finite value. Both big integers are used up.
fd_round := fn(num : ptr(mut WBuf), den : ptr(mut WBuf), in out a : rt::Arena, f : FdFmt) -> Option(i64) {
  if wb_len(num) == 0 { return Option(i64).Some(0) }
  ## `num / den` lies in [2^k, 2^(k+1)) for `k` one of two neighbours: the bit lengths name them, and
  ## `num` against `den * 2^k` chooses. Everything is scaled so that the quotient's last bit is worth
  ## `2^lsb`: `p` bits below `k` for a normal number, the format's fixed last place for a subnormal one.
  mut k := i64(fd_bitlen(num)) - i64(fd_bitlen(den))
  if k >= 0 { fd_shl(den, a, usize(k)) } else { fd_shl(num, a, usize(0 - k)) }
  scaled := k
  if not fd_ge(num, den) { k = k - 1 }
  p := i64(f.p)
  mut lsb := k - (p - 1)
  lowest := 0 - f.emin - (p - 1)
  if lsb < lowest { lsb = lowest }
  ## `num / den` is now the value over `2^scaled`; the quotient wanted is the value over `2^lsb`. It has
  ## at most `p` bits, taken one at a time from `num / (den * 2^(p + shift))`.
  steps := scaled - lsb + 1
  mut q : i64 = 0
  if steps >= 0 {
    fd_shl(den, a, 1)
    mut i : i64 = 0
    while i < steps {
      fd_shl(num, a, 1)
      q = q * 2
      if fd_ge(num, den) { fd_sub(num, den); q = q + 1 }
      i += 1
    }
  } else {
    fd_shl(den, a, usize(1 - steps))
  }
  ## The remainder over `den` is the part below the last place: more than half rounds up, exactly half
  ## rounds to the even quotient.
  fd_shl(num, a, 1)
  if fd_ge(num, den) {
    tie := fd_ge(den, num)
    if not tie or q % 2 == 1 { q = q + 1 }
  }
  ## A subnormal's field is the quotient itself; a normal number's exponent field is one more than the
  ## quotient's distance from the lowest place, its hidden bit carrying into it. Rounding up to the next
  ## power of two carries the same way.
  hidden : i64 = i64(shl(u64(1), u64(p - 1)))
  bits := (lsb - lowest) * hidden + q
  inf := i64((shl(u64(1), u64(f.ebits)) - 1)) * hidden
  if bits >= inf { return Option(i64).None }
  Option(i64).Some(bits)
}

## The value of digit byte `c` in base 10 or 16; `None` for any other byte.
fd_digit := fn(c : u8, hex : bool) -> Option(u64) {
  if c >= 48 and c <= 57 { return Option(u64).Some(u64(c - 48)) }
  if hex and c >= 97 and c <= 102 { return Option(u64).Some(u64(c - 87)) }
  if hex and c >= 65 and c <= 70 { return Option(u64).Some(u64(c - 55)) }
  Option(u64).None
}
## An exponent past this is far outside both formats, whatever digits a source line can hold; the
## scan stops growing there, so a written `1e999999999999` stays a small number of limbs.
FD_EXP_MAX : i64 = 100000

## The bits of the literal `s` (Grammar §2.4: a decimal or a hexadecimal float) at `f64` (`double`) or
## `f32`; `None` when the text is no such literal or its value is outside the finite range.
pub fd_bits := fn(in out a : rt::Arena, s : str, double : bool) -> Option(i64) {
  f : FdFmt = fd_fmt(double)
  b := bytes(s)
  n := s.len
  mut i : usize = 0
  mut hex := false
  if n > 2 { if b[0] == 48 and (b[1] == 120 or b[1] == 88) { hex = true; i = 2 } }
  mut base : usize = 10
  if hex { base = 16 }
  num := wb_new(a, 8)
  mut point := false
  mut digits : usize = 0
  mut frac : i64 = 0
  while i < n {
    c := b[i]
    if c == 46 and not point { point = true; i += 1; continue }
    dg : Option(u64) = fd_digit(c, hex)
    mut v : usize = 0
    mut ok := false
    match dg { Some(x) => { v = usize(x); ok = true }; None => {} }
    if not ok { break }
    fd_mul_add(num, a, base, v)
    digits += 1
    if point { frac += 1 }
    i += 1
  }
  if digits == 0 { return Option(i64).None }
  mut e : i64 = 0
  if i < n {
    c2 := b[i]
    dec_mark := not hex and (c2 == 101 or c2 == 69)
    hex_mark := hex and (c2 == 112 or c2 == 80)
    if not dec_mark and not hex_mark { return Option(i64).None }
    i += 1
    mut neg := false
    if i < n { if b[i] == 45 or b[i] == 43 { neg = b[i] == 45; i += 1 } }
    if i >= n { return Option(i64).None }
    while i < n {
      if b[i] < 48 or b[i] > 57 { return Option(i64).None }
      if e < FD_EXP_MAX { e = e * 10 + i64(b[i] - 48) }
      i += 1
    }
    if neg { e = 0 - e }
  }
  if wb_len(num) == 0 { return Option(i64).Some(0) }
  den := wb_new(a, 8)
  k := wb_push(den, a, 1)
  if hex {
    e = e - frac * 4
    if e + i64(fd_bitlen(num)) > 2048 { return Option(i64).None }
    if e + i64(fd_bitlen(num)) < 0 - 2048 { return Option(i64).Some(0) }
    if e >= 0 { fd_shl(num, a, usize(e)) } else { fd_shl(den, a, usize(0 - e)) }
    return fd_round(num, den, a, f)
  }
  e = e - frac
  ## A decimal exponent moves the value by more than three bits each, so these bounds are outside both
  ## formats: past the largest finite value, or below half the smallest subnormal, which rounds to 0.
  if e > 400 { return Option(i64).None }
  if e * 3 + i64(fd_bitlen(num)) < 0 - 2048 { return Option(i64).Some(0) }
  mut t := e
  while t > 0 { fd_mul_add(num, a, 10, 0); t = t - 1 }
  while t < 0 { fd_mul_add(den, a, 10, 0); t += 1 }
  fd_round(num, den, a, f)
}

## The bits of the integer `v` at `f64` (`double`) or `f32`, when the format holds it exactly (Types
## §9.1: an integer literal in a floating-point context); `None` otherwise.
pub fd_int_bits := fn(in out a : rt::Arena, v : i64, double : bool) -> Option(i64) {
  mut mag : u64 = 0
  if v < 0 { mag = u64(0 - (v + 1)) + 1 } else { mag = u64(v) }
  fd_mag_bits(a, mag, v < 0, double)
}
## The same for the literal token `text` (empty when no source spells it), whose word is `v`: one of 2^63
## or more has the top bit of the word, and is negative only when it is written with a `-`.
pub fd_num_bits := fn(in out a : rt::Arena, v : i64, text : str, double : bool) -> Option(i64) {
  if v >= 0 or text.len == 0 or bytes(text)[0] == 45 { return fd_int_bits(a, v, double) }
  ## unchecked-ok: the word of a literal of 2^63 or more, read as the magnitude it spells.
  mag : u64 = unchecked bitcast(u64, v)
  fd_mag_bits(a, mag, false, double)
}
fd_mag_bits := fn(in out a : rt::Arena, mag : u64, neg : bool, double : bool) -> Option(i64) {
  f : FdFmt = fd_fmt(double)
  mut low := mag
  while low != 0 and low % 2 == 0 { low = low / 2 }
  if low >= shl(u64(1), u64(f.p)) { return Option(i64).None }
  num := wb_new(a, 8)
  den := wb_new(a, 8)
  if mag % 4294967296 != 0 or mag >= 4294967296 { k := wb_push(num, a, usize(mag % 4294967296)) }
  if mag >= 4294967296 { k2 := wb_push(num, a, usize(mag / 4294967296)) }
  k3 := wb_push(den, a, 1)
  ro : Option(i64) = fd_round(num, den, a, f)
  match ro {
    Some(x) => {
      if not neg { return Option(i64).Some(x) }
      if double { return Option(i64).Some(x + (0 - 9223372036854775807 - 1)) }
      Option(i64).Some(x + 2147483648)
    }
    None => { Option(i64).None }
  }
}

## ── the cases `alatyr ir --self-test` runs ──

## Each expected value is the exact fraction rounded once, computed outside the compiler.
FdCase := struct { text : str, double : bool, bits : i64 }
FD_CASES : usize = 13
fd_case := fn(i : usize) -> FdCase {
  if i == 0 { return FdCase(text = "0.1", double = true, bits = 4591870180066957722) }
  if i == 1 { return FdCase(text = "0.1", double = false, bits = 1036831949) }
  ## halfway between two values: the even one
  if i == 2 { return FdCase(text = "16777217.0", double = false, bits = 1266679808) }
  if i == 3 { return FdCase(text = "9007199254740993.0", double = true, bits = 4845873199050653696) }
  ## the largest finite values
  if i == 4 { return FdCase(text = "1.7976931348623157e308", double = true, bits = 9218868437227405311) }
  if i == 5 { return FdCase(text = "3.4028235e38", double = false, bits = 2139095039) }
  ## the smallest subnormals, one below half of it, and the largest subnormal
  if i == 6 { return FdCase(text = "4.9e-324", double = true, bits = 1) }
  if i == 7 { return FdCase(text = "2.4e-324", double = true, bits = 0) }
  if i == 8 { return FdCase(text = "1.4e-45", double = false, bits = 1) }
  if i == 9 { return FdCase(text = "2.2250738585072011e-308", double = true, bits = 4503599627370495) }
  ## hexadecimal; the second rounds up into the next power of two
  if i == 10 { return FdCase(text = "0x1.8p1", double = false, bits = 1077936128) }
  if i == 11 { return FdCase(text = "0x1.fffffffffffff8p0", double = true, bits = 4611686018427387904) }
  ## just below a tie at `f32`: rounding to `f64` first would land on the tie and go up
  FdCase(text = "1.00000017881393432617187499", double = false, bits = 1065353217)
}
fd_out_of_range := fn(in out a : rt::Arena, s : str, double : bool) -> bool {
  ro : Option(i64) = fd_bits(a, s, double)
  match ro { Some(x) => { false }; None => { true } }
}
fd_case_row := fn(in out sb : rt::StrBuf, good : bool, text : str) -> usize {
  if good { put(sb, "ok   literal ") } else { put(sb, "FAIL literal ") }
  put(sb, text)
  put(sb, "\n")
  if good { 0 } else { 1 }
}
## Run the cases; adds how many ran to `ran` and answers how many failed.
pub fd_self_test := fn(in out sb : rt::StrBuf, in out a : rt::Arena, in out ran : usize) -> usize {
  mut fails : usize = 0
  mut i : usize = 0
  while i < FD_CASES {
    c : FdCase = fd_case(i)
    ro : Option(i64) = fd_bits(a, c.text, c.double)
    mut good := false
    match ro { Some(x) => { good = x == c.bits }; None => {} }
    fails = fails + fd_case_row(sb, good, c.text)
    i = i + 1
  }
  ## past the largest finite value: no bits, an error at the literal
  over64 := fd_out_of_range(a, "1.7976931348623159e308", true)
  fails = fails + fd_case_row(sb, over64, "1.7976931348623159e308")
  over32 := fd_out_of_range(a, "3.4028236e38", false)
  fails = fails + fd_case_row(sb, over32, "3.4028236e38")
  ran = ran + FD_CASES + 2
  fails
}
