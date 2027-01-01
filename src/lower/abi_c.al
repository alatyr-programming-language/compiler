## selfhost::lower::abi_c — the `@abi(c)` FOREIGN-CALL ABI (x86_64 System V AMD64, FN-9): eightbyte
## classification (INTEGER / SSE / MEMORY), the register and stack displacement of each argument, the
## variadic-C (`vac_*`) variant with its %al xmm count, the argument emitter, and aggregate RETURN
## reception. Its types: `ACDisp`, a place, and the `Ac…` ones of `ac_image`, which compares a struct's own
## layout with C's.
##
## MOD-12: `src/lower.al` supplies module `lower`'s own items and `src/lower/` supplies its children;
## the two halves are ONE module scope (Modules §1), so `driver`'s `lower::` call sites are untouched
## and this file is a DESCENDANT of `lower`. Every UNQUALIFIED name it does not import — `streq`,
## `decl_get`, `callee_decl_idx`, `emit_expr`, `emit_arg`, `slot_of` — binds `lower.al`'s OWN
## declaration through the ancestor chain (Modules §3), not an unrelated module's private duplicate.
##
## This band names NO module global; its types are unique in the tree and used only here, so they travel
## with the band. Its entry points are re-imported into `lower.al` by BARE NAME, which leaves every
## call site unchanged and keeps the boundary `@inline`-transparent.
##
## It is the C-ABI HALF of the audit's 2 743-line `abi` band. The other half stays in `src/lower.al`:
## `emit_arg`, `emit_call_args`, `emit_call_dispatch` and the float classifiers are either `pub`, or
## called BY an already-moved child (`lower::fnval` names `emit_call_args`, `nstack_args`, `align_pad`,
## `param_is_float_sse`, `callee_param_is_float`, `callee_has_float_param`), and a child-to-child call
## is a SIBLING reach Modules §3 gives no legal spelling.
##
## NOTE the import ORDER: a BARE module alias (`strbuf := rt`) followed by a listed projection is a
## parse error in the self-host parser unless a QUALIFIED alias (`x := m::y`) separates them.
strbuf := rt
fld_p := ast::fld_p
param_p := ast::param_p
(Arg, Decl, Expr, Param) := ast
(push_str, push_int) := strbuf
(CSpan, LCtx, arg_expr_at, decl_at) := lower_ctx
(decl_is_variadic, type_is_variadic_rest) := lower_attrs
(lower_show_src_line) := lower::ctfold
(arr_field_elem_span, base_type_name, eff_field_wsize, enum_decl_of, enum_inst_words, field_words, is_niche_folded, is_packed, is_union_decl, is_view_type, layout_kind, layout_kind_is_byte, param_place_scalar, param_pos, path_hop, round_up_to, scalar_byte_size, std_struct_is_byte_writable, std_struct_is_u8_pair, std_struct_is_word_granular, struct_decl_of, struct_has_layout_lever, struct_is_byte_image, struct_nfields, struct_words, subst_field_ty, typearg_at) := lower_layout

## ============================================================================================
## C-ABI FOREIGN CALLS (x86_64 System V AMD64 — spec 150 §FN-9). FIRST FFI increment: the
## ARGUMENT-PASSING ABI at an `@abi(c)` call site. Our INTERNAL ABI always passes an aggregate BY
## REFERENCE; the C ABI instead CLASSES each aggregate ≤ 16 bytes into eightbytes and passes an
## all-integer aggregate BY VALUE in the integer registers (%rdi %rsi %rdx %rcx %r8 %r9, shared
## with scalar args in source order). DEFERRED (fail loud in `abi_c_param_words`, not attempted
## here): a struct/scalar with a float/double field or type (SSE class → xmm regs); a struct > 16
## bytes (MEMORY class → by-reference to a caller copy); aggregate RETURN values (rax:rdx / sret);
## an enum/str/array aggregate arg; > 6 integer eightbytes total (stack args); the RECEIVING side
## (an `@abi(c)`-EXPORTED fn reading classed args); and the manifest `libs : [Lib]` parsing (MOD-9).
## Every path here is gated on `callee_is_abi_c`, and the self-host source declares NO `@abi(c)` fn,
## so none of this fires on the self-build → the TOOL-1 fixpoint stays byte-identical (NEUTRAL).
##
## True iff the fn declared at source name span `[ns, ns+nl)` carries the value-position effector
## `@abi(c)` — typically alongside `@extern` on an FFI import (`name := @extern @abi(c) fn(…) -> R`).
## Source-scan (the parser records no flag, mirroring `fn_is_naked` / `extern_symbol`): from just
## past the name skip whitespace + `:=` + whitespace, then an OPTIONAL leading `@extern` /
## `@extern("sym")`, then test for the compact `@abi(c)` effector. A spaced `@abi( c )` is not
## matched (acceptable — same restriction as `fn_is_naked`).
pub callee_is_abi_c := fn(src : ptr(u8), ns : usize, nl : usize) -> bool {
  mut p := ns + nl
  while str_at((src + p), 1) == " " or str_at((src + p), 1) == "\n" or str_at((src + p), 1) == "\t" or str_at((src + p), 1) == "\r" { p = p + 1 }
  if str_at((src + p), 2) != ":=" { return false }
  p += 2
  while str_at((src + p), 1) == " " or str_at((src + p), 1) == "\n" or str_at((src + p), 1) == "\t" or str_at((src + p), 1) == "\r" { p = p + 1 }
  ## OPTIONAL leading `@extern` / `@extern("sym")` (the FFI import form) — the parser consumes
  ## `@extern` BEFORE `@abi`, so it precedes `@abi(c)` in source. Skip it (and any `(…)`).
  if str_at((src + p), 7) == "@extern" {
    p = p + 7
    while str_at((src + p), 1) == " " or str_at((src + p), 1) == "\n" or str_at((src + p), 1) == "\t" or str_at((src + p), 1) == "\r" { p = p + 1 }
    if str_at((src + p), 1) == "(" {
      while str_at((src + p), 1) != ")" and str_at((src + p), 1) != "" { p = p + 1 }
      if str_at((src + p), 1) == ")" { p = p + 1 }
      while str_at((src + p), 1) == " " or str_at((src + p), 1) == "\n" or str_at((src + p), 1) == "\t" or str_at((src + p), 1) == "\r" { p = p + 1 }
    }
  }
  str_at((src + p), 7) == "@abi(c)"
}

## Does the callee at decl index `cidx` carry `@abi(c)`? false for an unknown callee (`cidx < 0`).
pub callee_decl_is_abi_c := fn(decls : ptr(rt::Vec), src : ptr(u8), cidx : i64) -> bool {
  if cidx < 0 { return false }
  d : Decl = deref(lower_ctx::decl_at(Decl, rt::vec_get(deref(decls), usize(cidx))))
  callee_is_abi_c(src, d.name_start, d.name_len)
}

## Bounded caller-side packing seam: the standard byte tier stores two consecutive `u8` fields at byte
## offsets 0 and 1, while SysV C carries that two-byte image in one INTEGER eightbyte. This helper is
## deliberately exact; all other sub-word and multi-word field shapes remain behind the located reject.
abi_c_is_u8_pair := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  std_struct_is_u8_pair(decls, src, s, n)
}

## The TOTAL number of SysV register eightbytes (INTEGER + SSE) consumed by the `pidx`-th param (full
## param list, 0-based) of the `@abi(c)` callee at `cidx`: an integer/pointer/float scalar → 1; a
## small struct (≤ 16 bytes = ≤ 2 words) → its 1-2 words. The per-CLASS split (INTEGER vs SSE regs) is
## `abi_c_arg_int_words` / `abi_c_arg_sse_words`; this count drives the eightbyte iteration when a
## struct's word-0 address is expanded. FAILS LOUD on the deferred classes so nothing is silently
## miscompiled: a struct > 16 bytes (MEMORY, by-reference), an enum/str aggregate param. Mirrors the
## param walk in `callee_out_scalar`. 1 for an out-of-range index (defensive — never hit for a resolved call).
pub abi_c_param_words := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, cidx : i64, pidx : usize) -> usize {
  d : Decl = deref(lower_ctx::decl_at(Decl, rt::vec_get(deref(decls), usize(cidx))))
  mut pp := d.params_head
  mut k : usize = 0
  mut res : usize = 1
  loop {
    match pp {
      Some(ppq) => {
        pm := deref(param_p(ppq))
        if k == pidx and not abi_c_by_place(pm) {
          sdi := struct_decl_of(decls, src, pm.ts, pm.tl)
          if sdi >= 0 {
            ## ≤ 16 bytes (≤ 2 words) → register eightbytes; > 16 bytes (MEMORY class) → the word count is
            ## the number of stack words the struct occupies (passed BY VALUE on the stack, increment 3a).
            res = if abi_c_is_u8_pair(decls, src, pm.ts, pm.tl) { 1 } else { struct_words(decls, src, pm.ts, pm.tl, a) }
          } else if str_at((src + pm.ts), pm.tl) == "str" {
            ## a `str` is a 2-word {ptr, len} aggregate → two INTEGER eightbytes (increment 3c).
            res = 2
          } else if enum_decl_of(decls, src, pm.ts, pm.tl) >= 0 {
            ## an enum is a {disc, payload} aggregate → 1 + max-payload words, all INTEGER (increment 3c).
            res = 1 + enum_inst_words(decls, src, pm.ts, pm.tl, a)
          } else {
            res = 1
          }
        }
        k += 1
        pp = pm.next
      }
      None => { break }
    }
  }
  res
}

## The struct TYPE span of the `pidx`-th param of the `@abi(c)` callee at `cidx` (0/0 if that param is
## not a struct, or is an address, `abi_c_by_place`) — used to per-eightbyte CLASS the argument aggregate on the emit side.
pub abi_c_param_tyspan := fn(decls : ptr(rt::Vec), src : ptr(u8), cidx : i64, pidx : usize) -> CSpan {
  d : Decl = deref(lower_ctx::decl_at(Decl, rt::vec_get(deref(decls), usize(cidx))))
  mut pp := d.params_head
  mut k : usize = 0
  mut res := CSpan(s = 0, n = 0)
  loop {
    match pp {
      Some(ppq) => {
        pm := deref(param_p(ppq))
        if k == pidx and not abi_c_by_place(pm) { res = CSpan(s = pm.ts, n = pm.tl) }
        k += 1
        pp = pm.next
      }
      None => { break }
    }
  }
  res
}

