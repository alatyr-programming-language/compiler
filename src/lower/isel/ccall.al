## selfhost::lower::isel::ccall — C's calling convention in the x86_64 selector (System V AMD64: Functions §6.2,
## ABI appendix §4.1; #1992): an `@abi(c)` definition's parameters, the call of one, and `call_c`, the call of an
## `@extern` declaration.
##
## The arguments lie where a C caller puts them, not where the internal convention does: a struct of up to
## sixteen bytes by value in the next registers, one to an eightbyte, integers and floats counted apart; a
## wider one by value in the caller's stack area; and there too, whole, an argument the registers no longer
## hold. `abi_c_arg_disp` is the one place that decides it for the declared parameters, for `emit_fn` and
## here. The rest of a C variadic has no declared types: each is placed by its value's (`sxc_place`).
##
## A child of `lower::isel` (Modules §3): it reaches the `sx_*` helpers by bare name.
(Decl) := ast

## An `@abi(c)` function, by the one spelling `emit_fn` reads.
pub sxc_is_c := fn(src : ptr(u8), d : Decl) -> bool {
  d.name_len != 0 and not d.is_generic and callee_is_abi_c(src, d.name_start, d.name_len)
}
## The declaration index of the function being selected, which the `abi_c_*` queries take.
pub sxc_idx := fn(x : SxX, d : Decl) -> Option(i64) {
  cnt := rt::vec_len(deref(x.decls))
  mut i : usize = 0
  while i < cnt {
    if deref(lower_ctx::decl_get(x.decls, i)).name_start == d.name_start { return Option(i64).Some(i64(i)) }
    i = i + 1
  }
  Option(i64).None
}
## The declaration at the index `ci`.
sxc_decl := fn(x : SxX, ci : i64) -> Decl { deref(lower_ctx::decl_get(x.decls, usize(ci))) }
## Whether this selector places a struct at the type span `s`/`n` in an `@abi(c)` signature. The two-`u8`
## struct, whose bytes share one eightbyte, is asked apart (`sxc_pair`). One that does not cross is left to
## `emit_fn`, which refuses it with its source line (`abi_c_struct_crosses`). The words of a struct
## over sixteen bytes lie in memory whatever they hold.
sxc_struct := fn(x : SxX, d : Decl, s : usize, n : usize, a : rt::Arena) -> bool {
  if struct_decl_of(x.decls, x.src, s, n) < 0 or sxc_pair(x, s, n) { return false }
  abi_c_struct_crosses(x.decls, x.src, a, d, s, n)
}
sxc_pair := fn(x : SxX, s : usize, n : usize) -> bool { lower_layout::std_struct_is_u8_pair(x.decls, x.src, s, n) }
## Whether this selector places every parameter and the result of `d`, an `@abi(c)` function with a body:
## scalars and the structs `sxc_struct` admits; `agg` says that the result is an aggregate. An `f32` is out,
## for `emit_fn` passes it as an `f64`, and so are a `str`, an enum and a `...` rest.
pub sxc_takes := fn(x : SxX, d : Decl, ci : i64, np : usize, agg : bool, a : rt::Arena) -> bool {
  if d.arity != np or lower_attrs::decl_is_variadic(d, x.src, a) or ir::sig_has_fixed_array(d) { return false }
  if abi_c_has_alien_place(x.decls, x.src, d, a) or sxc_sig_f32(x, d, ci, np) { return false }
  if not sxc_spread_ok(x, d, a) { return false }
  mut j : usize = 0
  while j < np {
    ts := abi_c_param_tyspan(x.decls, x.src, ci, j)
    if abi_c_param_is_agg(x.decls, x.src, ci, j) and not sxc_struct(x, d, ts.s, ts.n, a) { return false }
    j = j + 1
  }
  if agg { return sxc_struct(x, d, d.ret_ts, d.ret_tl, a) }
  true
}
## Whether the other parts of `d` beside a struct with a nested, array or generic field are placed as C does.
## Without such a struct a signature keeps the placement it always had: a brand of a float in an integer
## register, which the function's own callers share and C does not.
sxc_spread_ok := fn(x : SxX, d : Decl, a : rt::Arena) -> bool {
  not abi_c_has_spread(x.decls, x.src, d, a) or abi_c_parts_placed(x.decls, x.src, d, a)
}
## Whether an `f32` crosses in one of the first `np` parameters of `d` or in its result, by value or in memory.
sxc_sig_f32 := fn(x : SxX, d : Decl, ci : i64, np : usize) -> bool {
  if ir::f32cell::sig_f32_cell(x.decls, x.src, d) { return true }
  if d.ret_tl != 0 and str_at((x.src + d.ret_ts), d.ret_tl) == "f32" { return true }
  mut j : usize = 0
  while j < np {
    ts := abi_c_param_tyspan(x.decls, x.src, ci, j)
    if ts.n != 0 and str_at((x.src + ts.s), ts.n) == "f32" { return true }
    j = j + 1
  }
  false
}
## Whether the scalar vregs `v` of declared parameters `0..np` are floats exactly where the declaration spells
## one. A brand over a float is placed by its spelling, as an integer (`sxc_sse`), which is not C's.
sxc_floats_spelled := fn(x : SxX, ci : i64, np : usize, a : rt::Arena, v : SxcArgs) -> bool {
  mut j : usize = 0
  while j < np {
    if not abi_c_param_is_agg(x.decls, x.src, ci, j) and sxc_is_f(x, v, j) != abi_c_param_is_float(x.decls, x.src, a, ci, j) { return false }
    j = j + 1
  }
  true
}
## A `bool` from the other side of a C boundary is its low byte; the bits above it are undefined.
sxc_bool := fn(in out sb : rt::StrBuf, x : SxX, s : SxSlot) {
  if not ir::kty_is_bool(ir::vreg_ty(x.f, usize(s))) { return }
  sx_put(sb, "  movzbl "); sx_int(sb, sx_off(s)); sx_put(sb, "(%rbp), %eax\n")
  sx_stv(sb, SxR.XrAx, s)
}
## The arguments of a call instruction, or the parameters of the function being selected, by position.
SxcArgs := enum { SvCall(ptr(mut ir::IrInst)), SvParams }
sxc_v := fn(x : SxX, v : SxcArgs, j : usize) -> SxSlot {
  match v { SvCall(ip) => { sx_slot(ir::pool_get(x.f, ir::i_pool(ip) + j)) }; SvParams => { sx_slot(j) } }
}
## Whether argument `j`, a scalar, goes in an SSE register: a declared one by its spelling, as the legacy emitter
## reads it at the other end of a call, one of a variadic's rest by its value.
sxc_sse := fn(x : SxX, v : SxcArgs, ci : i64, nf : usize, a : rt::Arena, j : usize) -> bool {
  if j < nf { return abi_c_param_is_float(x.decls, x.src, a, ci, j) }
  sxc_is_f(x, v, j)
}
sxc_is_f := fn(x : SxX, v : SxcArgs, j : usize) -> bool { ir::kty_is_float(ir::vreg_ty(x.f, usize(sxc_v(x, v, j)))) }

