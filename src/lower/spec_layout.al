## selfhost::lower::spec_layout — the size and alignment Types §6 gives a type, by its text (#1992).
##
## The legacy fold of `size(T)` and `align(T)` (`lower::size_fold_bytes`) lays some types out in whole words
## where Types §6 lays them out in bytes: `union { a(u8), b(u8) }` is one byte, and the fold says 8. The shared
## IR must not carry such an answer to a backend that refused the program before, so it asks here whether the
## fold is right. This calculator lays nothing out and no emitter places a byte by it: it answers what the
## spec says, or `None` for a type it does not read in full (a layout attribute, a pinned variant, a computed or
## zero array length, an array anywhere below a generic declaration, a niche other than a pointer's).
##
## MOD-12: a DESCENDANT of `lower` (Modules §3), as `lower::decl_index` is.
fld_p := ast::fld_p
(Decl, FieldDecl) := ast
(TypeKw, array_len_exact, base_type_name, brand_underlying, enum_decl_of, param_pos, plain_type_kw, round_up_to, struct_decl_of, targ_arr_elem, targ_named_shape, targ_trim, targ_unalias, typearg_at, variant_is_pinned, field_offset_attr, field_align_attr, field_endian_attr) := lower_layout

## The bytes and the alignment of a type, and the niche it gives an enclosing enum (Types §6.2).
pub SpecBytes := struct { size : usize, align : usize, niche : SpecNiche }
## `SnPtr`: a pointer's null. `SnOpen`: one this file does not fold (`bool`, an enum with spare tags).
pub SpecNiche := enum { SnNone, SnPtr, SnOpen }
## A generic declaration and the instance text `[s, s+n)` its parameters are read from; `up` is what the
## names in that text mean. Without `params` it only says that a generic declaration encloses the text: a
## declaration without parameters, an alias and a brand keep that, and their names mean themselves.
SpecEnv := struct { di : usize, s : usize, n : usize, params : bool, up : Option(ptr(SpecEnv)) }
## What every step needs.
SpecCx := struct { decls : ptr(rt::Vec), src : ptr(u8), a : rt::Arena }

SPEC_DEPTH : usize = 32

## Types §6 for the type text `[s, s+n)`, whose names are read in the module that spells them.
pub spec_bytes := fn(decls : ptr(rt::Vec), src : ptr(u8), s : usize, n : usize, a : rt::Arena) -> Option(SpecBytes) {
  c := SpecCx(decls = decls, src = src, a = a)
  sl_type(ptr(c), s, n, Option(ptr(SpecEnv)).None, 0)
}