## The register class of a scalar or of one eightbyte of a struct (ABI appendix §4.1); `AwNone` while nothing known
## lies there.
AcWord := enum { AwInt, AwSse, AwNone }
ac_is_sse := fn(w : AcWord) -> bool { match w { AwSse => { true }; AwInt | AwNone => { false } } }
## The class of an eightbyte that holds both: SSE only when all of it is (ABI appendix §4.1).
ac_join := fn(x : AcWord, y : AcWord) -> AcWord {
  match x { AwNone => { y }; AwInt => { x }; AwSse => { match y { AwInt => { y }; AwSse | AwNone => { x } } } }
}

## The type `[ts, ts + tl)` of a field of the struct instance `[s, s + n)` with the instance's own argument in
## place of a type parameter. `subst_field_ty` leaves a scalar argument alone, which keeps the size; the class
## of `T` in `Box(f64)` needs the `f64`.
ac_field_ty := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, ts : usize, tl : usize, a : rt::Arena) -> CSpan {
  eff := subst_field_ty(decls, src, s, n, ts, tl, a)
  if eff.s != ts { return CSpan(s = eff.s, n = eff.n) }
  b := base_type_name(src, s, n)
  di := struct_decl_of(decls, src, b.s, b.n)
  if di < 0 { return CSpan(s = ts, n = tl) }
  pos := param_pos(decls, usize(di), src, ts, tl, a)
  if pos < 0 { return CSpan(s = ts, n = tl) }
  ta := typearg_at(src, b.s, b.n, usize(pos))
  if ta.n == 0 { return CSpan(s = ts, n = tl) }
  CSpan(s = ta.s, n = ta.n)
}
## A scalar as C takes it: its class and its bytes, 0 for a type whose width in C is not known here (an enum, whose
## tag is a word in this compiler, #2033) and for one that is no scalar. A brand or an alias is what it names.
AcLeaf := struct { cls : AcWord, bytes : usize }
ac_leaf := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> AcLeaf {
  b := base_type_name(src, s, n)
  if is_niche_folded(src, s, n) { return AcLeaf(cls = AcWord.AwInt, bytes = 8) }
  if enum_decl_of(decls, src, b.s, b.n) >= 0 { return AcLeaf(cls = AcWord.AwInt, bytes = 0) }
  if n >= 3 and (str_at((src + s), 3) == "fn(" or str_at((src + s), 3) == "ptr") { return AcLeaf(cls = AcWord.AwInt, bytes = 8) }
  t : ir::VTy = sema::sema_vty_name(src, s, n, decls)
  c : ir::VCls = t.cls
  match c {
    VcFloat => { AcLeaf(cls = AcWord.AwSse, bytes = usize(t.bytes)) }
    VcInt | VcBool | VcPtr => { AcLeaf(cls = AcWord.AwInt, bytes = usize(t.bytes)) }
    VcAbsent | VcUnknown | VcLit | VcAgg => { AcLeaf(cls = AcWord.AwNone, bytes = 0) }
  }
}

## The size and alignment C gives a type, size 0 when they are not known here.
AcExt := struct { size : usize, align : usize }
ac_ext_none := fn() -> AcExt { AcExt(size = 0, align = 1) }
## Of the struct or scalar `[s, s + n)`. A packed or aligned struct and a union are not known.
ac_c_ext := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, s : usize, n : usize) -> AcExt {
  b := base_type_name(src, s, n)
  di := struct_decl_of(decls, src, b.s, b.n)
  if di < 0 {
    l : AcLeaf = ac_leaf(decls, src, s, n)
    if l.bytes == 0 { return ac_ext_none() }
    return AcExt(size = l.bytes, align = l.bytes)
  }
  if not ac_plain(decls, src, b.s, b.n) { return ac_ext_none() }
  d : Decl = deref(lower_ctx::decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut at : usize = 0
  mut al : usize = 1
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        e : AcExt = ac_c_field_ext(decls, src, a, s, n, fd.ts, fd.tl, fd.wsize)
        if e.size == 0 { return ac_ext_none() }
        at = round_up_to(at, e.align) + e.size
        if e.align > al { al = e.align }
        f = fd.next
      }
      None => { break }
    }
  }
  AcExt(size = round_up_to(at, al), align = al)
}
ac_plain := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  not is_packed(decls, src, s, n) and not is_union_decl(decls, src, s, n) and not struct_has_layout_lever(decls, src, s, n)
}
## Of a field of type `[ts, ts + tl)`, parsed width `wsize`, of the struct `[s, s + n)`. A view is not known: its
## elements may be narrow, which the legacy emitter keeps at another stride.
ac_c_field_ext := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, s : usize, n : usize, ts : usize, tl : usize, wsize : usize) -> AcExt {
  ty := ac_field_ty(decls, src, s, n, ts, tl, a)
  if ac_is_slice(src, ty.s, ty.n) { return ac_ext_none() }
  es := arr_field_elem_span(src, ty.s, ty.n)
  if es.n == 0 { return ac_c_ext(decls, src, a, ty.s, ty.n) }
  el := ac_field_ty(decls, src, s, n, es.s, es.n, a)
  e : AcExt = ac_c_ext(decls, src, a, el.s, el.n)
  AcExt(size = e.size * eff_field_wsize(decls, src, s, n, ts, tl, wsize, a), align = e.align)
}

## How the bytes of a struct in this compiler's memory compare with the bytes C expects, worst last:
## the same; every scalar at C's offset, but a narrow integer in a whole word, whose high bytes C leaves undefined;
## not known here; something at another offset, of another size, or an `f32` kept as an `f64`.
AcLay := enum { LySame, LyWider, LyUnknown, LyUnlike }
ac_lay_same := fn(x : AcLay) -> bool { match x { LySame => { true }; LyWider | LyUnknown | LyUnlike => { false } } }
## Whether every scalar lies at C's offset, so that C's classes hold for the words.
ac_lay_placed := fn(x : AcLay) -> bool { match x { LySame | LyWider => { true }; LyUnknown | LyUnlike => { false } } }
ac_lay_worse := fn(x : AcLay, y : AcLay) -> AcLay {
  match x {
    LySame => { y }
    LyWider => { match y { LySame => { x }; LyWider | LyUnknown | LyUnlike => { y } } }
    LyUnknown => { match y { LyUnlike => { y }; LySame | LyWider | LyUnknown => { x } } }
    LyUnlike => { x }
  }
}
## The answer for a struct: that comparison, and the classes of its first two eightbytes by C's layout.
AcImage := struct { lay : AcLay, w0 : AcWord, w1 : AcWord }
## `m` with the answer `y` for one more part.
ac_image_lay := fn(m : AcImage, y : AcLay) -> AcImage { AcImage(lay = ac_lay_worse(m.lay, y), w0 = m.w0, w1 = m.w1) }
## Where a part lies: its offset in this compiler's memory, whether that place is a byte image (`path_hop`), and
## its offset in C's.
AcPlace := struct { own : usize, image : bool, c : usize }

## The whole question for the struct `[s, s + n)`. Its own offsets come from `path_hop`, which the emitters place a
## field by, and its size from `struct_words`; nothing is inferred from how many fields there are or of what kind.
ac_image := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, s : usize, n : usize) -> AcImage {
  z := AcImage(lay = AcLay.LySame, w0 = AcWord.AwNone, w1 = AcWord.AwNone)
  m : AcImage = ac_image_struct(decls, src, a, s, n, AcPlace(own = 0, image = false, c = 0), z)
  e : AcExt = ac_c_ext(decls, src, a, s, n)
  if e.size != 0 and (e.size + 7) / 8 != struct_words(decls, src, s, n, a) { return ac_image_lay(m, AcLay.LyUnlike) }
  m
}
## `m` with the struct `[s, s + n)` at `p`.
ac_image_struct := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, s : usize, n : usize, p : AcPlace, m0 : AcImage) -> AcImage {
  b := base_type_name(src, s, n)
  di := struct_decl_of(decls, src, b.s, b.n)
  if di < 0 or not ac_plain(decls, src, b.s, b.n) { return ac_image_lay(m0, AcLay.LyUnknown) }
  ## Written by bytes, yet `path_hop` reads it by words: a byte array beside an array of anything else.
  if not p.image and layout_kind_is_byte(layout_kind(decls, src, s, n, a)) and not struct_is_byte_image(decls, src, s, n, a) { return ac_image_lay(m0, AcLay.LyUnknown) }
  d : Decl = deref(lower_ctx::decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut m := m0
  mut at : usize = 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        h := path_hop(decls, src, s, n, p.image, fd.ns, fd.nl, a)
        e : AcExt = ac_c_field_ext(decls, src, a, s, n, fd.ts, fd.tl, fd.wsize)
        if not h.ok or e.size == 0 { return ac_image_lay(m, AcLay.LyUnknown) }
        ## A struct alone may keep as an `f64` the `f32` it keeps in four bytes inside a byte image, and a copy of it
        ## out of the image then reads the wrong value (`p : P = s.w`), so such a struct is not vouched for.
        if p.image and ac_is_f32(decls, src, a, s, n, fd.ts, fd.tl) {
          alone := path_hop(decls, src, s, n, false, fd.ns, fd.nl, a)
          if not alone.byte { m = ac_image_lay(m, AcLay.LyUnknown) }
        }
        at = round_up_to(at, e.align)
        q := AcPlace(own = p.own + usize(h.off), image = h.byte, c = p.c + at)
        m = ac_image_field(decls, src, a, s, n, fd.ts, fd.tl, fd.wsize, q, m)
        at = at + e.size
        f = fd.next
      }
      None => { break }
    }
  }
  m
}
## Whether the field of type `[ts, ts + tl)` of the struct `[s, s + n)` is an `f32`, a brand or an alias of one.
ac_is_f32 := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, s : usize, n : usize, ts : usize, tl : usize) -> bool {
  ty := ac_field_ty(decls, src, s, n, ts, tl, a)
  b := base_type_name(src, ty.s, ty.n)
  if arr_field_elem_span(src, ty.s, ty.n).n != 0 or struct_decl_of(decls, src, b.s, b.n) >= 0 { return false }
  l : AcLeaf = ac_leaf(decls, src, ty.s, ty.n)
  ac_is_sse(l.cls) and l.bytes == 4
}
## `m` with the field of type `[ts, ts + tl)` of the struct `[s, s + n)` at `p`. The elements of an array in a byte
## image are single bytes (`std_struct_is_byte_writable`); elsewhere each takes whole words (`field_words`). One that
## is a struct of narrower fields is not followed: its place in an array is another question than in a field.
ac_image_field := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, s : usize, n : usize, ts : usize, tl : usize, wsize : usize, p : AcPlace, m0 : AcImage) -> AcImage {
  ty := ac_field_ty(decls, src, s, n, ts, tl, a)
  own := subst_field_ty(decls, src, s, n, ts, tl, a)
  es := arr_field_elem_span(src, ty.s, ty.n)
  if es.n == 0 { return ac_image_value(decls, src, a, ty, own.s, own.n, p, m0) }
  el := ac_field_ty(decls, src, s, n, es.s, es.n, a)
  eb := base_type_name(src, el.s, el.n)
  if struct_decl_of(decls, src, eb.s, eb.n) >= 0 and not std_struct_is_word_granular(decls, src, el.s, el.n, a) { return ac_image_lay(m0, AcLay.LyUnknown) }
  cnt := eff_field_wsize(decls, src, s, n, ts, tl, wsize, a)
  c : AcExt = ac_c_ext(decls, src, a, el.s, el.n)
  step := if p.image { 1 } else { 8 * field_words(decls, src, el.s, el.n, 1, a) }
  if cnt > 1 and step != c.size { return ac_image_lay(m0, AcLay.LyUnlike) }
  mut m := m0
  mut i : usize = 0
  ## The elements past the second eightbyte lie as the first one does and have no class to give.
  while i < cnt and (i == 0 or p.c + i * step < 16) {
    m = ac_image_value(decls, src, a, el, es.s, es.n, AcPlace(own = p.own + i * step, image = p.image, c = p.c + i * step), m)
    i = i + 1
  }
  m
}
## `m` with a value at `p` of the type `ty`, which the layout code knows by the span `[os, os + on)`: a struct, or a
## scalar, kept at its own width in a byte image (`scalar_byte_size`) and in a whole word elsewhere.
ac_image_value := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, ty : CSpan, os : usize, on : usize, p : AcPlace, m : AcImage) -> AcImage {
  b := base_type_name(src, ty.s, ty.n)
  if struct_decl_of(decls, src, b.s, b.n) >= 0 { return ac_image_struct(decls, src, a, ty.s, ty.n, p, m) }
  l : AcLeaf = ac_leaf(decls, src, ty.s, ty.n)
  if l.bytes == 0 { return ac_image_lay(m, AcLay.LyUnknown) }
  kept := if p.image { scalar_byte_size(src, os, on) } else { 8 }
  mut y := AcLay.LySame
  if p.own != p.c or kept < l.bytes or (kept != l.bytes and ac_is_sse(l.cls)) { y = AcLay.LyUnlike }
  else if kept != l.bytes { y = AcLay.LyWider }
  r : AcImage = ac_image_lay(m, y)
  e := p.c / 8
  if e == 0 { return AcImage(lay = r.lay, w0 = ac_join(r.w0, l.cls), w1 = r.w1) }
  if e == 1 { return AcImage(lay = r.lay, w0 = r.w0, w1 = ac_join(r.w1, l.cls)) }
  r
}