## The words of the structs that arrive in registers: the space `sxc_params` stores them in.
pub sxc_pool := fn(x : SxX, ci : i64, np : usize, a : rt::Arena, h : usize) -> usize {
  mut w : usize = 0
  mut j : usize = 0
  while j < np {
    if abi_c_param_is_agg(x.decls, x.src, ci, j) and not abi_c_arg_disp(x.decls, x.src, a, ci, j, h).on_stack {
      w = w + abi_c_param_words(x.decls, x.src, a, ci, j)
    }
    j = j + 1
  }
  w
}
## Every parameter into its slot (`sx_fn_body` canonicalizes a narrow one after this, which a C caller leaves
## with undefined high bits). The body reads a struct parameter through its address, so one from registers is
## stored below the frame first, and one from the stack is read where it lies: that copy belongs to the
## callee. `h` is 1 under a hidden result pointer, `lo` the offset of the first free word below the frame's
## own.
pub sxc_params := fn(in out sb : rt::StrBuf, x : SxX, ci : i64, np : usize, a : rt::Arena, h : usize, lo : i64) {
  mut at := lo
  mut j : usize = 0
  while j < np {
    p := abi_c_arg_disp(x.decls, x.src, a, ci, j, h)
    stk := 16 + 8 * i64(p.swoff)
    if abi_c_param_is_agg(x.decls, x.src, ci, j) {
      mut from := stk
      if not p.on_stack {
        ts := abi_c_param_tyspan(x.decls, x.src, ci, j)
        w := abi_c_param_words(x.decls, x.src, a, ci, j)
        mut e : usize = 0
        mut ni : usize = 0
        while e < w {
          sx_put(sb, "  movq ")
          if abi_c_eightbyte_is_sse(x.decls, x.src, a, sxc_decl(x, ci), ts.s, ts.n, e) { emit_xmmreg(sb, p.sbase + e - ni) } else { emit_argreg(sb, p.ibase + ni); ni = ni + 1 }
          sx_put(sb, ", "); sx_int(sb, at + 8 * i64(e)); sx_put(sb, "(%rbp)\n")
          e = e + 1
        }
        from = at
        at = at + 8 * i64(w)
      }
      sx_put(sb, "  leaq "); sx_int(sb, from); sx_put(sb, "(%rbp), %rax\n")
      sx_stv(sb, SxR.XrAx, sx_slot(j))
    } else if p.on_stack {
      sx_put(sb, "  movq "); sx_int(sb, stk); sx_put(sb, "(%rbp), %rax\n")
      sx_stv(sb, SxR.XrAx, sx_slot(j))
    } else {
      sx_put(sb, "  movq ")
      if sxc_sse(x, SxcArgs.SvParams, ci, np, a, j) { emit_xmmreg(sb, p.sbase) } else { emit_argreg(sb, p.ibase) }
      sx_put(sb, ", "); sx_int(sb, sx_off(sx_slot(j))); sx_put(sb, "(%rbp)\n")
    }
    sxc_bool(sb, x, sx_slot(j))
    j = j + 1
  }
}