sl_some := fn(size : usize, align : usize, niche : SpecNiche) -> Option(SpecBytes) {
  Option(SpecBytes).Some(SpecBytes(size = size, align = align, niche = niche))
}
sl_type := fn(cp : ptr(SpecCx), s0 : usize, n0 : usize, env : Option(ptr(SpecEnv)), depth : usize) -> Option(SpecBytes) {
  none := Option(SpecBytes).None
  c : SpecCx = deref(cp)
  src := c.src
  t := targ_trim(src, s0, n0)
  if t.n == 0 or depth > SPEC_DEPTH { return none }
  open := str_at((src + t.s), 1)
  last := str_at((src + t.s + t.n - 1), 1)
  if open == "(" {
    if last != ")" { return none }
    ## `(T)` is no tuple; `()` is the unit tuple.
    if typearg_at(src, t.s, 0, 0).n != 0 and typearg_at(src, t.s, 0, 1).n == 0 { return none }
    return sl_tuple(cp, t.s, 0, env, depth)
  }
  if open == "[" {
    if last != "]" { return none }
    if lower_layout::is_view_type(src, t.s, t.n) { return sl_some(16, 8, SpecNiche.SnNone) }
    cnt : usize = array_len_exact(src, t.s, t.n)?
    ## The fold stops the compiler at a zero length, and at an array anywhere below a generic declaration.
    if cnt == 0 { return none }
    match env { Some(ep) => { return none }; None => {} }
    es := targ_arr_elem(src, t.s, t.n)
    e : SpecBytes = sl_type(cp, es.s, es.n, env, depth + 1)?
    if e.size > 1048576 or cnt > 1099511627776 { return none }
    return sl_some(cnt * round_up_to(e.size, e.align), e.align, SpecNiche.SnNone)
  }
  if not targ_named_shape(src, t.s, t.n) { return none }
  match env {
    Some(ep) => {
      en : SpecEnv = deref(ep)
      mut pos : i64 = -1
      if en.params { pos = sl_param(cp, en.di, t.s, t.n) }
      if pos >= 0 {
        b := base_type_name(src, en.s, en.n)
        ta := typearg_at(src, b.s, b.n, usize(pos))
        return sl_type(cp, ta.s, ta.n, en.up, depth + 1)
      }
    }
    None => {}
  }
  sw := scalar_width::subword_bytes(src, t.s, t.n)
  nm := str_at((src + t.s), t.n)
  if nm == "bool" { return sl_some(1, 1, SpecNiche.SnOpen) }
  if sw != 0 { return sl_some(sw, sw, SpecNiche.SnNone) }
  if nm == "u64" or nm == "i64" or nm == "usize" or nm == "isize" or nm == "bits64" or nm == "f64" { return sl_some(8, 8, SpecNiche.SnNone) }
  if nm == "str" { return sl_some(16, 8, SpecNiche.SnNone) }
  hd := base_type_name(src, t.s, t.n)
  if str_at((src + hd.s), hd.n) == "ptr" { return sl_some(8, 8, SpecNiche.SnPtr) }
  sl_named(cp, t.s, t.n, env, depth)
}
## The position of the type parameter `[s, s+n)` of declaration `di`, or -1. The parser keeps no parameter
## list for `Name(T) := struct { … }`, so the one name such a head has is read from the text.
sl_param := fn(cp : ptr(SpecCx), di : usize, s : usize, n : usize) -> i64 {
  c : SpecCx = deref(cp)
  pos := param_pos(c.decls, di, c.src, s, n, c.a)
  if pos >= 0 { return pos }
  d : Decl = deref(lower_ctx::decl_get(c.decls, di))
  one := typearg_at(c.src, d.name_start, d.name_len, 0)
  if one.n != 0 and str_at((c.src + one.s), one.n) == str_at((c.src + s), n) { return 0 }
  -1
}
## A name no builtin has: an alias, a brand, or a declared struct, enum or union.
sl_named := fn(cp : ptr(SpecCx), s : usize, n : usize, env : Option(ptr(SpecEnv)), depth : usize) -> Option(SpecBytes) {
  none := Option(SpecBytes).None
  c : SpecCx = deref(cp)
  held := SpecEnv(di = 0, s = s, n = n, params = false, up = Option(ptr(SpecEnv)).None)
  mut inner := Option(ptr(SpecEnv)).None
  match env { Some(ep) => { inner = Option(ptr(SpecEnv)).Some(ptr(held)) }; None => {} }
  ua := targ_unalias(c.decls, c.src, s, n)
  if ua.s != s or ua.n != n { return sl_type(cp, ua.s, ua.n, inner, depth + 1) }
  bu := brand_underlying(c.decls, c.src, s, n)
  if bu.n != 0 { return sl_type(cp, bu.s, bu.n, inner, depth + 1) }
  hd := base_type_name(c.src, s, n)
  si := struct_decl_of(c.decls, c.src, hd.s, hd.n)
  ei := enum_decl_of(c.decls, c.src, hd.s, hd.n)
  if si >= 0 and ei >= 0 or si < 0 and ei < 0 { return none }
  mut di : usize = 0
  if si >= 0 { di = usize(si) } else { di = usize(ei) }
  d : Decl = deref(lower_ctx::decl_get(c.decls, di))
  kw : TypeKw = plain_type_kw(c.src, d.name_start, d.name_len)?
  ne := SpecEnv(di = di, s = s, n = n, params = true, up = env)
  if d.is_generic { inner = Option(ptr(SpecEnv)).Some(ptr(ne)) }
  match kw {
    TkStruct => { if si < 0 { return none } ; sl_struct(cp, d.fields_head, inner, depth) }
    TkEnum => { if ei < 0 { return none } ; sl_enum(cp, d.fields_head, inner, depth) }
    TkUnion => { if ei < 0 { return none } ; sl_union(cp, d.fields_head, inner, depth) }
  }
}
## The components listed in the `( … )` after `[s, s+n)`: a tuple type (`n == 0`), or a variant's (Types §6.1).
sl_tuple := fn(cp : ptr(SpecCx), s : usize, n : usize, env : Option(ptr(SpecEnv)), depth : usize) -> Option(SpecBytes) {
  c : SpecCx = deref(cp)
  mut off : usize = 0
  mut al : usize = 1
  mut i : usize = 0
  loop {
    cs := typearg_at(c.src, s, n, i)
    if cs.n == 0 { break }
    e : SpecBytes = sl_type(cp, cs.s, cs.n, env, depth + 1)?
    off = round_up_to(off, e.align) + e.size
    if e.align > al { al = e.align }
    i = i + 1
  }
  sl_some(round_up_to(off, al), al, SpecNiche.SnNone)
}
sl_struct := fn(cp : ptr(SpecCx), head : Option(ptr(mut FieldDecl)), env : Option(ptr(SpecEnv)), depth : usize) -> Option(SpecBytes) {
  none := Option(SpecBytes).None
  c : SpecCx = deref(cp)
  mut off : usize = 0
  mut al : usize = 1
  mut f : Option(ptr(mut FieldDecl)) = head
  loop {
    match f {
      Some(fq) => {
        fd : FieldDecl = deref(fld_p(fq))
        if field_offset_attr(c.src, fd.ns) >= 0 or field_align_attr(c.src, fd.ns) >= 0 or field_endian_attr(c.src, fd.ns) >= 0 { return none }
        w := lower_layout::applied_type_span(c.src, fd.ts, fd.tl)
        e : SpecBytes = sl_type(cp, w.s, w.n, env, depth + 1)?
        off = round_up_to(off, e.align) + e.size
        if e.align > al { al = e.align }
        f = fd.next
      }
      None => { break }
    }
  }
  sl_some(round_up_to(off, al), al, SpecNiche.SnNone)
}
## The payload of variant or member `fd` (Types §6.2, §6.3): nothing, its one component, or their tuple.
sl_payload := fn(cp : ptr(SpecCx), fd : FieldDecl, env : Option(ptr(SpecEnv)), depth : usize) -> Option(SpecBytes) {
  c : SpecCx = deref(cp)
  if fd.arity == 0 { return sl_some(0, 1, SpecNiche.SnNone) }
  ## a component the source reader does not list would be left out of the sum
  if typearg_at(c.src, fd.ns, fd.nl, fd.arity - 1).n == 0 { return Option(SpecBytes).None }
  if fd.arity == 1 {
    cs := typearg_at(c.src, fd.ns, fd.nl, 0)
    return sl_type(cp, cs.s, cs.n, env, depth + 1)
  }
  sl_tuple(cp, fd.ns, fd.nl, env, depth)
}
sl_enum := fn(cp : ptr(SpecCx), head : Option(ptr(mut FieldDecl)), env : Option(ptr(SpecEnv)), depth : usize) -> Option(SpecBytes) {
  none := Option(SpecBytes).None
  c : SpecCx = deref(cp)
  mut count : usize = 0
  mut bare : usize = 0
  mut size : usize = 0
  mut al : usize = 1
  mut niche := SpecNiche.SnNone
  mut f : Option(ptr(mut FieldDecl)) = head
  loop {
    match f {
      Some(fq) => {
        fd : FieldDecl = deref(fld_p(fq))
        if variant_is_pinned(c.src, fd.ns, fd.nl) { return none }
        e : SpecBytes = sl_payload(cp, fd, env, depth)?
        count = count + 1
        if fd.arity == 0 { bare = bare + 1 } else { niche = e.niche }
        if e.size > size { size = e.size }
        if e.align > al { al = e.align }
        f = fd.next
      }
      None => { break }
    }
  }
  if count == 0 or count > 256 { return none }
  if count == 2 and bare == 1 {
    match niche {
      SnNone => {}
      ## the one variant without a payload is the pointer's null
      SnPtr => { return sl_some(8, 8, SpecNiche.SnOpen) }
      SnOpen => { return none }
    }
  }
  sl_some(round_up_to(round_up_to(1, al) + size, al), al, SpecNiche.SnOpen)
}
sl_union := fn(cp : ptr(SpecCx), head : Option(ptr(mut FieldDecl)), env : Option(ptr(SpecEnv)), depth : usize) -> Option(SpecBytes) {
  mut size : usize = 0
  mut al : usize = 1
  mut any := false
  mut f : Option(ptr(mut FieldDecl)) = head
  loop {
    match f {
      Some(fq) => {
        fd : FieldDecl = deref(fld_p(fq))
        e : SpecBytes = sl_payload(cp, fd, env, depth)?
        any = true
        if e.size > size { size = e.size }
        if e.align > al { al = e.align }
        f = fd.next
      }
      None => { break }
    }
  }
  if not any { return Option(SpecBytes).None }
  sl_some(round_up_to(size, al), al, SpecNiche.SnNone)
}