## Whether the struct `[s, s + n)` keeps one word for each of its fields.
ac_word_per_field := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, s : usize, n : usize) -> bool {
  struct_words(decls, src, s, n, a) == struct_nfields(decls, src, s, n, a)
}
## Whether C is on the other side of `d`: an `@extern` declaration or an `@export`. Between two functions of
## this program any placement both ends share is right.
ac_crosses := fn(src : ptr(u8), d : Decl) -> bool {
  extern_symbol(src, d.name_start, d.name_len).n != 0 or export_name(src, d.name_start, d.name_len).n != 0
}
## Whether the struct `[s, s + n)` crosses by value in the `@abi(c)` function `d`. One whose bytes are C's crosses:
## in memory when it is wider than two words, by C's classes otherwise. One that is unlike C's crosses between two
## functions of this program alone, and any other one wherever it goes, if it is wide or has a word for each field.
## That last rule is the whole one for a function the program uses as a value: a call through the value places the
## words so and cannot ask (`lower::fnuse`).
pub abi_c_struct_crosses := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, d : Decl, s : usize, n : usize) -> bool {
  whole := struct_words(decls, src, s, n, a) > 2 or ac_word_per_field(decls, src, a, s, n)
  if fnuse::fu_used(d) { return whole or abi_c_is_u8_pair(decls, src, s, n) }
  m : AcImage = ac_image(decls, src, a, s, n)
  y : AcLay = m.lay
  match y {
    LySame => { true }
    LyWider | LyUnknown => { whole }
    LyUnlike => { whole and not ac_crosses(src, d) }
  }
}
## The register of word `ei` of a struct with a word for each field and no class of its own: an SSE one for a
## field spelled `f64` or `f32`, as both ends read it.
ac_field_sse := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, ei : usize) -> bool {
  d : Decl = deref(lower_ctx::decl_at(Decl, rt::vec_get(deref(decls), usize(struct_decl_of(decls, src, s, n)))))
  mut f := d.fields_head
  mut k : usize = 0
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        if k == ei { return str_at((src + fd.ts), fd.tl) == "f64" or str_at((src + fd.ts), fd.tl) == "f32" }
        k += 1
        f = fd.next
      }
      None => { break }
    }
  }
  false
}

## Whether eightbyte `ei` of the struct `[s, s + n)` is of the SSE class in the `@abi(c)` function `d`. Asked for an
## argument (which register the word rides in) and for a result (which one it arrives in), after
## `abi_c_refuse_unclassed` or `abi_c_struct_crosses` admitted the struct.
pub abi_c_eightbyte_is_sse := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, d : Decl, s : usize, n : usize, ei : usize) -> bool {
  if struct_decl_of(decls, src, s, n) < 0 { return false }
  older := fnuse::fu_used(d)
  if older and abi_c_is_u8_pair(decls, src, s, n) { return false }
  m : AcImage = ac_image(decls, src, a, s, n)
  if not older and ac_lay_placed(m.lay) { return ac_is_sse(if ei == 0 { m.w0 } else { m.w1 }) }
  if not ac_word_per_field(decls, src, a, s, n) { panic("selfhost: @abi(c) aggregate with a non-eightbyte-aligned field: its class was asked before `abi_c_refuse_unclassed`") }
  ac_field_sse(decls, src, s, n, ei)
}