## Where one argument of a call goes: integer registers from `ib` and SSE ones from `sb` on, or, `stack`, the
## words of the stack area from `at` on.
SxcAt := struct { stack : bool, ib : usize, sb : usize, at : usize }
## What the arguments before one took: integer and SSE registers, and words of the stack area.
SxcUsed := struct { ints : usize, sses : usize, words : usize }
sxc_used_none := fn(h : usize) -> SxcUsed { SxcUsed(ints = h, sses = 0, words = 0) }
## The words of argument `j` of the call `v` of declaration `ci`, whose declared parameters are `0..nf`.
sxc_words := fn(x : SxX, ci : i64, nf : usize, a : rt::Arena, j : usize) -> usize {
  if j < nf { return abi_c_param_words(x.decls, x.src, a, ci, j) }
  1
}
## Argument `j` placed after `u`: a declared one as `abi_c_arg_disp` says, one of a variadic's rest by the type
## of its value.
sxc_place := fn(x : SxX, v : SxcArgs, ci : i64, nf : usize, a : rt::Arena, h : usize, j : usize, u : SxcUsed) -> SxcAt {
  if j < nf {
    p := abi_c_arg_disp(x.decls, x.src, a, ci, j, h)
    return SxcAt(stack = p.on_stack, ib = p.ibase, sb = p.sbase, at = p.swoff)
  }
  f := sxc_is_f(x, v, j)
  full : bool = if f { u.sses >= 8 } else { u.ints >= SX_MAX_ARGS }
  SxcAt(stack = full, ib = u.ints, sb = u.sses, at = u.words)
}
## What is taken once argument `j` is placed at `p`.
sxc_after := fn(x : SxX, v : SxcArgs, ci : i64, nf : usize, a : rt::Arena, j : usize, u : SxcUsed, p : SxcAt) -> SxcUsed {
  w := sxc_words(x, ci, nf, a, j)
  if p.stack { return SxcUsed(ints = u.ints, sses = u.sses, words = p.at + w) }
  mut f : usize = 0
  if j < nf and abi_c_param_is_agg(x.decls, x.src, ci, j) {
    ts := abi_c_param_tyspan(x.decls, x.src, ci, j)
    mut e : usize = 0
    while e < w {
      if abi_c_eightbyte_is_sse(x.decls, x.src, a, sxc_decl(x, ci), ts.s, ts.n, e) { f = f + 1 }
      e = e + 1
    }
  } else if sxc_sse(x, v, ci, nf, a, j) { f = 1 }
  SxcUsed(ints = p.ib + w - f, sses = p.sb + f, words = u.words)
}
## A word from %r10 or its float register to where `p` puts it: eightbyte `e` of the argument, `ni` of those before it
## integers, `f` whether it is a float one.
sxc_put_word := fn(in out sb : rt::StrBuf, p : SxcAt, e : usize, ni : usize, f : bool) {
  sx_put(sb, "  movq %r10, ")
  if p.stack { sx_u(sb, (p.at + e) * 8); sx_put(sb, "(%rsp)") }
  else if f { emit_xmmreg(sb, p.sb + e - ni) }
  else { emit_argreg(sb, p.ib + ni) }
  sx_put(sb, "\n")
}
## Argument `j` of the call `v` to its place `p`. A struct, enum or `str` argument's slot holds its address, and
## its words are copied, so the callee's copy is its own. An `f32` is widened (`sx_iout`): in a variadic's rest by
## C's own rule, as a declared parameter, a brand of `f32` between two functions of this program, by the
## internal convention.
sxc_arg := fn(in out sb : rt::StrBuf, x : SxX, v : SxcArgs, ci : i64, nf : usize, a : rt::Arena, j : usize, p : SxcAt) {
  s : SxSlot = sxc_v(x, v, j)
  if j >= nf or not abi_c_param_is_agg(x.decls, x.src, ci, j) {
    sx_iout(sb, x, s, SxR.XrAx)
    sx_put(sb, "  movq %rax, %r10\n")
    sxc_put_word(sb, p, 0, 0, sxc_sse(x, v, ci, nf, a, j))
    return
  }
  ts := abi_c_param_tyspan(x.decls, x.src, ci, j)
  sx_ldv(sb, SxR.XrAx, s)
  if sxc_pair(x, ts.s, ts.n) {
    sx_put(sb, "  movzwl (%rax), %r10d\n")
    sxc_put_word(sb, p, 0, 0, false)
    return
  }
  w := sxc_words(x, ci, nf, a, j)
  mut e : usize = 0
  mut ni : usize = 0
  while e < w {
    f := w <= 2 and abi_c_eightbyte_is_sse(x.decls, x.src, a, sxc_decl(x, ci), ts.s, ts.n, e)
    sx_put(sb, "  movq "); sx_u(sb, e * 8); sx_put(sb, "(%rax), %r10\n")
    sxc_put_word(sb, p, e, ni, f)
    if not f { ni = ni + 1 }
    e = e + 1
  }
}
## The call of an `@abi(c)` function with a body.
##
## A narrow-element view needs no check here (`ir::sig_has_narrow_view`): the callee is always `emit_fn`'s, which
## reads a parameter `Slice(u16)` at the element's own stride (`xs[i]`, `for x in xs`), the stride of an array this
## caller built. It is the legacy caller that lays the array out one word per element.
pub sxc_call := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), ci : i64, d : Decl, a : rt::Arena) -> bool {
  n := ir::i_n(ip)
  if not x86_def_label(x.src, d) or not sxc_takes(x, d, ci, n, ir::opndk_is_frame(ir::i_dk(ip)), a) { return false }
  if not sxc_lay(sb, x, ip, ci, d, n, a) { return false }
  sx_put(sb, "  call ")
  emit_mangled_def(sb, x.src, d.mod_start, d.mod_len, d.name_start, d.name_len)
  sx_put(sb, "\n")
  sxc_result(sb, x, ip, ci, d, n, a)
}
## `call_c` (docs/ir.md §3.3): the call of an `@extern` declaration, at the symbol it names.
pub sxc_extern := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), a : rt::Arena) -> bool {
  cio : Option(u64) = sx_sym_di(x, ip)
  match cio {
    Some(cu) => {
      ci := i64(cu)
      d : Decl = deref(lower_ctx::decl_get(x.decls, usize(cu)))
      ex := extern_symbol(x.src, d.name_start, d.name_len)
      mut nf := d.arity
      va := lower_attrs::decl_is_variadic(d, x.src, a)
      if va { nf = nf - 1 }
      if ex.n == 0 or not sxc_extern_takes(x, ip, ci, d, nf, a) { return false }
      if not sxc_lay(sb, x, ip, ci, d, nf, a) { return false }
      if va {
        ## %al bounds the SSE registers the call uses (ABI appendix §4.1, `sysv_al`).
        sx_put(sb, "  movb $"); sx_u(sb, sxc_total(x, SxcArgs.SvCall(ip), ci, nf, a, ir::i_n(ip), sxc_h(x, d, a)).sses); sx_put(sb, ", %al\n")
      }
      sx_put(sb, "  call ")
      sx_put(sb, str_at((x.src + ex.s), ex.n))
      sx_put(sb, "\n")
      sxc_result(sb, x, ip, ci, d, nf, a)
    }
    None => { false }
  }
}
## Whether this selector places the arguments and the result of the call `ip` of the `@extern` declaration `d`,
## `nf` declared parameters. Stricter than for a definition: the other side is C, so a struct must lie as C
## lays it out, and an `out` / `in out` scalar must be a whole word.
##
## Without `@abi(c)` the callee may be this program's own `@export` of the internal convention, whose places are
## C's for words and for an `f64` in a register (`sx_arg`), and nothing else.
sxc_extern_takes := fn(x : SxX, ip : ptr(mut ir::IrInst), ci : i64, d : Decl, nf : usize, a : rt::Arena) -> bool {
  v := SxcArgs.SvCall(ip)
  n := ir::i_n(ip)
  if n < nf or sxc_sig_f32(x, d, ci, nf) or ir::sig_has_fixed_array(d) { return false }
  if abi_c_has_alien_place(x.decls, x.src, d, a) or abi_c_has_narrow_place(x.decls, x.src, d) { return false }
  if not sxc_floats_spelled(x, ci, nf, a, v) { return false }
  if not sxc_spread_ok(x, d, a) { return false }
  c := sxc_is_c(x.src, d)
  mut fs := false
  mut j : usize = 0
  while j < nf {
    ts := abi_c_param_tyspan(x.decls, x.src, ci, j)
    if ts.n != 0 and (lower_layout::is_view_type(x.src, ts.s, ts.n) or lower_layout::view_elem_span(x.src, ts.s, ts.n).n != 0) {
      if str_at((x.src + ts.s), ts.n) != "str" { return false }
    }
    if abi_c_param_is_agg(x.decls, x.src, ci, j) { if not c or not sxc_extern_agg(x, d, ts.s, ts.n, a) { return false } }
    else if sxc_is_f(x, v, j) { fs = true }
    j = j + 1
  }
  if not c and (n != nf or (fs and n > SX_MAX_ARGS)) { return false }
  match ir::i_dk(ip) {
    OkNone => { d.ret_tl == 0 or ir::build_never::decl_never(x.decls, x.src, d) }
    OkVReg => { ir::kty_is_float(ir::vreg_ty(x.f, usize(ir::i_dv(ip)))) == abi_c_ret_is_float(x.decls, x.src, a, d) }
    OkFrame => { c and struct_decl_of(x.decls, x.src, d.ret_ts, d.ret_tl) >= 0 and not sxc_pair(x, d.ret_ts, d.ret_tl) and sxc_extern_agg(x, d, d.ret_ts, d.ret_tl, a) }
    OkImm | OkSym | OkFn | OkLabel | OkLit => { false }
  }
}
sxc_extern_agg := fn(x : SxX, d : Decl, s : usize, n : usize, a : rt::Arena) -> bool {
  if str_at((x.src + s), n) == "str" { return true }
  if struct_decl_of(x.decls, x.src, s, n) < 0 { return abi_c_enum_is_int(x.decls, x.src, s, n) }
  if sxc_pair(x, s, n) { return true }
  if not abi_c_part_is_c(x.decls, x.src, a, s, n) { return false }
  ## The classes and the copy are by the word, which a struct in the byte tier does not have.
  lower_layout::std_struct_is_word_granular(x.decls, x.src, s, n, a) and sxc_struct(x, d, s, n, a)
}
## 1 when `d` returns through the hidden pointer, which takes the first integer register.
sxc_h := fn(x : SxX, d : Decl, a : rt::Arena) -> usize {
  if d.ret_tl != 0 and struct_decl_of(x.decls, x.src, d.ret_ts, d.ret_tl) >= 0 and struct_words(x.decls, x.src, d.ret_ts, d.ret_tl, a) > 2 { return 1 }
  0
}
## What the first `n` arguments of a call take.
sxc_total := fn(x : SxX, v : SxcArgs, ci : i64, nf : usize, a : rt::Arena, n : usize, h : usize) -> SxcUsed {
  mut u : SxcUsed = sxc_used_none(h)
  mut j : usize = 0
  while j < n {
    p : SxcAt = sxc_place(x, v, ci, nf, a, h, j, u)
    u = sxc_after(x, v, ci, nf, a, j, u, p)
    j = j + 1
  }
  u
}
## The bytes of the stack area: an even count of words, so %rsp keeps its 16-byte boundary at the `call`.
sxc_area := fn(x : SxX, ip : ptr(mut ir::IrInst), ci : i64, d : Decl, nf : usize, a : rt::Arena) -> usize {
  w := sxc_total(x, SxcArgs.SvCall(ip), ci, nf, a, ir::i_n(ip), sxc_h(x, d, a)).words
  (w + w % 2) * 8
}
## Every argument from its slot to its place, and the address of the receiving object under a hidden result
## pointer. A struct result nobody receives has no address to pass.
sxc_lay := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), ci : i64, d : Decl, nf : usize, a : rt::Arena) -> bool {
  v := SxcArgs.SvCall(ip)
  if ir::opndk_is_frame(ir::i_dk(ip)) {
    if ir::frame_bytes(x.f, usize(ir::i_dv(ip))) != 8 * struct_words(x.decls, x.src, d.ret_ts, d.ret_tl, a) { return false }
  } else if d.ret_tl != 0 and struct_decl_of(x.decls, x.src, d.ret_ts, d.ret_tl) >= 0 { return false }
  area := sxc_area(x, ip, ci, d, nf, a)
  if area != 0 { sx_put(sb, "  subq $"); sx_u(sb, area); sx_put(sb, ", %rsp\n") }
  h := sxc_h(x, d, a)
  mut u : SxcUsed = sxc_used_none(h)
  mut j : usize = 0
  while j < ir::i_n(ip) {
    p : SxcAt = sxc_place(x, v, ci, nf, a, h, j, u)
    sxc_arg(sb, x, v, ci, nf, a, j, p)
    u = sxc_after(x, v, ci, nf, a, j, u, p)
    j = j + 1
  }
  h == 0 or sx_base(sb, x, SxR.XrDi, ir::i_dk(ip), ir::i_dv(ip))
}
## After the `call`: the stack area released and the result received. A struct of one or two eightbytes comes in
## %rax, %rdx and %xmm0, %xmm1 by their classes, a wider one is written already; the high bits of a narrow
## scalar are undefined. A brand or an alias of `f64` comes in %rax, where a definition leaves it for this
## program beside C's %xmm0 (`OpRet`).
sxc_result := fn(in out sb : rt::StrBuf, x : SxX, ip : ptr(mut ir::IrInst), ci : i64, d : Decl, nf : usize, a : rt::Arena) -> bool {
  area := sxc_area(x, ip, ci, d, nf, a)
  if area != 0 { sx_put(sb, "  addq $"); sx_u(sb, area); sx_put(sb, ", %rsp\n") }
  if ir::opndk_is_frame(ir::i_dk(ip)) {
    if sxc_h(x, d, a) != 0 { return true }
    emit_abi_c_ret_agg(x.decls, x.src, a, ci, sb)
    return sx_agg_res(sb, x, ip, d)
  }
  dv : Option(SxSlot) = sx_dst(ip)
  match dv {
    Some(s) => {
      if abi_c_ret_is_float(x.decls, x.src, a, d) { sx_put(sb, "  movq %xmm0, %rax\n") }
      sx_stv(sb, SxR.XrAx, s)
      sxc_bool(sb, x, s)
      sx_arrived(sb, x, s)
    }
    None => { true }
  }
}