## Whether `d` passes or returns by value a struct of one or two eightbytes with a field that holds more or less
## than one: a nested struct, an array, a generic instance. Such a signature is placed whole or refused
## (`ac_spread_placed`, `abi_c_parts_placed`): a wrong place beside it would be a silent wrong value.
pub abi_c_has_spread := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl, a : rt::Arena) -> bool {
  if d.ret_tl != 0 and ac_is_spread(decls, src, a, d.ret_ts, d.ret_tl) { return true }
  mut pp := d.params_head
  mut res := false
  loop {
    match pp {
      Some(ppq) => {
        pm := deref(param_p(ppq))
        if not abi_c_by_place(pm) and ac_is_spread(decls, src, a, pm.ts, pm.tl) { res = true }
        pp = pm.next
      }
      None => { break }
    }
  }
  res
}
ac_is_spread := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, s : usize, n : usize) -> bool {
  if struct_decl_of(decls, src, s, n) < 0 or abi_c_is_u8_pair(decls, src, s, n) { return false }
  struct_words(decls, src, s, n, a) <= 2 and not ac_word_per_field(decls, src, a, s, n)
}
## Whether the type `[s, s + n)` is an `f64`, a brand or an alias of one.
ac_is_f64 := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, s : usize, n : usize) -> bool {
  if n == 0 or is_niche_folded(src, s, n) or struct_decl_of(decls, src, s, n) >= 0 or enum_decl_of(decls, src, s, n) >= 0 { return false }
  l : AcLeaf = ac_leaf(decls, src, s, n)
  ac_is_sse(l.cls) and l.bytes == 8
}
## Whether C itself answers the `@abi(c)` declaration `d`: an `@extern` whose symbol no `@export` of this program
## defines, and that the program does not use as a value. A definition takes a brand or an alias of a float in an
## integer register, for its callers here and through a function value place it so; C takes it where it takes the
## float.
ac_c_answers := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl) -> bool {
  if not callee_is_abi_c(src, d.name_start, d.name_len) or fnuse::fu_used(d) { return false }
  ex := extern_symbol(src, d.name_start, d.name_len)
  if ex.n == 0 { return false }
  cnt := rt::vec_len(deref(decls))
  mut i : usize = 0
  while i < cnt {
    o : Decl = deref(lower_ctx::decl_at(Decl, rt::vec_get(deref(decls), i)))
    if o.is_fn and o.name_len != 0 {
      en := export_name(src, o.name_start, o.name_len)
      if en.n == ex.n and str_at((src + en.s), en.n) == str_at((src + ex.s), ex.n) { return false }
    }
    i = i + 1
  }
  true
}
## Whether parameter `pidx` of the `@abi(c)` function at `cidx` rides in an SSE register: one spelled as a float,
## or a brand or an alias of `f64` that C reads (`ac_c_answers`).
pub abi_c_param_is_float := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, cidx : i64, pidx : usize) -> bool {
  if cidx < 0 { return false }
  if callee_param_is_float(decls, src, a, cidx, pidx) { return true }
  ts := abi_c_param_tyspan(decls, src, cidx, pidx)
  ac_is_f64(decls, src, a, ts.s, ts.n) and ac_c_answers(decls, src, deref(lower_ctx::decl_at(Decl, rt::vec_get(deref(decls), usize(cidx)))))
}
## Whether a call of the `@abi(c)` function `d` finds its scalar result in %xmm0, by the same rule.
pub abi_c_ret_is_float := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, d : Decl) -> bool {
  fn_returns_float(d, src) or (ac_is_f64(decls, src, a, d.ret_ts, d.ret_tl) and ac_c_answers(decls, src, d))
}
## A `Slice(T)`, whose type a signature may record by its head alone.
ac_is_slice := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  b := base_type_name(src, s, n)
  is_view_type(src, s, n) or str_at((src + b.s), b.n) == "Slice"
}
## Whether the type `[s, s + n)` is a scalar whose register both emitters choose as C does in the function `d`: an
## integer, a `bool`, a pointer, or an `f64`. Not an `f32`, which they pass as an `f64`, nor a brand or an alias of
## a float unless C answers, nor a slice, a tuple or an array.
ac_scalar_placed := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, d : Decl, s : usize, n : usize) -> bool {
  if is_niche_folded(src, s, n) or ac_is_slice(src, s, n) or struct_decl_of(decls, src, s, n) >= 0 or enum_decl_of(decls, src, s, n) >= 0 { return false }
  l : AcLeaf = ac_leaf(decls, src, s, n)
  c : AcWord = l.cls
  match c {
    AwInt => { true }
    AwSse => { l.bytes == 8 and (str_at((src + s), n) == "f64" or ac_c_answers(decls, src, d)) }
    AwNone => { false }
  }
}
## Whether the bytes of `[s, s + n)`, when it is a struct, are C's (`ac_image`), in registers or in memory.
pub abi_c_part_is_c := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, s : usize, n : usize) -> bool {
  if struct_decl_of(decls, src, s, n) < 0 { return true }
  m : AcImage = ac_image(decls, src, a, s, n)
  ac_lay_same(m.lay)
}
## Whether every by-value part of `d` beside a struct `abi_c_has_spread` names is placed as C does, by either
## emitter: a scalar (`ac_scalar_placed`), a struct whose bytes are C's (`abi_c_part_is_c`), and no slice,
## whose narrow elements the legacy emitter keeps at another stride. The result is such a part too.
pub abi_c_parts_placed := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl, a : rt::Arena) -> bool {
  if d.ret_tl != 0 and (ac_is_slice(src, d.ret_ts, d.ret_tl) or not abi_c_part_is_c(decls, src, a, d.ret_ts, d.ret_tl)) { return false }
  if d.ret_tl != 0 and not ir::build_never::decl_never(decls, src, d) and struct_decl_of(decls, src, d.ret_ts, d.ret_tl) < 0 and not ac_scalar_placed(decls, src, a, d, d.ret_ts, d.ret_tl) { return false }
  mut pp := d.params_head
  mut res := true
  loop {
    match pp {
      Some(ppq) => {
        pm := deref(param_p(ppq))
        agg := struct_decl_of(decls, src, pm.ts, pm.tl) >= 0 or enum_decl_of(decls, src, pm.ts, pm.tl) >= 0 or str_at((src + pm.ts), pm.tl) == "str"
        rest := type_is_variadic_rest(src, pm.ts, pm.tl)
        if str_at((src + pm.ts), pm.tl) != "str" and ac_is_slice(src, pm.ts, pm.tl) { res = false }
        if not abi_c_by_place(pm) and not abi_c_part_is_c(decls, src, a, pm.ts, pm.tl) { res = false }
        if not abi_c_by_place(pm) and not agg and not rest and not ac_scalar_placed(decls, src, a, d, pm.ts, pm.tl) { res = false }
        pp = pm.next
      }
      None => { break }
    }
  }
  res
}
## Whether the legacy emitter places every other part of a signature `abi_c_has_spread` names: what
## `abi_c_parts_placed` admits, `str`, and structs of at most two words. It passes an `out` scalar by value, a folded
## `Option(ptr(T))` as two words and a narrow slice at another stride, so those are refused, and so is a `...`
## rest, whose types are not declared.
ac_spread_placed := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl, a : rt::Arena) -> bool {
  if decl_is_variadic(d, src, a) or not abi_c_parts_placed(decls, src, d, a) { return false }
  if d.ret_tl != 0 and struct_decl_of(decls, src, d.ret_ts, d.ret_tl) >= 0 and not ac_struct_placed(decls, src, a, d.ret_ts, d.ret_tl) { return false }
  mut pp := d.params_head
  mut res := true
  loop {
    match pp {
      Some(ppq) => {
        pm := deref(param_p(ppq))
        if abi_c_by_place(pm) { res = false }
        if enum_decl_of(decls, src, pm.ts, pm.tl) >= 0 and not abi_c_enum_is_int(decls, src, pm.ts, pm.tl) { res = false }
        if struct_decl_of(decls, src, pm.ts, pm.tl) >= 0 and not ac_struct_placed(decls, src, a, pm.ts, pm.tl) { res = false }
        pp = pm.next
      }
      None => { break }
    }
  }
  res
}
ac_struct_placed := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, s : usize, n : usize) -> bool {
  not ac_is_slice(src, s, n) and not abi_c_is_u8_pair(decls, src, s, n) and abi_c_part_is_c(decls, src, a, s, n)
}
## The located refusal of a by-value struct, a parameter or the result of the `@abi(c)` function `d`, whose words
## do not cross (`abi_c_struct_crosses`), and of a signature the legacy emitter does not place whole (`ac_spread_placed`).
abi_c_refuse_unclassed := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl, a : rt::Arena, at : usize) {
  mut bad := false
  if d.ret_tl != 0 and struct_decl_of(decls, src, d.ret_ts, d.ret_tl) >= 0 { bad = not abi_c_struct_crosses(decls, src, a, d, d.ret_ts, d.ret_tl) }
  mut pp := d.params_head
  loop {
    match pp {
      Some(ppq) => {
        pm := deref(param_p(ppq))
        if not abi_c_by_place(pm) and struct_decl_of(decls, src, pm.ts, pm.tl) >= 0 and not abi_c_struct_crosses(decls, src, a, d, pm.ts, pm.tl) { bad = true }
        pp = pm.next
      }
      None => { break }
    }
  }
  if bad {
    lower_show_src_line(src, at)
    panic("selfhost: @abi(c) aggregate with a non-eightbyte-aligned field, passed or returned by value, is not supported on x86_64 yet: a field this compiler keeps elsewhere than C does, as a brand or an alias of a narrow type beside another field, an `f32` beside a 64-bit field, a view, an enum with a payload, or an array of 2- or 4-byte elements; or a struct with two fields in one word, where the program also uses the function as a value (#1992)")
  }
  if not abi_c_has_spread(decls, src, d, a) or ac_spread_placed(decls, src, d, a) { return }
  lower_show_src_line(src, at)
  panic("selfhost: @abi(c) aggregate with a nested, array or generic field beside a parameter or a result x86_64 does not place as C does yet: an `f32`, a brand or an alias of a float, an `Option`, a tuple, a slice, a `...` rest, an `out` place, or a struct C lays out otherwise (#1992): refused rather than passed wrongly")
}

## The number of INTEGER-register eightbytes the `pidx`-th arg consumes: a float scalar → 0; an integer
## /pointer scalar → 1; a struct → its INTEGER (non-SSE) eightbytes. The int-register counter is
## INDEPENDENT of the SSE counter (SysV counts the two classes separately).
abi_c_arg_int_words := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, cidx : i64, pidx : usize) -> usize {
  if abi_c_param_is_float(decls, src, a, cidx, pidx) { return 0 }
  ts := abi_c_param_tyspan(decls, src, cidx, pidx)
  if struct_decl_of(decls, src, ts.s, ts.n) >= 0 {
    if struct_words(decls, src, ts.s, ts.n, a) > 2 { return 0 }   ## MEMORY (> 16 bytes) → stack, no int regs
    if abi_c_is_u8_pair(decls, src, ts.s, ts.n) { return 1 }
    nw := abi_c_param_words(decls, src, a, cidx, pidx)
    mut c : usize = 0
    mut ei : usize = 0
    while ei < nw {
      if abi_c_eightbyte_is_sse(decls, src, a, deref(lower_ctx::decl_get(decls, usize(cidx))), ts.s, ts.n, ei) == false { c = c + 1 }
      ei += 1
    }
    return c
  }
  ## an enum / `str` aggregate — every eightbyte is INTEGER (no float fields); ≤ 16 bytes rides its
  ## word count in integer regs, > 16 bytes goes MEMORY (stack) → no int regs (increment 3c).
  if enum_decl_of(decls, src, ts.s, ts.n) >= 0 or str_at((src + ts.s), ts.n) == "str" {
    w := abi_c_param_words(decls, src, a, cidx, pidx)
    if w > 2 { return 0 }
    return w
  }
  1
}

## The number of SSE-register eightbytes the `pidx`-th arg consumes: a float scalar → 1; a struct → its
## SSE (all-float) eightbytes; an integer scalar → 0. The SSE dual of `abi_c_arg_int_words`.
abi_c_arg_sse_words := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, cidx : i64, pidx : usize) -> usize {
  if abi_c_param_is_float(decls, src, a, cidx, pidx) { return 1 }
  ts := abi_c_param_tyspan(decls, src, cidx, pidx)
  if struct_decl_of(decls, src, ts.s, ts.n) >= 0 {
    if struct_words(decls, src, ts.s, ts.n, a) > 2 { return 0 }   ## MEMORY (> 16 bytes) → stack, no SSE regs
    if abi_c_is_u8_pair(decls, src, ts.s, ts.n) { return 0 }
    nw := abi_c_param_words(decls, src, a, cidx, pidx)
    mut c : usize = 0
    mut ei : usize = 0
    while ei < nw {
      if abi_c_eightbyte_is_sse(decls, src, a, deref(lower_ctx::decl_get(decls, usize(cidx))), ts.s, ts.n, ei) { c = c + 1 }
      ei += 1
    }
    return c
  }
  0
}

## Whether `pm` is passed as the ADDRESS of the caller's place, whatever its type: an `out` / `in out`
## parameter (Functions §4.1; ABI appendix §1). An address is one INTEGER eightbyte, never the
## aggregate behind it, so `abi_c_param_words`, `abi_c_param_tyspan` and `abi_c_param_is_agg` answer a
## scalar for it on both sides of a call. `emit_arg` pushes an aggregate's address already; a scalar place it
## still pushes by value, so a legacy call of one fails at run time (#1992).
abi_c_by_place := fn(pm : Param) -> bool { ast::param_by_place(pm) or ast::param_array_by_place(pm) }

## The bytes of a scalar whose type name states its width, 0 for a brand, an enum and every other type.
abi_c_known_width := fn(src : ptr(u8), s : usize, n : usize) -> usize {
  w := scalar_width::subword_bytes(src, s, n)
  if w != 0 { return w }
  t := str_at((src + s), n)
  if t == "u64" or t == "i64" or t == "usize" or t == "isize" or t == "bits64" or t == "f64" { return 8 }
  if n > 4 and str_at((src + s), 4) == "ptr(" { return 8 }
  0
}
## The narrowest scalar in the struct `[s, s + n)`, 0 when a field is of a type whose C layout is not known to
## be this compiler's: an enum (its tag is a word here, #2033), a brand, a view, an array of 2- or 4-byte
## elements, and a nested struct that is not all words.
abi_c_struct_narrowest := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> usize {
  di := struct_decl_of(decls, src, s, n)
  if di < 0 { return 0 }
  d : Decl = deref(lower_ctx::decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  mut f := d.fields_head
  mut res : usize = 8
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        eff := subst_field_ty(decls, src, s, n, fd.ts, fd.tl, a)
        es := arr_field_elem_span(src, eff.s, eff.n)
        mut w : usize = 0
        if es.n != 0 {
          w = abi_c_known_width(src, es.s, es.n)
          if is_view_type(src, eff.s, eff.n) or w == 2 or w == 4 { w = 0 }
        } else {
          w = abi_c_known_width(src, eff.s, eff.n)
          if w == 0 and abi_c_struct_narrowest(decls, src, eff.s, eff.n, a) == 8 { w = 8 }
        }
        if w < res { res = w }
        f = fd.next
      }
      None => { break }
    }
  }
  res
}
## Whether the struct `[s, s + n)` lies in memory as a C compiler lays it out: whole words at their own
## offsets, or the byte-exact tiers. A struct that mixes a narrow field with a word keeps one word per field
## in this compiler.
pub abi_c_struct_is_c := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> bool {
  w := abi_c_struct_narrowest(decls, src, s, n, a)
  if w == 0 { return false }
  if is_packed(decls, src, s, n) { return true }
  if w == 8 { return std_struct_is_word_granular(decls, src, s, n, a) }
  layout_kind_is_byte(layout_kind(decls, src, s, n, a)) and std_struct_is_byte_writable(decls, src, s, n, a)
}
## Whether the enum `[s, s + n)` is a tag word and at most one payload word, neither of them a float: two INTEGER
## eightbytes, as `abi_c_param_words` counts them. A generic one may be folded into fewer words, and C would
## put a float payload in an SSE register.
pub abi_c_enum_is_int := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize) -> bool {
  di := enum_decl_of(decls, src, s, n)
  if di < 0 { return false }
  d : Decl = deref(lower_ctx::decl_at(Decl, rt::vec_get(deref(decls), usize(di))))
  if d.is_generic { return false }
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(fld_p(fq))
        if fd.arity > 1 { return false }
        if fd.arity == 1 {
          t := str_at((src + fd.ts), fd.tl)
          if abi_c_known_width(src, fd.ts, fd.tl) == 0 or t == "f64" or t == "f32" { return false }
        }
        f = fd.next
      }
      None => { break }
    }
  }
  true
}
## Whether the `@abi(c)` function `d` has an `out` / `in out` struct laid out unlike C's. Its address crosses
## the boundary, so one side would write over the other's memory or read a field where none is.
pub abi_c_has_alien_place := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl, a : rt::Arena) -> bool {
  mut pp := d.params_head
  mut res := false
  loop {
    match pp {
      Some(ppq) => {
        pm := deref(param_p(ppq))
        if ast::param_by_place(pm) and struct_decl_of(decls, src, pm.ts, pm.tl) >= 0 and not abi_c_struct_is_c(decls, src, pm.ts, pm.tl, a) { res = true }
        pp = pm.next
      }
      None => { break }
    }
  }
  res
}
## The located refusal of such a place, or of a by-value struct without classes, in the definition of the function at `cidx`, or at a call of it: `at` is
## the source position to show.
pub abi_c_refuse_alien_place := fn(decls : ptr(rt::Vec), src : ptr(u8), cidx : i64, a : rt::Arena, at : usize) {
  d : Decl = deref(lower_ctx::decl_at(Decl, rt::vec_get(deref(decls), usize(cidx))))
  abi_c_refuse_unclassed(decls, src, d, a, at)
  if not abi_c_has_alien_place(decls, src, d, a) { return }
  lower_show_src_line(src, at)
  panic("selfhost: x86_64 does not pass an `out` / `in out` struct through `@abi(c)` when its fields do not lie where C puts them (an enum or a brand field, a narrow field beside a 64-bit one, an array of 2- or 4-byte elements; #1992): refused rather than writing over the other side's memory")
}

## Whether `d` has an `out` / `in out` scalar that is not known to be a word wide, or an enum. Alatyr's own
## callers pass a whole-word place and a definition writes the whole word, but a C caller's `unsigned *` names
## four bytes, and the store would run over what lies after them. An enum's tag is a word here too (#2033), and
## `emit_fn` refuses its store.
pub abi_c_has_narrow_place := fn(decls : ptr(rt::Vec), src : ptr(u8), d : Decl) -> bool {
  mut pp := d.params_head
  mut res := false
  loop {
    match pp {
      Some(ppq) => {
        pm := deref(param_p(ppq))
        if param_place_scalar(pm, src, decls) {
          t := str_at((src + pm.ts), pm.tl)
          if t != "i64" and t != "u64" and t != "isize" and t != "usize" and t != "ptr" { res = true }
        }
        if ast::param_by_place(pm) and enum_decl_of(decls, src, pm.ts, pm.tl) >= 0 { res = true }
        pp = pm.next
      }
      None => { break }
    }
  }
  res
}

## Is the `pidx`-th param of the `@abi(c)` callee at `cidx` an AGGREGATE (a struct)? An aggregate arg
## is anchored on the value stack by its word-0 ADDRESS (`emit_arg` passes it by reference), so its
## eightbytes must be LOADED from `[address]` into the integer registers; a scalar arg is anchored by
## its VALUE and pops straight into its register. Distinguishing the two is why the pop can't key on
## the eightbyte COUNT alone (a 1-eightbyte struct and a scalar both consume one register).
pub abi_c_param_is_agg := fn(decls : ptr(rt::Vec), src : ptr(u8), cidx : i64, pidx : usize) -> bool {
  d : Decl = deref(lower_ctx::decl_at(Decl, rt::vec_get(deref(decls), usize(cidx))))
  mut pp := d.params_head
  mut k : usize = 0
  mut res := false
  loop {
    match pp {
      Some(ppq) => {
        pm := deref(param_p(ppq))
        ## a struct, an enum, OR a `str` is an AGGREGATE — anchored on the value stack by its word-0
        ## ADDRESS (see `emit_arg`), so its eightbytes are LOADED from `[address]` into registers, unlike
        ## a scalar which pops straight into its register (increment 3c adds enum/str to the struct case).
        if k == pidx and not abi_c_by_place(pm) and (struct_decl_of(decls, src, pm.ts, pm.tl) >= 0 or enum_decl_of(decls, src, pm.ts, pm.tl) >= 0 or str_at((src + pm.ts), pm.tl) == "str") { res = true }
        k += 1
        pp = pm.next
      }
      None => { break }
    }
  }
  res
}

## Is the `pidx`-th param of the `@abi(c)` callee at `cidx` a SysV MEMORY-class struct (> 16 bytes = >
## 2 eightbytes)? Such an arg is passed BY VALUE ON THE STACK (increment 3a), not in registers and not
## by a hidden pointer — so it consumes NO argument register (`abi_c_arg_int_words`/`_sse_words` return
## 0) and is copied into the caller's stack argument area at the call. Non-struct / ≤16-byte → false.
abi_c_param_is_mem := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, cidx : i64, pidx : usize) -> bool {
  ts := abi_c_param_tyspan(decls, src, cidx, pidx)
  if struct_decl_of(decls, src, ts.s, ts.n) >= 0 { return struct_words(decls, src, ts.s, ts.n, a) > 2 }
  ## an enum > 16 bytes is MEMORY too; a `str` is always 2 words (never MEMORY) (increment 3c).
  if enum_decl_of(decls, src, ts.s, ts.n) >= 0 { return (1 + enum_inst_words(decls, src, ts.s, ts.n, a)) > 2 }
  false
}

## Does the `@abi(c)` callee at `cidx` return a SysV MEMORY-class struct (> 16 bytes)? Such a return is
## delivered via SRET (a hidden result pointer): the caller passes the destination local's address in
## %rdi (shifting the real integer args to %rsi..), the callee writes the whole struct through it +
## returns the pointer in %rax. A ≤16-byte struct return (rax:rdx / xmm0:xmm1, increment 2) → false.
callee_abi_c_ret_mem := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, cidx : i64) -> bool {
  if cidx < 0 { return false }
  d : Decl = deref(lower_ctx::decl_at(Decl, rt::vec_get(deref(decls), usize(cidx))))
  if d.ret_tl == 0 { return false }
  if struct_decl_of(decls, src, d.ret_ts, d.ret_tl) < 0 { return false }
  struct_words(decls, src, d.ret_ts, d.ret_tl, a) > 2
}

## Is `e` a `Call` to an `@abi(c)` callee that returns a SysV MEMORY-class struct (SRET)? The binding
## `q := f(…)` routes to the sret path (publish `q`'s base on `cx.sret_call`; the C callee writes the
## struct straight into `q`'s slots). Gated on `@abi(c)` (src/ declares none) → fixpoint-neutral.
pub abi_c_ret_mem_call := fn(e : ptr(Expr), decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena) -> bool {
  match deref(e) {
    Expr::Call(cs, cl, nargs, args_head) => {
      ci := ret_call_target(decls, src, cs, cl, nargs, args_head, a)
      if ci < 0 { return false }
      if callee_decl_is_abi_c(decls, src, ci) == false { return false }
      callee_abi_c_ret_mem(decls, src, a, ci)
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}

## The starting INTEGER-register index of value arg `j` (source order) of an `@abi(c)` callee — the
## sum of the INTEGER eightbyte counts of args 0..j-1. So arg `j`'s integer eightbytes ride %rdi.. at
## `emit_argreg(abi_c_int_base(j))` onward. INDEPENDENT of the SSE counter.
abi_c_int_base := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, cidx : i64, j : usize) -> usize {
  mut base : usize = 0
  mut u : usize = 0
  while u < j {
    base = base + abi_c_arg_int_words(decls, src, a, cidx, u)
    u += 1
  }
  base
}

## The starting SSE-register index of value arg `j` — the sum of the SSE eightbyte counts of args
## 0..j-1. So arg `j`'s float eightbytes ride %xmm.. at `emit_xmmreg(abi_c_sse_base(j))` onward.
## INDEPENDENT of the integer counter (SysV counts int and SSE arg registers separately).
abi_c_sse_base := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, cidx : i64, j : usize) -> usize {
  mut base : usize = 0
  mut u : usize = 0
  while u < j {
    base = base + abi_c_arg_sse_words(decls, src, a, cidx, u)
    u += 1
  }
  base
}

## C-VARIADICS (spec 50 §7.3 — increment 3d). A §7.3 C-variadic `@abi(c)` callee has a bare `...` LAST
## param; a call passes its FIXED args (0..nfixed-1, declared params) followed by N trailing VARIADIC
## args that have NO declared param type and are classed by their OWN expression type. The `vac_*`
## wrappers below unify the two: for a fixed arg (`k < nfixed`) they defer to the declared-param `abi_c_*`
## classing; for a variadic arg (`k >= nfixed`) they class by the arg EXPRESSION — a scalar only (an
## f64/f32 expr → one SSE eightbyte, else one INTEGER eightbyte; never MEMORY / aggregate). A non-variadic
## `@abi(c)` call passes `nfixed == nvals`, so every wrapper defers to the original `abi_c_*` and the
## emitted GAS is unchanged (byte-identical). `src/`+`lib/` declare no `@abi(c)` fn → fixpoint-neutral.

## The number of FIXED (declared, non-`...`-rest) value params of the `@abi(c)` callee at `cidx` — the
## declared param count minus 1 when the last param is a bare `...` C-variadic rest.
abi_c_fixed_count := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, cidx : i64) -> usize {
  if cidx < 0 { return 0 }
  d : Decl = deref(lower_ctx::decl_at(Decl, rt::vec_get(deref(decls), usize(cidx))))
  mut pp := d.params_head
  mut k := 0
  mut last : Option(ptr(mut Param)) = Option.None
  loop { match pp { Some(ppq) => { last = pp; k = k + 1; pp = deref(param_p(ppq)).next }; None => { break } } }
  match last {
    Some(lq) => {
      lp := deref(param_p(lq))
      if type_is_variadic_rest(src, lp.ts, lp.tl) { return usize(k - 1) }
    }
    None => {}
  }
  usize(k)
}

## Is the `@abi(c)` callee at `cidx` a §7.3 C-variadic (last param a bare `...` rest)? Gated on `@abi(c)`
## (the same `...` under NO `@abi(c)` is the §7.1 comptime tuple, handled by the call-site expander).
callee_is_c_variadic := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, cidx : i64) -> bool {
  if cidx < 0 { return false }
  if callee_decl_is_abi_c(decls, src, cidx) == false { return false }
  d : Decl = deref(lower_ctx::decl_at(Decl, rt::vec_get(deref(decls), usize(cidx))))
  decl_is_variadic(d, src, a)
}

## Is variadic arg `k`'s EXPRESSION a float (SSE) value? A C-variadic trailing arg has no declared param
## type, so it is classed by its own expression (`is_float_expr`): an f64/f32 value rides an XMM register,
## an integer/pointer value an integer register.
vac_arg_is_float := fn(cx : ptr(LCtx), args_head : Option(ptr(mut Arg)), a : rt::Arena, k : usize) -> bool {
  e := arg_expr_at(args_head, k, a)
  if is_float_expr(e, cx) { return true }
  ## A float of a shape `is_float_expr` does not read would go to an integer register.
  ir::float_as_int_refuse(e, cx.src)
  false
}

## Variadic-aware INTEGER-register eightbyte count of arg `k`: a fixed arg defers to `abi_c_arg_int_words`;
## a variadic arg is a scalar (float → 0 int words, else → 1).
vac_int_words := fn(cx : ptr(LCtx), args_head : Option(ptr(mut Arg)), a : rt::Arena, cidx : i64, nfixed : usize, k : usize) -> usize {
  if k >= nfixed {
    if vac_arg_is_float(cx, args_head, a, k) { return 0 }
    return 1
  }
  abi_c_arg_int_words(cx.decls, cx.src, a, cidx, k)
}

## Variadic-aware SSE-register eightbyte count of arg `k` (the dual of `vac_int_words`): a variadic float
## arg → 1 SSE word, else 0.
vac_sse_words := fn(cx : ptr(LCtx), args_head : Option(ptr(mut Arg)), a : rt::Arena, cidx : i64, nfixed : usize, k : usize) -> usize {
  if k >= nfixed {
    if vac_arg_is_float(cx, args_head, a, k) { return 1 }
    return 0
  }
  abi_c_arg_sse_words(cx.decls, cx.src, a, cidx, k)
}

## Variadic-aware TOTAL word count of arg `k` (a variadic scalar arg → 1).
vac_param_words := fn(cx : ptr(LCtx), args_head : Option(ptr(mut Arg)), a : rt::Arena, cidx : i64, nfixed : usize, k : usize) -> usize {
  if k >= nfixed { return 1 }
  abi_c_param_words(cx.decls, cx.src, a, cidx, k)
}

## Variadic-aware MEMORY-class test (a variadic scalar arg is never MEMORY).
vac_is_mem := fn(cx : ptr(LCtx), args_head : Option(ptr(mut Arg)), a : rt::Arena, cidx : i64, nfixed : usize, k : usize) -> bool {
  if k >= nfixed { return false }
  abi_c_param_is_mem(cx.decls, cx.src, a, cidx, k)
}

## Variadic-aware AGGREGATE test (a variadic scalar arg is never an aggregate — anchored by VALUE).
vac_is_agg := fn(cx : ptr(LCtx), args_head : Option(ptr(mut Arg)), a : rt::Arena, cidx : i64, nfixed : usize, k : usize) -> bool {
  if k >= nfixed { return false }
  abi_c_param_is_agg(cx.decls, cx.src, cidx, k)
}

## Variadic-aware float-scalar test for the register pop-and-route loop: a variadic arg keys on its
## expression, a fixed arg on its declared param type.
vac_is_float := fn(cx : ptr(LCtx), args_head : Option(ptr(mut Arg)), a : rt::Arena, cidx : i64, nfixed : usize, k : usize) -> bool {
  if k >= nfixed { return vac_arg_is_float(cx, args_head, a, k) }
  abi_c_param_is_float(cx.decls, cx.src, a, cidx, k)
}

## The SysV placement of one `@abi(c)` argument (increment 3c — register-overflow scalar stack spill):
## either in registers (`on_stack` false, its INTEGER base `ibase` = %rdi.. index, its SSE base `sbase`
## = %xmm.. index) or on the stack (`on_stack` true, at stack-argument-area word `swoff`). A MEMORY
## struct (> 16 bytes) is always on the stack; a register-class arg (scalar / ≤16B aggregate) goes to
## registers when ALL its eightbytes fit the remaining int/SSE registers, else the WHOLE arg spills.
ACDisp := struct { on_stack : bool, ibase : usize, sbase : usize, swoff : usize }

## Simulate the SysV register allocation of args 0..`j` (source order, INDEPENDENT int/SSE counters
## seeded past the hidden sret pointer via `sret_shift`) and RETURN arg `j`'s placement. A greedy
## per-arg allocation: an arg whose eightbytes don't all fit the remaining registers spills onto the
## stack at the running area cursor (in argument order — arg7 lowest); a MEMORY struct always spills.
## O(j) per call, only on the `@abi(c)` path (src/ declares none → fixpoint-neutral). This declared-param
## form is used by the RECEIVING side (`emit_fn` prologue, which has no `LCtx`); the CALLING side uses the
## variadic-aware `vac_arg_disp` below (a strict generalization that adds trailing-arg-by-expression classing).
pub abi_c_arg_disp := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, cidx : i64, j : usize, sret_shift : usize) -> ACDisp {
  mut iu := sret_shift
  mut su : usize = 0
  mut sc : usize = 0
  mut k : usize = 0
  mut res := ACDisp(on_stack = false, ibase = 0, sbase = 0, swoff = 0)
  while k <= j {
    if abi_c_param_is_mem(decls, src, a, cidx, k) {
      if k == j { res = ACDisp(on_stack = true, ibase = 0, sbase = 0, swoff = sc) }
      sc = sc + abi_c_param_words(decls, src, a, cidx, k)
    } else {
      iw := abi_c_arg_int_words(decls, src, a, cidx, k)
      sw := abi_c_arg_sse_words(decls, src, a, cidx, k)
      if iu + iw <= 6 and su + sw <= 8 {
        if k == j { res = ACDisp(on_stack = false, ibase = iu, sbase = su, swoff = 0) }
        iu = iu + iw
        su = su + sw
      } else {
        if k == j { res = ACDisp(on_stack = true, ibase = 0, sbase = 0, swoff = sc) }
        sc = sc + abi_c_param_words(decls, src, a, cidx, k)
      }
    }
    k += 1
  }
  res
}

## The TOTAL stack-argument-area word count for an `@abi(c)` call of `nvals` args (the sum of every
## MEMORY struct's and every register-overflow arg's word count). Declared-param form (receiving side).
abi_c_stack_words := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, cidx : i64, nvals : usize, sret_shift : usize) -> usize {
  mut iu := sret_shift
  mut su : usize = 0
  mut sc : usize = 0
  mut k : usize = 0
  while k < nvals {
    if abi_c_param_is_mem(decls, src, a, cidx, k) {
      sc = sc + abi_c_param_words(decls, src, a, cidx, k)
    } else {
      iw := abi_c_arg_int_words(decls, src, a, cidx, k)
      sw := abi_c_arg_sse_words(decls, src, a, cidx, k)
      if iu + iw <= 6 and su + sw <= 8 {
        iu = iu + iw
        su = su + sw
      } else {
        sc = sc + abi_c_param_words(decls, src, a, cidx, k)
      }
    }
    k += 1
  }
  sc
}

## VARIADIC-AWARE placement simulation for the CALLING side (spec 50 §7.3): the dual of `abi_c_arg_disp`
## that classes the trailing VARIADIC args (`k >= nfixed`) by their own EXPRESSION (`args_head`), via the
## `vac_*` wrappers. For a non-variadic call (`nfixed == nvals`) every wrapper defers to the declared-param
## classing → identical placement. Needs `cx` (for `is_float_expr` on a variadic arg).
vac_arg_disp := fn(cx : ptr(LCtx), args_head : Option(ptr(mut Arg)), cidx : i64, j : usize, sret_shift : usize, nfixed : usize) -> ACDisp {
  a := arena_of(cx)
  mut iu := sret_shift
  mut su : usize = 0
  mut sc : usize = 0
  mut k : usize = 0
  mut res := ACDisp(on_stack = false, ibase = 0, sbase = 0, swoff = 0)
  while k <= j {
    if vac_is_mem(cx, args_head, a, cidx, nfixed, k) {
      if k == j { res = ACDisp(on_stack = true, ibase = 0, sbase = 0, swoff = sc) }
      sc = sc + vac_param_words(cx, args_head, a, cidx, nfixed, k)
    } else {
      iw := vac_int_words(cx, args_head, a, cidx, nfixed, k)
      sw := vac_sse_words(cx, args_head, a, cidx, nfixed, k)
      if iu + iw <= 6 and su + sw <= 8 {
        if k == j { res = ACDisp(on_stack = false, ibase = iu, sbase = su, swoff = 0) }
        iu = iu + iw
        su = su + sw
      } else {
        if k == j { res = ACDisp(on_stack = true, ibase = 0, sbase = 0, swoff = sc) }
        sc = sc + vac_param_words(cx, args_head, a, cidx, nfixed, k)
      }
    }
    k += 1
  }
  res
}

## Variadic-aware TOTAL stack-argument-area word count (the calling-side dual of `abi_c_stack_words`).
vac_stack_words := fn(cx : ptr(LCtx), args_head : Option(ptr(mut Arg)), cidx : i64, nvals : usize, sret_shift : usize, nfixed : usize) -> usize {
  a := arena_of(cx)
  mut iu := sret_shift
  mut su : usize = 0
  mut sc : usize = 0
  mut k : usize = 0
  while k < nvals {
    if vac_is_mem(cx, args_head, a, cidx, nfixed, k) {
      sc = sc + vac_param_words(cx, args_head, a, cidx, nfixed, k)
    } else {
      iw := vac_int_words(cx, args_head, a, cidx, nfixed, k)
      sw := vac_sse_words(cx, args_head, a, cidx, nfixed, k)
      if iu + iw <= 6 and su + sw <= 8 {
        iu = iu + iw
        su = su + sw
      } else {
        sc = sc + vac_param_words(cx, args_head, a, cidx, nfixed, k)
      }
    }
    k += 1
  }
  sc
}

## The number of XMM (SSE) registers actually used to pass `nvals` args of the `@abi(c)` call — the SysV
## variadic requirement is that `%al` hold this count (0..8) before a `call` to a variadic function.
## Mirrors `vac_arg_disp`'s greedy register simulation, summing the SSE register words placed.
vac_xmm_count := fn(cx : ptr(LCtx), args_head : Option(ptr(mut Arg)), cidx : i64, nvals : usize, sret_shift : usize, nfixed : usize) -> usize {
  a := arena_of(cx)
  mut iu := sret_shift
  mut su : usize = 0
  mut k : usize = 0
  while k < nvals {
    if vac_is_mem(cx, args_head, a, cidx, nfixed, k) == false {
      iw := vac_int_words(cx, args_head, a, cidx, nfixed, k)
      sw := vac_sse_words(cx, args_head, a, cidx, nfixed, k)
      if iu + iw <= 6 and su + sw <= 8 {
        iu = iu + iw
        su = su + sw
      }
    }
    k += 1
  }
  su
}

## Lay an `@abi(c)` call's `nvals` value args into the SysV C ABI locations (spec 150 §FN-9) and RETURN
## the number of stack-argument-area words to reclaim after the `call` (0 for a register-only call).
## Register args reuse the two-phase `emit_arg` staging: (1) PUSH each register-class arg's single anchor
## word in source order (a scalar's VALUE / an f64's IEEE bits / a ≤16-byte aggregate's word-0 ADDRESS),
## (2) POP in REVERSE and route each by its SysV class with INDEPENDENT integer (%rdi..) and SSE (%xmm0..)
## counters. NEW in increment 3a:
##  • a MEMORY-class struct arg (> 16 bytes) is passed BY VALUE ON THE STACK — the caller reserves a
##    16-aligned stack argument area (`subq`), copies the struct's words into its slot (arg 0 at 0(%rsp)),
##    and the MEMORY arg consumes NO register (skipped in the two-phase register loop). The area is even
##    (padded up), so with a 16-aligned %rsp on entry and the register staging push/pop-balanced, %rsp is
##    16-aligned at the `call`; the caller reclaims the area (this fn's return value).
##  • a MEMORY-class struct RETURN (> 16 bytes) is delivered via SRET — the destination local's word-0
##    ADDRESS rides the hidden %rdi (real integer args shift to %rsi..), the C callee writes the struct
##    straight into the destination + returns the pointer in %rax. `cx.sret_call` carries the dest base.
## A 16-byte all-integer struct delivers p.x → %rdi, p.y → %rsi; an all-float `D{f64,f64}` → %xmm0,%xmm1;
## a mixed `M{i64,f64}` → i64/%rdi + f64/%xmm0. Fixpoint-neutral (gated on `callee_is_abi_c`; `src/`
## declares no `@abi(c)` fn). Still fails loud on register-overflow scalar spill (> 6 int / > 8 sse).
pub emit_abi_c_call_args := fn(args_head : Option(ptr(mut Arg)), nvals : usize, cidx : i64, in out sb : strbuf::StrBuf, cx : ptr(LCtx), in out nl : usize) -> usize {
  a := arena_of(cx)
  aggsave := cx.agg_next
  ## SRET: an @abi(c) MEMORY-struct return rides a hidden %rdi result pointer (shift the real int args to
  ## %rsi..). `sc` = the destination slot base, published on `cx.sret_call` by the `q := f(…)` binding.
  sc := cx.sret_call
  cx.sret_call = -1
  retmem := callee_abi_c_ret_mem(cx.decls, cx.src, a, cidx)
  sret_shift := if retmem { 1 } else { 0 }
  if retmem and sc < 0 { panic("selfhost: @abi(c) MEMORY-struct return (sret) needs a destination local binding (q := f(…))") }
  ## C-VARIADIC (spec 50 §7.3): a callee whose LAST param is a bare `...` rest under `@abi(c)`. Its FIXED
  ## params are 0..nfixed-1; the trailing args (nfixed..nvals-1) have no declared param type and are classed
  ## by their own expression (`vac_*`). A non-variadic callee has `nfixed == nvals`, so every `vac_*` defers
  ## to the declared-param `abi_c_*` classing → the register/stack placement + emitted GAS is unchanged.
  cv := callee_is_c_variadic(cx.decls, cx.src, a, cidx)
  nfixed := if cv { abi_c_fixed_count(cx.decls, cx.src, a, cidx) } else { nvals }
  ## STACK ARGUMENT AREA — every MEMORY struct AND every register-overflow arg rides the stack (word
  ## count from `abi_c_stack_words`). Reserve `area` words (rounded UP to an EVEN count so %rsp stays
  ## 16-byte aligned at the `call`); the args sit at 0(%rsp).. and a pad word (if any) rides ABOVE them.
  sw_total := vac_stack_words(cx, args_head, cidx, nvals, sret_shift, nfixed)
  area := if sw_total % 2 != 0 { sw_total + 1 } else { sw_total }
  if area != 0 {
    push_str(sb, "  subq $")
    push_int(sb, i64(area * 8))
    push_str(sb, ", %rsp\n")
  }
  ## copy each STACK arg into its area slot (source order; SysV places arg7 at the lowest address, so
  ## slot `swoff`). `emit_arg` pushes the arg's anchor (transient, one word); pop it (restoring %rsp to
  ## the area top), then store. An AGGREGATE (MEMORY struct / overflow enum·str·struct) pushes its
  ## word-0 ADDRESS → copy word `ce` from `ce*8(%rax)` (up-growing) to `(swoff+ce)*8(%rsp)`; an
  ## overflow SCALAR (integer value / f64 bits) pushes the value itself → store the one word directly.
  mut mk : usize = 0
  while mk < nvals {
    dm := vac_arg_disp(cx, args_head, cidx, mk, sret_shift, nfixed)
    if dm.on_stack {
      emit_arg(arg_expr_at(args_head, mk, a), sb, cx, a, nl, str_arg_tmp_off(args_head, 0 - 1, 0 - 1, 0 - 1, mk, cx, a))
      push_str(sb, "  popq %rax\n")
      if vac_is_agg(cx, args_head, a, cidx, nfixed, mk) {
        ts := abi_c_param_tyspan(cx.decls, cx.src, cidx, mk)
        if abi_c_is_u8_pair(cx.decls, cx.src, ts.s, ts.n) {
          push_str(sb, "  movzbq 0(%rax), %r10\n  movzbq 1(%rax), %r11\n  shlq $8, %r11\n  orq %r11, %r10\n  movq %r10, ")
          push_int(sb, i64(dm.swoff * 8))
          push_str(sb, "(%rsp)\n")
          mk += 1
          continue
        }
        w := vac_param_words(cx, args_head, a, cidx, nfixed, mk)
        mut ce : usize = 0
        while ce < w {
          push_str(sb, "  movq ")
          push_int(sb, i64(ce * 8))
          push_str(sb, "(%rax), %r10\n  movq %r10, ")
          push_int(sb, i64((dm.swoff + ce) * 8))
          push_str(sb, "(%rsp)\n")
          ce += 1
        }
      } else {
        push_str(sb, "  movq %rax, ")
        push_int(sb, i64(dm.swoff * 8))
        push_str(sb, "(%rsp)\n")
      }
    }
    mk += 1
  }
  ## REGISTER ARGS — PHASE 1: push each register-placed arg's anchor in source order, SKIPPING the
  ## stack args (already copied above). `emit_arg` leaves a scalar's value / an f64's bits / a ≤16-byte
  ## aggregate's word-0 address on the stack (arg 0 deepest).
  mut k : usize = 0
  while k < nvals {
    if vac_arg_disp(cx, args_head, cidx, k, sret_shift, nfixed).on_stack == false {
      emit_arg(arg_expr_at(args_head, k, a), sb, cx, a, nl, str_arg_tmp_off(args_head, 0 - 1, 0 - 1, 0 - 1, k, cx, a))
    }
    k += 1
  }
  ## PHASE 2 — pop the register args in REVERSE push order (top = highest-index register arg); route each
  ## by its SysV class into its integer register (`ibase` already shifted past the sret ptr) or %xmm.
  mut j := nvals
  while j != 0 {
    j = j - 1
    dj := vac_arg_disp(cx, args_head, cidx, j, sret_shift, nfixed)
    if dj.on_stack == false {
      ibase := dj.ibase
      sbase := dj.sbase
      if vac_is_agg(cx, args_head, a, cidx, nfixed, j) {
        ## a ≤16-byte aggregate: the anchor is the word-0 ADDRESS — pop it into %rax and LOAD each eightbyte
        ## (`ei*8(%rax)`) by value into the next integer OR %xmm register for its class (independent counters).
        ts := abi_c_param_tyspan(cx.decls, cx.src, cidx, j)
        w := abi_c_param_words(cx.decls, cx.src, a, cidx, j)
        push_str(sb, "  popq %rax\n")
        if abi_c_is_u8_pair(cx.decls, cx.src, ts.s, ts.n) {
          push_str(sb, "  movzbq 0(%rax), %r10\n  movzbq 1(%rax), %r11\n  shlq $8, %r11\n  orq %r11, %r10\n  movq %r10, ")
          emit_argreg(sb, ibase)
          push_str(sb, "\n")
          continue
        }
        mut ic : usize = 0
        mut scnt : usize = 0
        mut ei : usize = 0
        while ei < w {
          push_str(sb, "  movq ")
          push_int(sb, i64(ei * 8))
          push_str(sb, "(%rax), ")
          if abi_c_eightbyte_is_sse(cx.decls, cx.src, a, deref(lower_ctx::decl_get(cx.decls, usize(cidx))), ts.s, ts.n, ei) {
            emit_xmmreg(sb, sbase + scnt)
            scnt += 1
          } else {
            emit_argreg(sb, ibase + ic)
            ic += 1
          }
          push_str(sb, "\n")
          ei += 1
        }
      } else if vac_is_float(cx, args_head, a, cidx, nfixed, j) {
        ## float scalar: the anchor is the f64 bits — pop into %rax then move into its %xmm register.
        push_str(sb, "  popq %rax\n  movq %rax, ")
        emit_xmmreg(sb, sbase)
        push_str(sb, "\n")
      } else {
        ## integer scalar: the anchor IS the value — pop straight into its integer register.
        push_str(sb, "  popq ")
        emit_argreg(sb, ibase)
        push_str(sb, "\n")
      }
    }
  }
  ## SRET: load the destination local's word-0 ADDRESS into %rdi (the hidden result pointer). The C callee
  ## writes the whole struct through it (up-growing: field k at k*8(%rdi)) straight into the dest slots.
  if retmem {
    push_str(sb, "  leaq -")
    push_int(sb, i64((sc + 1) * 8))
    push_str(sb, "(%rbp), %rdi\n")
  }
  ## C-VARIADIC (spec 50 §7.3): SysV requires `%al` = the number of vector (XMM) registers used to pass
  ## arguments (0..8) before a `call` to a variadic function — a variadic prologue only spills its XMM
  ## registers when `%al` > 0. Emitted LAST (nothing below touches %rax before the caller's `call`); ONLY
  ## for a C-variadic callee (a fixed `@abi(c)` call omits it → byte-identical to increment 3c).
  if cv {
    push_str(sb, "  movb $")
    push_int(sb, i64(vac_xmm_count(cx, args_head, cidx, nvals, sret_shift, nfixed)))
    push_str(sb, ", %al\n")
  }
  cx.agg_next = aggsave
  area
}

## Normalize an `@abi(c)` STRUCT return (≤ 16 bytes) left in the SysV classed RESULT registers into the
## compiler's %rax:%rdx… retreg convention (word k → `emit_retreg(k)`), so the shared struct-return
## STORE loop (`struct_ret_call` in the `Stmt::Assign` emit) reads it. SysV delivers the INTEGER
## eightbytes in %rax/%rdx (class order) and the SSE eightbytes in %xmm0/%xmm1; eightbyte `ei` must land
## in `emit_retreg(ei)`. INTEGER moves are emitted FIRST (word order) then the SSE moves, so a
## leading-SSE struct's integer eightbyte (in %rax) is relocated to its target BEFORE %xmm0 overwrites
## %rax. An ALL-INTEGER struct (e.g. `Pt{i64,i64}`) emits only no-op self-moves (%rax→%rax, %rdx→%rdx) →
## byte-identical to reading the result directly. A scalar / void / non-struct return is a no-op; a
## struct > 16 bytes (sret / hidden pointer) fails loud (deferred). Gated (only an `@abi(c)` callee).
pub emit_abi_c_ret_agg := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, cidx : i64, in out sb : strbuf::StrBuf) {
  if cidx < 0 { return }
  d : Decl = deref(lower_ctx::decl_at(Decl, rt::vec_get(deref(decls), usize(cidx))))
  if d.ret_tl == 0 { return }
  di := struct_decl_of(decls, src, d.ret_ts, d.ret_tl)
  if di < 0 { return }
  nw := struct_words(decls, src, d.ret_ts, d.ret_tl, a)
  ## > 16 bytes (MEMORY): delivered via SRET — the C callee already wrote the whole struct into the
  ## destination local through the hidden %rdi pointer (see `emit_abi_c_call_args`), so there are NO
  ## result registers to normalize. No-op (the `q := f(…)` binding read-back reads the slots directly).
  if nw > 2 { return }
  ## INTEGER eightbytes: the k-th integer eightbyte arrives in result int reg k (retreg 0 = %rax,
  ## 1 = %rdx); relocate it to retreg(ei). A self-move (int reg already at its word slot) is skipped.
  mut ic : usize = 0
  mut ei : usize = 0
  while ei < nw {
    if abi_c_eightbyte_is_sse(decls, src, a, d, d.ret_ts, d.ret_tl, ei) == false {
      if ic != ei {
        push_str(sb, "  movq ")
        emit_retreg(sb, ic)
        push_str(sb, ", ")
        emit_retreg(sb, ei)
        push_str(sb, "\n")
      }
      ic += 1
    }
    ei += 1
  }
  ## SSE eightbytes: the k-th SSE eightbyte arrives in %xmm k; move it into retreg(ei).
  mut sc := 0
  mut ej : usize = 0
  while ej < nw {
    if abi_c_eightbyte_is_sse(decls, src, a, d, d.ret_ts, d.ret_tl, ej) {
      push_str(sb, "  movq ")
      emit_xmmreg(sb, sc)
      push_str(sb, ", ")
      emit_retreg(sb, ej)
      push_str(sb, "\n")
      sc += 1
    }
    ej += 1
  }
}

## RECEIVING side (increment 3b): the INVERSE of `emit_abi_c_ret_agg`. An `@abi(c)` Alatyr fn
## DEFINITION returning a ≤16-byte struct has its trailing/early returns delivered by the shared
## struct-return path into the compiler's %rax:%rdx… retreg convention (word k → `emit_retreg(k)`).
## Before the `ret`, normalize those into the SysV classed RESULT registers so a C CALLER reads them:
## the INTEGER eightbytes ride %rax/%rdx (class order) and the SSE eightbytes ride %xmm0/%xmm1;
## eightbyte `ei` currently sits in `emit_retreg(ei)`. SSE moves are emitted FIRST (reading the raw
## retregs) so a leading-SSE struct's INTEGER eightbyte is relocated into %rax AFTER its SSE sibling
## has been read out of %rax (the dual of `emit_abi_c_ret_agg`'s int-first ordering). An ALL-INTEGER
## struct (`Pt{i64,i64}`) emits only no-op self-moves → byte-identical to the plain retreg delivery.
## `ret_ts`/`ret_tl` = the EFFECTIVE return type span. A >16-byte struct (sret) fails loud upstream in
## `emit_fn`, so this only sees ≤ 2 eightbytes. Gated on `fn_def_is_abi_c`; `src/`+`lib/` declare no
## `@abi(c)` fn → this never fires on the self-build → the TOOL-1 fixpoint stays byte-identical.
pub emit_abi_c_ret_agg_def := fn(decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena, d : Decl, ret_ts : usize, ret_tl : usize, in out sb : strbuf::StrBuf) {
  di := struct_decl_of(decls, src, ret_ts, ret_tl)
  if di < 0 { return }
  nw := struct_words(decls, src, ret_ts, ret_tl, a)
  if nw > 2 { return }
  ## SSE eightbytes FIRST: eightbyte `ei` sits in retreg(ei) → move it into %xmm(sc) (class order).
  mut sc := 0
  mut ei : usize = 0
  while ei < nw {
    if abi_c_eightbyte_is_sse(decls, src, a, d, ret_ts, ret_tl, ei) {
      push_str(sb, "  movq ")
      emit_retreg(sb, ei)
      push_str(sb, ", ")
      emit_xmmreg(sb, sc)
      push_str(sb, "\n")
      sc += 1
    }
    ei += 1
  }
  ## INTEGER eightbytes: the ic-th integer eightbyte (in retreg(ej)) rides SysV int result reg ic
  ## (retreg 0 = %rax, 1 = %rdx). A self-move (already at its slot) is skipped.
  mut ic : usize = 0
  mut ej : usize = 0
  while ej < nw {
    if abi_c_eightbyte_is_sse(decls, src, a, d, ret_ts, ret_tl, ej) == false {
      if ic != ej {
        push_str(sb, "  movq ")
        emit_retreg(sb, ej)
        push_str(sb, ", ")
        emit_retreg(sb, ic)
        push_str(sb, "\n")
      }
      ic += 1
    }
    ej += 1
  }
}

## %rax, a scalar of the type `[s, s + n)` from the other side of an `@abi(c)` boundary, in this compiler's form:
## C leaves the bits above a narrow integer or a `bool` undefined (ABI appendix §4.1), and the code after it
## reads the whole word.
pub emit_abi_c_canon := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, in out sb : strbuf::StrBuf) {
  if n == 0 { return }
  t : ir::VTy = sema::sema_vty_name(src, s, n, decls)
  signed := ir::sgn_eq(t.sg, ir::Sgn.SgS)
  c : ir::VCls = t.cls
  match c {
    VcBool => { emit_int_narrow_reg(sb, "u8") }
    VcInt => {
      if t.bytes == 1 { emit_int_narrow_reg(sb, if signed { "i8" } else { "u8" }) }
      else if t.bytes == 2 { emit_int_narrow_reg(sb, if signed { "i16" } else { "u16" }) }
      else if t.bytes == 4 { emit_int_narrow_reg(sb, if signed { "i32" } else { "u32" }) }
    }
    VcAbsent | VcUnknown | VcLit | VcPtr | VcFloat | VcAgg => {}
  }
}
