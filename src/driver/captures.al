## selfhost::driver::captures — THE USES OF A CAPTURING CLOSURE, AND THE VALUES THEY PASS.
##
## The capture pass (`d_try_capture`) lifts `f := fn(n) { n + c }` into a function that takes `c` as a trailing
## parameter, so every call of `f` has to pass it. This module finds what the lambda captures and the uses of
## `f`, and decides what they pass.
##
## Both questions are about a NAME IN ITS SCOPE (Declarations §5, §6.1), so ONE walk (`CaptWalk`) answers both. It
## goes over every form an expression can stand in, keeping the names bound since it began: a block, a `match`
## arm, a `for` and a lambda bind names for themselves, and the outer name is visible again behind them. A use
## of `f` counts only where no such name hides it; a call the walk missed would reach the lifted function
## without its captures, and read whatever the register held.
##
## What a use passes is the value `c` had where `f` was built: a capture is a COPY placed in the environment
## there (Memory §6.4). The variable itself is that copy only while its name still means the same variable with
## the same value. Where it may not (`closure_copies`), a copy is bound right after `f := …` under a name of its own:
##
##   f := fn(n : u64) -> u64 { n + c }        f := …
##   c = 5                               →    __cap<N> := c
##   f(10)                                    c = 5
##                                            f(10, __cap<N>)
##
## A CHILD module under MOD-12: a name it does not import is `driver.al`'s own, through the ancestor chain.
(Arg, Arm, Bind, Decl, Expr, Param, Stmt) := ast
arg_p := ast::arg_p
arm_p := ast::arm_p
param_p := ast::param_p
stmt_p := ast::stmt_p
stmt_next := ast::stmt_next
(CSpan) := lower_ctx

## Append `x`, moving `v` to a block twice as large when it is full.
push_grow := fn(in out v : rt::Vec, na : ptr(mut rt::Arena), x : usize) {
  if rt::vec_len(v) >= v.cap {
    mut w := rt::vec_cap(deref(na), v.cap * 2 + 8)
    mut i : usize = 0
    while i < rt::vec_len(v) { rt::vec_push(w, rt::vec_get(v, i)); i = i + 1 }
    v.data = w.data
    v.cap = w.cap
  }
  rt::vec_push(v, x)
}
## A list of names: two words each, since a synthesized span fits no packing.
push_name := fn(in out v : rt::Vec, na : ptr(mut rt::Arena), s : usize, n : usize) {
  push_grow(v, na, s)
  push_grow(v, na, n)
}
## The words of an entry of `CaptWalk.hid`.
HID_W : usize = 5
## The words of an entry of `CaptWalk.asked`.
ASK_W : usize = 3
## Is `[s, s+n)` among the names `v`?
names_have := fn(v : rt::Vec, s : usize, n : usize, src : ptr(u8)) -> bool {
  mut i : usize = 0
  while i < rt::vec_len(v) {
    if str_at((src + rt::vec_get(v, i)), rt::vec_get(v, i + 1)) == str_at((src + s), n) { return true }
    i = i + 2
  }
  false
}
## Name `k` of the list `v`.
pub name_at := fn(v : rt::Vec, k : usize) -> CSpan { CSpan(s = rt::vec_get(v, k * 2), n = rt::vec_get(v, k * 2 + 1)) }

## Where a lambda stands, and what its free names can mean there.
pub Site := struct {
  ## the statement that binds the lambda, at the top level of its function's `body`; the function's parameters
  at : ptr(mut Stmt), body : Option(ptr(mut Stmt)), eph : Option(ptr(mut Param)),
  decls : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8),
  ## of what the lambda captures, the names the capture pass once did not find (`Captures.found`)
  found : rt::Vec,
  ## of what the lambda captures, the names a `.field`, `[index]` or slice is read from (`Captures.parts`)
  parts : rt::Vec,
  ## and those that are read as a whole (`Captures.whole`)
  whole : rt::Vec,
  ## the trailing value of the function
  val : ptr(Expr),
}
## The walk. With a name to look for (`fl != 0`) it collects the uses of the closure `[fs, fs+fl)`, without one
## the free names of a lambda's body.
pub CaptWalk := struct {
  ## where the lambda stands whose free names are looked for
  site : Option(ptr(Site)),
  na : ptr(mut rt::Arena), src : ptr(u8),
  ## the names bound since the walk began that are visible here, every one it ever met, and of those the ones that
  ## take a slot of the function itself (`flat`), and the variables of a `loop` used as a value (`own_run`; a value
  ## `if` or `match` with blocks is one too). A `match` payload is neither: it has a slot of its own
  scope : rt::Vec, every : rt::Vec, flat : rt::Vec, own_run : rt::Vec,
  ## how many such loops this place is in
  valued : usize,
  ## how many lambdas nested in the walked code this place is in
  inner : usize,

  fs : usize, fl : usize,
  ## its direct calls, and the nodes counted as uses
  calls : rt::Vec, met : rt::Vec,
  ## the variable nodes that name it, or the free ones of a lambda's body
  vars : rt::Vec,
  ## its uses as a value (a direct call names it in the call node, and is none), the last one's place, and how
  ## many of them are an argument of a call
  values : usize, vs : usize, args : usize,
  ## the last such call, its callee, and the argument's place in it
  hof : Option(ptr(Expr)), hs : usize, hl : usize, ap : usize,
  ## `dyn_over(ptr(mut f))` stands somewhere (FN-11); a use stands in a nested lambda; it is assigned
  ## again, or its name bound again in its own scope
  erased : bool, nested : bool, again : bool,
  ## the variables of the name looked for that are visible here, the innermost last: `HID_W` words each, the place
  ## of the binding, its slot, the frame it is in, how many scopes are around it, and 1 for a payload
  hid : rt::Vec,
  ## how many value loops and lambdas this place is in, each a frame of its own, and how many scopes
  frame : usize, depth : usize,
  ## the statement list whose slots these are declares the name looked for itself (`walk_block`)
  own : bool,
  ## which variable a slot can hold here: pairs of a slot and the place of a binding. A slot not listed holds its
  ## own. `left` has the pairs a `continue` ends an iteration of the loop around it with, `ended` those a `break`
  ## leaves it with, and `far` those of a `break` or `continue` of a loop further out
  held : rt::Vec, left : rt::Vec, ended : rt::Vec, far : rt::Vec,
  ## the binding that has taken the slot of a variable read after it, and the same for a variable bound in the
  ## outermost scope walked
  lost : Option(usize), lost_top : Option(usize),

  ## the free names, and those a `.field`, `[index]` or slice is read from
  free : rt::Vec, bases : rt::Vec,
  ## this place is in a type
  typed : bool,
  ## a `comptime for` or `comptime match` stands in the body
  unrolled : bool,
  ## the captures asked about after the closure, and those of which a further declaration is read
  caps : rt::Vec, under : rt::Vec,
  ## every binding that is not one of a nested lambda, `LAY_W` words each: its name and its layout. Kept when `laid`
  layouts : rt::Vec, laid : bool,

  ## how many nodes around this place the capture pass once did not look into, so that a capture read only there was
  ## refused; the free names read elsewhere, and the names bound elsewhere, which it took for no capture anywhere
  newly : usize, seen : rt::Vec, mine : rt::Vec,
  ## how many named calls of an overload set with a generic member this place is in, and the free names read there
  mixed : usize, chosen : rt::Vec,
  ## the assignments to the variable looked for, or to a field of it
  sets : rt::Vec,
  ## the scope the walk began in binds the name looked for again
  rebound : bool,
  ## `dyn_over(...)` of any closure stands somewhere
  dynamic : bool,
  ## the payloads whose layout is no word, name by name (`laid`)
  pays : rt::Vec,
  ## the values assigned to the variable looked for or to a part of it, and whether it may be written another way:
  ## through a pointer, a slice or an argument. That is asked only with `asks`, the site whose program the callees are in
  given : rt::Vec, aimed : bool, asks : Option(ptr(Site)),
  ## the walk is of what stands before the closure, where only an address that is still there behind it counts
  early : bool,
  ## the name looked for is a pointer to the variable, and it is asked whether the address gets out (`body_keeps`):
  ## what is read or written behind it is not counted
  through : bool,
  ## the parameters whose functions are asked that, `ASK_W` words each: the node of the parameter, the declaration the
  ## driver reads there, and the node of the lambda it is one of, 0 for that declaration's own
  asked : rt::Vec,
  ## how often it is named other than as `deref(p)`, the depth of places whose address is taken or handed on, and
  ## whether this is the operand of a `deref`
  bare : usize, pinned : usize, in_deref : bool,
  ## the statement of the outermost list walked the walk ends before
  stop : Option(ptr(mut Stmt)),
}
walk_new := fn(site : Option(ptr(Site)), fs : usize, fl : usize, na : ptr(mut rt::Arena), src : ptr(u8)) -> CaptWalk {
  none := rt::vec_cap(deref(na), 0)
  CaptWalk(site = site, na = na, src = src, scope = none, every = none, flat = none, own_run = none, valued = 0, inner = 0, fs = fs, fl = fl, calls = none, met = none, vars = none, values = 0, vs = 0, args = 0, hof = Option.None, hs = 0, hl = 0, ap = 0, erased = false, nested = false, again = false, hid = none, frame = 0, depth = 0, own = false, held = none, left = none, ended = none, far = none, lost = Option.None, lost_top = Option.None, free = none, bases = none, typed = false, unrolled = false, caps = none, under = none, layouts = none, laid = false, newly = 0, seen = none, mine = none, mixed = 0, chosen = none, sets = none, rebound = false, dynamic = false, pays = none, given = none, aimed = false, asks = Option.None, early = false, through = false, asked = none, bare = 0, pinned = 0, in_deref = false, stop = Option.None)
}
## ---- the layout a binding has ----
## The legacy paths take the layout of a variable by its NAME in a function, so a further binding of a captured name
## with another layout makes a copy of the capture, or a read of either variable, take the other's shape.
## `LayWord` is an integer, a `char` or a `bool`, `LayFloat` a float, `LayStr` a `str`, `LayNamed` any other type, by
## its text, `LayOpen` a generic one whose arguments are not written, `LayUnshown` one that nothing read here tells.
## An alias and a brand are what they stand for.
CaptLayout := enum { LayWord, LayFloat, LayStr, LayNamed(CSpan), LayOpen(CSpan), LayUnshown }
LAY_W : usize = 5
push_layout := fn(in out w : CaptWalk, s : usize, n : usize, l : CaptLayout) {
  if w.inner != 0 or not w.laid { return }
  push_name(w.layouts, w.na, s, n)
  mut k : usize = 0
  mut t := CSpan(s = 0, n = 0)
  match l {
    CaptLayout::LayWord => { k = 1 }
    CaptLayout::LayStr => { k = 2 }
    CaptLayout::LayNamed(x) => { k = 3; t = x }
    CaptLayout::LayFloat => { k = 4 }
    CaptLayout::LayOpen(x) => { k = 5; t = x }
    CaptLayout::LayUnshown => {}
  }
  push_grow(w.layouts, w.na, k)
  push_name(w.layouts, w.na, t.s, t.n)
}
layout_at := fn(v : rt::Vec, at : usize) -> CaptLayout {
  k := rt::vec_get(v, at + 2)
  x := CSpan(s = rt::vec_get(v, at + 3), n = rt::vec_get(v, at + 4))
  if k == 1 { return CaptLayout.LayWord }
  if k == 2 { return CaptLayout.LayStr }
  if k == 3 { return CaptLayout.LayNamed(x) }
  if k == 4 { return CaptLayout.LayFloat }
  if k == 5 { return CaptLayout.LayOpen(x) }
  CaptLayout.LayUnshown
}
## The names of the function of the site.
names_here := fn(t : ptr(Site)) -> nmc::Names { nmc::nc_here(deref(t).decls, deref(t).na, deref(t).src) }
## What the type written `ty` stands for: through its aliases and brands.
stands_for := fn(ty : CSpan, at : nmc::Names) -> CSpan {
  mut dv := at.decls
  mut r := ty
  for i in 0..8 {
    ## the library declares `f64 := brand(bits64)`, and a float is no word
    nm := str_at((at.src + r.s), r.n)
    if nm == "f64" or nm == "f32" { return r }
    was := r
    u := lower_layout::targ_unalias(ptr(dv), at.src, r.s, r.n)
    r = CSpan(s = u.s, n = u.n)
    b := lower_layout::brand_underlying(ptr(dv), at.src, r.s, r.n)
    if b.n != 0 { r = CSpan(s = b.s, n = b.n) }
    if r.s == was.s and r.n == was.n { break }
  }
  r
}
## The layout of the type written `ty`.
type_layout := fn(ty : CSpan, at : nmc::Names) -> CaptLayout {
  if ty.n == 0 { return CaptLayout.LayUnshown }
  src := at.src
  mut dv := at.decls
  r := stands_for(ty, at)
  s := r.s
  n := r.n
  if str_at((src + s), n) == "str" { return CaptLayout.LayStr }
  k : nmc::Kind = nmc::nc_type_kind(s, n, at, 0)
  match k {
    nmc::Kind::KInt | nmc::Kind::KBool | nmc::Kind::KLit => { return CaptLayout.LayWord }
    nmc::Kind::KFloat => { return CaptLayout.LayFloat }
    nmc::Kind::KNone | nmc::Kind::KWord | nmc::Kind::KView | nmc::Kind::KType | nmc::Kind::KElems => {}
  }
  h := lower_layout::base_type_name(src, s, n)
  mut di := lower_layout::struct_decl_of(ptr(dv), src, h.s, h.n)
  if di < 0 { di = lower_layout::enum_decl_of(ptr(dv), src, h.s, h.n) }
  if h.n == n and di >= 0 and deref(decl_at(Decl, rt::vec_get(at.decls, usize(di)))).is_generic { return CaptLayout.LayOpen(CSpan(s = s, n = n)) }
  CaptLayout.LayNamed(CSpan(s = s, n = n))
}
## Is the type written `ty` an integer, a `char`, a `bool` or a float, or a name of one?
is_scalar := fn(ty : CSpan, at : nmc::Names) -> bool {
  k : nmc::Kind = nmc::nc_type_kind(ty.s, ty.n, at, 0)
  match k {
    nmc::Kind::KInt | nmc::Kind::KBool | nmc::Kind::KFloat => { true }
    nmc::Kind::KNone | nmc::Kind::KLit | nmc::Kind::KWord | nmc::Kind::KView | nmc::Kind::KType | nmc::Kind::KElems => { false }
  }
}
## The type written `ty`, or the scalar it is another name of: an alias of a float is read as a word. A brand stays,
## its value converts to no other type.
scalar_type := fn(ty : CSpan, at : nmc::Names) -> CSpan {
  if not is_scalar(ty, at) { return ty }
  mut dv := at.decls
  u := lower_layout::targ_unalias(ptr(dv), at.src, ty.s, ty.n)
  CSpan(s = u.s, n = u.n)
}
## The layout of a value of the kind `k`.
kind_layout := fn(k : nmc::Kind, at : nmc::Names) -> CaptLayout {
  match k {
    nmc::Kind::KLit | nmc::Kind::KInt | nmc::Kind::KBool => { CaptLayout.LayWord }
    nmc::Kind::KFloat => { CaptLayout.LayFloat }
    nmc::Kind::KType(ts, tn) => { type_layout(CSpan(s = ts, n = tn), at) }
    nmc::Kind::KNone | nmc::Kind::KWord | nmc::Kind::KView | nmc::Kind::KElems => { CaptLayout.LayUnshown }
  }
}
is_text := fn(v : ptr(Expr)) -> bool {
  match deref(v) {
    Expr::StrLit => { true }
    Expr::Num | Expr::BoolLit | Expr::StructLit | Expr::EnumLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match
      | Expr::Call | Expr::Field | Expr::AddrOf | Expr::Deref | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## The type of a slice taken of an array or a slice, `Slice(T)`; 0/0 for another value.
slice_type := fn(v : ptr(Expr), at : nmc::Names) -> CSpan {
  match deref(v) {
    Expr::Slice(b, _lo, _hi) => {
      it := nmc::nc_item_type(b, at, 0)
      if it.n != 0 {
        mut sb := rt::strbuf(deref(at.na), 16 + it.n)
        rt::push_str(sb, "Slice(")
        rt::push_str(sb, str_at((at.src + it.s), it.n))
        n := rt::push_str(sb, ")")
        return spelled(rt::strbuf_base(sb).str_at(n), at)
      }
    }
    Expr::Num | Expr::BoolLit | Expr::StructLit | Expr::EnumLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match
      | Expr::Call | Expr::Field | Expr::AddrOf | Expr::Deref | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::StrLit | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  CSpan(s = 0, n = 0)
}
## The layout of a declaration of `[ns, ns+nl)` with the value `v`: of the written type, else of the value's.
decl_layout := fn(t : ptr(Site), ns : usize, nl : usize, v : ptr(Expr)) -> CaptLayout {
  at := names_here(t)
  lt := ast::local_type_span(at.src, ns, nl)
  if lt.n != 0 { return type_layout(CSpan(s = lt.s, n = lt.n), at) }
  if is_text(v) { return CaptLayout.LayStr }
  wt := nmc::nc_type_as_written(v, at, 0)
  if wt.n != 0 { return type_layout(wt, at) }
  st := nmc::nc_value_type(v, at)
  if st.n != 0 { return type_layout(st, at) }
  sl := slice_type(v, at)
  if sl.n != 0 { return type_layout(sl, at) }
  ## the result of a generic function, whose type arguments are not read
  ct := d_call_ret_type_span(v, at.decls, at.src)
  if ct.n != 0 { return CaptLayout.LayOpen(ct) }
  kind_layout(nmc::nc_kind(v, at, 0), at)
}
## The layout of an item of the collection `c`.
item_layout := fn(t : ptr(Site), c : ptr(Expr)) -> CaptLayout {
  at := names_here(t)
  it := nmc::nc_item_type(c, at, 0)
  if it.n != 0 { return type_layout(it, at) }
  kind_layout(nmc::nc_item_kind(c, at), at)
}
## The layout of what name `k` of the `nb` names of the arm `[vs, vs+vl)` of a `match` over `sc` binds.
payload_layout := fn(t : ptr(Site), sc : ptr(Expr), vs : usize, vl : usize, k : usize, nb : usize) -> CaptLayout {
  at := names_here(t)
  p := nmc::nc_payload_type(nmc::nc_type_as_written(sc, at, 0), vs, vl, k, nb, at)
  if p.n != 0 { return type_layout(p, at) }
  if int_payload(at, vs, vl) { return CaptLayout.LayWord }
  CaptLayout.LayUnshown
}
is_word := fn(l : CaptLayout) -> bool {
  match l {
    CaptLayout::LayWord => { true }
    CaptLayout::LayFloat => { false }
    CaptLayout::LayStr => { false }
    CaptLayout::LayNamed(_t) => { false }
    CaptLayout::LayOpen(_t) => { false }
    CaptLayout::LayUnshown => { false }
  }
}
## Is every payload a variant `[vs, vs+vl)` of some enum can have one integer?
int_payload := fn(at : nmc::Names, vs : usize, vl : usize) -> bool {
  mut seen := false
  for i in 0..rt::vec_len(at.decls) {
    d := deref(decl_at(Decl, rt::vec_get(at.decls, i)))
    mut f := d.fields_head
    loop {
      match f {
        Some(fq) => {
          fd := deref(ast::fld_p(fq))
          ## kind-literal-ok: `ast::Decl.kind` is still an integer with no named forms; 3 is an enum declaration
          if d.kind == 3 and fd.arity != 0 and str_at((at.src + fd.ns), fd.nl) == str_at((at.src + vs), vl) {
            if fd.arity != 1 or not is_word(type_layout(CSpan(s = fd.ts, n = fd.tl), at)) { return false }
            seen = true
          }
          f = fd.next
        }
        None => { break }
      }
    }
  }
  seen
}
## The type that names the layout, 0/0 for one without.
layout_type := fn(l : CaptLayout) -> CSpan {
  match l {
    CaptLayout::LayNamed(t) => { t }
    CaptLayout::LayOpen(t) => { t }
    CaptLayout::LayWord => { CSpan(s = 0, n = 0) }
    CaptLayout::LayFloat => { CSpan(s = 0, n = 0) }
    CaptLayout::LayStr => { CSpan(s = 0, n = 0) }
    CaptLayout::LayUnshown => { CSpan(s = 0, n = 0) }
  }
}
is_struct := fn(l : CaptLayout, at : nmc::Names) -> bool {
  t := layout_type(l)
  if t.n == 0 { return false }
  mut dv := at.decls
  h := lower_layout::base_type_name(at.src, t.s, t.n)
  lower_layout::struct_decl_of(ptr(dv), at.src, h.s, h.n) >= 0
}
is_enum := fn(l : CaptLayout, at : nmc::Names) -> bool {
  t := layout_type(l)
  if t.n == 0 { return false }
  mut dv := at.decls
  h := lower_layout::base_type_name(at.src, t.s, t.n)
  lower_layout::enum_decl_of(ptr(dv), at.src, h.s, h.n) >= 0
}
## How two layouts compare, as far as they are read. `Unsure`: not known to be the same, nor to differ.
LayMatch := enum { Same, Other, Unsure }
## What a layout is made of: a word, a float, a `str`, several parts. A pointer, an enum without payloads and a type
## parameter are `ClUnsure`.
LayClass := enum { ClWord, ClFloat, ClStr, ClMany, ClUnsure }
class_of := fn(l : CaptLayout, at : nmc::Names) -> LayClass {
  match l {
    CaptLayout::LayWord => { LayClass.ClWord }
    CaptLayout::LayFloat => { LayClass.ClFloat }
    CaptLayout::LayStr => { LayClass.ClStr }
    CaptLayout::LayOpen(_t) => { LayClass.ClMany }
    CaptLayout::LayUnshown => { LayClass.ClUnsure }
    CaptLayout::LayNamed(t) => {
      k : nmc::Kind = nmc::nc_type_kind(t.s, t.n, at, 0)
      match k {
        nmc::Kind::KView | nmc::Kind::KType | nmc::Kind::KElems => { LayClass.ClMany }
        nmc::Kind::KNone => {
          mut dv := at.decls
          h := lower_layout::base_type_name(at.src, t.s, t.n)
          if lower_layout::enum_decl_of(ptr(dv), at.src, h.s, h.n) >= 0 or is_struct(l, at) { LayClass.ClMany } else { LayClass.ClUnsure }
        }
        nmc::Kind::KLit | nmc::Kind::KInt | nmc::Kind::KBool | nmc::Kind::KFloat | nmc::Kind::KWord => { LayClass.ClUnsure }
      }
    }
  }
}
compare_layouts := fn(a : CaptLayout, b : CaptLayout, at : nmc::Names) -> LayMatch {
  ca : LayClass = class_of(a, at)
  cb : LayClass = class_of(b, at)
  if is_named(a) and is_named(b) {
    x := layout_type(a)
    y := layout_type(b)
    mut dv := at.decls
    if lower_layout::targ_same(ptr(dv), at.src, x.s, x.n, y.s, y.n) { return LayMatch.Same }
    return LayMatch.Unsure
  }
  match ca {
    LayClass::ClWord => { match cb { LayClass::ClWord => { LayMatch.Same }; LayClass::ClFloat | LayClass::ClStr | LayClass::ClMany => { LayMatch.Other }; LayClass::ClUnsure => { LayMatch.Unsure } } }
    LayClass::ClFloat => { match cb { LayClass::ClFloat => { LayMatch.Same }; LayClass::ClWord | LayClass::ClStr | LayClass::ClMany => { LayMatch.Other }; LayClass::ClUnsure => { LayMatch.Unsure } } }
    ## a `str` is laid out as a slice is
    LayClass::ClStr => { match cb { LayClass::ClStr => { LayMatch.Same }; LayClass::ClWord | LayClass::ClFloat => { LayMatch.Other }; LayClass::ClMany | LayClass::ClUnsure => { LayMatch.Unsure } } }
    LayClass::ClMany => { match cb { LayClass::ClWord | LayClass::ClFloat => { LayMatch.Other }; LayClass::ClStr | LayClass::ClMany | LayClass::ClUnsure => { LayMatch.Unsure } } }
    LayClass::ClUnsure => { LayMatch.Unsure }
  }
}
is_named := fn(l : CaptLayout) -> bool {
  match l {
    CaptLayout::LayNamed(_t) => { true }
    CaptLayout::LayOpen(_t) => { false }
    CaptLayout::LayWord => { false }
    CaptLayout::LayFloat => { false }
    CaptLayout::LayStr => { false }
    CaptLayout::LayUnshown => { false }
  }
}

bind_name := fn(in out w : CaptWalk, s : usize, n : usize, payload : bool) {
  if w.fl != 0 and str_at((w.src + s), n) == str_at((w.src + w.fs), w.fl) {
    hide_name(w, s, payload)
    if w.depth == 0 { w.again = true; w.rebound = true }
  }
  push_name(w.scope, w.na, s, n)
  if w.newly == 0 { push_name(w.mine, w.na, s, n) }
  ## a nested lambda becomes a function of its own
  if w.laid and w.inner != 0 { return }
  push_name(w.every, w.na, s, n)
  if not payload { if w.valued == 0 { push_name(w.flat, w.na, s, n) } else { push_name(w.own_run, w.na, s, n) } }
}
## The binding at `s` is a variable of the name looked for. The legacy paths give a name one slot in a frame, and a
## frame of its own to a `loop` used as a value, so the binding takes the slot of the variable it hides there (#432).
## A `match` payload has a slot of its own, which a binding inside its arm takes in turn, except in a `loop` used as
## a value. A slot is named by the place of the binding that opens it.
hide_name := fn(in out w : CaptWalk, s : usize, payload : bool) {
  n := rt::vec_len(w.hid)
  mut slot := s
  if not payload and n != 0 and rt::vec_get(w.hid, n - HID_W + 2) == w.frame and (w.valued == 0 or rt::vec_get(w.hid, n - 1) == 0) {
    slot = rt::vec_get(w.hid, n - HID_W + 1)
  }
  push_grow(w.hid, w.na, s)
  push_grow(w.hid, w.na, slot)
  push_grow(w.hid, w.na, w.frame)
  push_grow(w.hid, w.na, w.depth)
  push_grow(w.hid, w.na, usize(payload))
  fill_slot(w, slot, s)
}
## The slot `slot` holds the variable bound at `s`, and no other.
fill_slot := fn(in out w : CaptWalk, slot : usize, s : usize) {
  mut v := rt::vec_cap(deref(w.na), rt::vec_len(w.held) + 2)
  mut i : usize = 0
  while i < rt::vec_len(w.held) {
    if rt::vec_get(w.held, i) != slot { push_pair(v, w.na, rt::vec_get(w.held, i), rt::vec_get(w.held, i + 1)) }
    i = i + 2
  }
  push_pair(v, w.na, slot, s)
  w.held = v
}
## The variable that has the name looked for here is read, and must still be in its slot.
read_slot := fn(in out w : CaptWalk) {
  n := rt::vec_len(w.hid)
  if n == 0 { return }
  at := rt::vec_get(w.hid, n - HID_W)
  slot := rt::vec_get(w.hid, n - HID_W + 1)
  mut i : usize = 0
  while i < rt::vec_len(w.held) {
    by := rt::vec_get(w.held, i + 1)
    if rt::vec_get(w.held, i) == slot and by != at {
      w.lost = Option.Some(by)
      if rt::vec_get(w.hid, n - HID_W + 3) == 0 { w.lost_top = Option.Some(by) }
      return
    }
    i = i + 2
  }
}
## Assign the variable that has the name looked for here: its slot holds it again.
write_slot := fn(in out w : CaptWalk) {
  n := rt::vec_len(w.hid)
  if n != 0 { fill_slot(w, rt::vec_get(w.hid, n - HID_W + 1), rt::vec_get(w.hid, n - HID_W)) }
}
push_pair := fn(in out v : rt::Vec, na : ptr(mut rt::Arena), a : usize, b : usize) {
  push_grow(v, na, a)
  push_grow(v, na, b)
}
## The pairs that are in `a` or in `b`. The vector is a new one: a walk goes on from `a` more than once.
joined := fn(a : rt::Vec, b : rt::Vec, na : ptr(mut rt::Arena)) -> rt::Vec {
  mut v := rt::vec_cap(deref(na), rt::vec_len(a) + rt::vec_len(b))
  mut i : usize = 0
  while i < rt::vec_len(a) { rt::vec_push(v, rt::vec_get(a, i)); i = i + 1 }
  i = 0
  while i < rt::vec_len(b) {
    mut has := false
    mut k : usize = 0
    while k < rt::vec_len(a) {
      if rt::vec_get(a, k) == rt::vec_get(b, i) and rt::vec_get(a, k + 1) == rt::vec_get(b, i + 1) { has = true }
      k = k + 2
    }
    if not has { push_pair(v, na, rt::vec_get(b, i), rt::vec_get(b, i + 1)) }
    i = i + 2
  }
  v
}
bind_params := fn(ph : Option(ptr(mut Param)), in out w : CaptWalk) {
  mut p := ph
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        bind_name(w, pm.ns, pm.nl, false)
        if w.laid { match w.site { Some(t) => { push_layout(w, pm.ns, pm.nl, type_layout(nmc::nc_param_type(pm, w.src), names_here(t))) }; None => {} } }
        p = pm.next
      }
      None => { break }
    }
  }
}
## What was visible when a scope opened: how many names, and how many words of `hid`.
Mark := struct { scope : usize, hid : usize }
enter_scope := fn(in out w : CaptWalk) -> Mark {
  w.depth += 1
  Mark(scope = rt::vec_len(w.scope), hid = rt::vec_len(w.hid))
}
## The scope opened at `mark` ends: what was visible then is again all there is.
leave_scope := fn(in out w : CaptWalk, mark : Mark) {
  w.depth -= 1
  w.scope.len = mark.scope
  w.hid.len = mark.hid
}

walk_expr := fn(e : ptr(Expr), in out w : CaptWalk) {
  ## null-ok: an absent value (`return`, a bare `break`, a function with no trailing value) is a null node (ast.al)
  if unchecked bitcast(usize, e) == 0 { return }
  if w.fl == 0 { meet_free(e, w) } else { meet_use(e, w) }
  around := w.newly
  if is_new_ground(e) { w.newly += 1 }
  walk_parts(e, w)
  w.newly = around
}
## Is `e` a node the capture pass once did not look into (`CaptWalk.newly`)?
is_new_ground := fn(e : ptr(Expr)) -> bool {
  match deref(e) {
    Expr::Match | Expr::StructLit | Expr::EnumLit | Expr::ArrayLit | Expr::Slice | Expr::CompField | Expr::Lambda
      | Expr::Bitcast | Expr::Loop => { true }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Call | Expr::Field | Expr::AddrOf | Expr::Deref
      | Expr::StrLit | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Unchecked | Expr::FnRef => { false }
  }
}
walk_parts := fn(e : ptr(Expr), in out w : CaptWalk) {
  match deref(e) {
    Expr::Bin(op, l, r) => { walk_expr(l, w); walk_expr(r, w) }
    Expr::If(c, th, el) => {
      walk_expr(c, w)
      before := w.held
      walk_expr(th, w)
      after := w.held
      w.held = before
      walk_expr(el, w)
      w.held = joined(after, w.held, w.na)
    }
    Expr::Match(sc, ah) => { walk_expr(sc, w); walk_arms(sc, ah, w) }
    Expr::Call(cs, cl, nargs, ah) => { walk_call_args(e, cs, cl, ah, w) }
    Expr::StructLit(ss, sl, nf, fh) => { walk_fields(e, ss, sl, fh, w) }
    Expr::EnumLit(es, el, vs, vl, np, ph) => { walk_args(e, 0, 0, ph, w) }
    Expr::ArrayLit(n, eh) => { walk_args(e, 0, 0, eh, w) }
    Expr::Field(b, fs, fl) => { walk_base(b, w) }
    Expr::AddrOf(p) => { aim(p, w); walk_pinned(p, w) }
    Expr::Deref(p) => { walk_pointed(p, w) }
    Expr::Index(b, ix) => { walk_base(b, w); walk_expr(ix, w) }
    Expr::Slice(b, lo, hi) => { aim(b, w); walk_pinned(b, w); walk_expr(lo, w); walk_expr(hi, w) }
    Expr::Try(inner) => { walk_expr(inner, w) }
    Expr::CompField(b, f) => { walk_expr(b, w) }
    Expr::Unchecked(inner) => { walk_expr(inner, w) }
    Expr::Bitcast(inner, bps, bpl) => { walk_expr(inner, w) }
    Expr::Loop(b) => {
      own := w.own
      w.valued += 1
      w.frame += 1
      w.own = false
      walk_loop(Option.None, false, b, w)
      w.own = own
      w.frame -= 1
      w.valued -= 1
    }
    Expr::Lambda(fnpos, ph, rts, rtl, bh, val) => {
      mark : Mark = enter_scope(w)
      held := w.held
      own := w.own
      w.own = false
      w.inner += 1
      w.frame += 1
      bind_params(ph, w)
      walk_stmts(bh, w)
      walk_expr(val, w)
      w.frame -= 1
      w.inner -= 1
      w.held = held
      w.own = own
      leave_scope(w, mark)
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::StrLit | Expr::FloatLit | Expr::FnRef => {}
  }
}
## The operand `p` of a `deref`.
walk_pointed := fn(p : ptr(Expr), in out w : CaptWalk) {
  v := var_span(p)
  w.in_deref = w.pinned == 0 and v.n != 0
  walk_expr(p, w)
  w.in_deref = false
}
## The base `b` of a `.field` or an `[index]`: of a pointer, that is a place behind it.
walk_base := fn(b : ptr(Expr), in out w : CaptWalk) { if w.through and var_span(b).n != 0 { walk_pointed(b, w) } else { walk_expr(b, w) } }
## `e` in a statement the capture pass once did not look into.
walk_newly := fn(e : ptr(Expr), in out w : CaptWalk) {
  w.newly += 1
  walk_expr(e, w)
  w.newly -= 1
}
## The statement `h` assigns the variable looked for.
meet_set := fn(h : ptr(mut Stmt), in out w : CaptWalk) {
  ## unchecked-ok: a node handle kept in a word vector, read back by `own_variables`
  a := unchecked bitcast(usize, h)
  if first_met(w, a) { push_grow(w.sets, w.na, a) }
}
## The value `e` is assigned to the variable of `place`, or to an element of it.
give := fn(place : CSpan, e : ptr(Expr), in out w : CaptWalk) {
  ## unchecked-ok: a node handle kept in a word vector, read back by `may_be_below`
  if w.fl != 0 and is_closure(w, place.s, place.n) { push_grow(w.given, w.na, unchecked bitcast(usize, e)) }
}
## The place `e` may be written where it goes. A nested lambda has a copy.
aim := fn(e : ptr(Expr), in out w : CaptWalk) { if is_of(w, e) { w.aimed = true } }
## Is `e` the variable looked for or a part of it, and one that can be written here?
is_of := fn(w : CaptWalk, e : ptr(Expr)) -> bool {
  if w.fl == 0 or w.inner != 0 { return false }
  r := sema::sema_place_root_var(e)
  is_closure(w, r.s, r.n)
}
## The place `e`, whose address is taken or handed on.
walk_pinned := fn(e : ptr(Expr), in out w : CaptWalk) {
  w.pinned += 1
  walk_expr(e, w)
  w.pinned -= 1
}
## Is `e` a place of the variable looked for, or one behind it when that is a pointer?
is_reached := fn(w : CaptWalk, e : ptr(Expr)) -> bool {
  if not w.through { return is_of(w, e) }
  v := var_span(pointee(e))
  w.inner == 0 and v.n != 0 and is_closure(w, v.s, v.n)
}
## The argument `e`, number `k` of the call `c`. It is a way to write the variable looked for where the call takes its
## place. Before the closure that ends with the call when the callee keeps no address.
walk_arg := fn(c : CalledAt, k : usize, e : ptr(Expr), in out w : CaptWalk) {
  match w.asks {
    Some(t) => {
      a : Option(ptr(Expr)) = address_of(e)
      match a {
        Some(x) => { if w.early and is_reached(w, x) and keeps_out(t, w, c, k, true) { if w.through { walk_expr(x, w) } else { walk_pinned(x, w) } ; return } }
        None => {
          v := var_span(e)
          if w.through and w.inner == 0 and is_closure(w, v.s, v.n) and keeps_out(t, w, c, k, true) { return }
          r := sema::sema_place_root_var(pointee(e))
          ## of another variable's place nothing below is asked
          if is_closure(w, r.s, r.n) and takes_place(t, c, k) {
            if w.early and is_reached(w, e) and keeps_out(t, w, c, k, false) { walk_expr(e, w) ; return }
            aim(e, w)
            walk_pinned(e, w)
            return
          }
        }
      }
    }
    None => {}
  }
  walk_expr(e, w)
}
## The values `ah` of the literal `e`, or of the call or the struct literal `e` of the name `[cs, cs+cl)`.
walk_args := fn(e : ptr(Expr), cs : usize, cl : usize, ah : Option(ptr(mut Arg)), in out w : CaptWalk) {
  c := CalledAt(e = e, cs = cs, cl = cl, ah = ah, named = true)
  mut g := ah
  mut k : usize = 0
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        if cl != 0 { walk_arg(c, k, ga.e, w) } else { walk_expr(ga.e, w) }
        k += 1
        g = ga.next
      }
      None => { break }
    }
  }
}
## The values `fh` of `Name(field = value, …)`, whose head is `[ss, ss+sl)`. Of a named call, which is still written so
## inside a lambda, one that names a type parameter stands in a type position.
walk_fields := fn(e : ptr(Expr), ss : usize, sl : usize, fh : Option(ptr(mut Arg)), in out w : CaptWalk) {
  mut di : usize = 0
  match w.site { Some(t) => { if not w.typed { di = d_value_fn_idx(deref(t).decls, ss, sl, w.na, w.src) } }; None => {} }
  if di == 0 { walk_args(e, ss, sl, fh, w) ; return }
  match w.site {
    Some(t) => {
      decls := deref(t).decls
      f := nmc::nc_written(ss, fh, w.na)
      ## the member the call's names choose; with an allocator left out, whether one is ambient is not asked
      m := nmc::nc_member(decls, di - 1, f, 1, w.na, w.src)
      mixed := nmc::nc_is_mixed(decls, m.i, w.src)
      if mixed { w.mixed += 1 }
      for j in 0..nmc::nc_written_len(f) {
        ## nothing there is captured, a type parameter of the function around the lambda neither
        if not nmc::nc_names_type(decls, m.i, nmc::nc_written_name(f, j), w.src) { walk_expr(nmc::nc_written_value(f, j), w) }
      }
      if mixed { w.mixed -= 1 }
    }
    None => {}
  }
}
## The arguments of a call of `[cs, cs+cl)`. One the callee takes as a type stands in a type position, with all that
## is in it (#2570): `size(Slice(u8))`, `pick([u64; 3], a)`.
walk_call_args := fn(e : ptr(Expr), cs : usize, cl : usize, ah : Option(ptr(mut Arg)), in out w : CaptWalk) {
  c := CalledAt(e = e, cs = cs, cl = cl, ah = ah, named = false)
  mut g := ah
  mut i : usize = 0
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        around := w.typed
        match w.site {
          Some(t) => { if not around { w.typed = d_takes_type(cs, cl, i, deref(t).decls, w.src) } }
          None => {}
        }
        walk_arg(c, i, ga.e, w)
        w.typed = around
        i += 1
        g = ga.next
      }
      None => { break }
    }
  }
}
## The arms of a `match` over `sc`. Each binds its payload for itself.
walk_arms := fn(sc : ptr(Expr), ah : Option(ptr(mut Arm)), in out w : CaptWalk) {
  before := w.held
  mut after := rt::vec_cap(deref(w.na), 0)
  mut arm := ah
  loop {
    match arm {
      Some(aq) => {
        am := deref(arm_p(aq))
        w.held = before
        mark : Mark = enter_scope(w)
        mut b : Option(ptr(mut Bind)) = am.binds_head
        mut nb : usize = 0
        loop { match b { Some(bq) => { nb += 1 ; b = ast::bnd_next(bq) }; None => { break } } }
        b = am.binds_head
        mut k : usize = 0
        loop {
          match b {
            Some(bq) => {
              bind_name(w, ast::bnd_ns(bq), ast::bnd_nl(bq), true)
              if w.laid {
                match w.site {
                  Some(t) => {
                    l : CaptLayout = payload_layout(t, sc, am.vs, am.vl, k, nb)
                    ## a payload has a slot of its own, and an integer there has the layout of a word whatever it
                    ## hides: it is not listed
                    if not is_word(l) {
                      push_layout(w, ast::bnd_ns(bq), ast::bnd_nl(bq), l)
                      push_name(w.pays, w.na, ast::bnd_ns(bq), ast::bnd_nl(bq))
                    }
                  }
                  None => {}
                }
              }
              k += 1
              b = ast::bnd_next(bq)
            }
            None => { break }
          }
        }
        walk_list(am.body_stmts, w)
        walk_expr(am.body, w)
        leave_scope(w, mark)
        after = joined(after, w.held, w.na)
        arm = am.next
      }
      None => { break }
    }
  }
  w.held = after
}
walk_block := fn(head : Option(ptr(mut Stmt)), in out w : CaptWalk) {
  mark : Mark = enter_scope(w)
  walk_list(head, w)
  leave_scope(w, mark)
}
## The statements `head` of a scope. In a `loop` used as a value a nested list that declares a name the list around
## it declares too has slots of its own (`collect_slots::loop_locals_hide`), so it is a frame.
walk_list := fn(head : Option(ptr(mut Stmt)), in out w : CaptWalk) {
  if w.valued == 0 or not declares(w, head) { walk_stmts(head, w); return }
  own := w.own
  if own { w.frame += 1 }
  w.own = true
  walk_stmts(head, w)
  w.own = own
  if own { w.frame -= 1 }
}
## Does the list `head` itself declare the name looked for?
declares := fn(w : CaptWalk, head : Option(ptr(mut Stmt))) -> bool {
  if w.fl == 0 { return false }
  mut st := head
  loop {
    match st {
      Some(sq) => {
        nm := assigned(sq)
        if nm.n != 0 and str_at((w.src + nm.s), nm.n) == str_at((w.src + w.fs), w.fl) and not ast::assign_is_reassign(w.src, nm.s, nm.n) { return true }
        st = stmt_next(sq)
      }
      None => { break }
    }
  }
  false
}
## The branches of an `if`.
walk_branches := fn(th : Option(ptr(mut Stmt)), el : Option(ptr(mut Stmt)), in out w : CaptWalk) {
  before := w.held
  walk_block(th, w)
  after := w.held
  w.held = before
  walk_block(el, w)
  w.held = joined(after, w.held, w.na)
}
## A loop with the condition `c`. What an iteration leaves in the slots is there in the next one, so the body is
## walked again while that adds a pair. A loop that can end by itself (`ends`) goes on behind it with what stands
## before an iteration, any loop with what a `break` left it with.
walk_loop := fn(c : Option(ptr(Expr)), ends : bool, body : Option(ptr(mut Stmt)), in out w : CaptWalk) {
  left := w.left
  ended := w.ended
  w.left = rt::vec_cap(deref(w.na), 0)
  w.ended = w.left
  loop {
    before := w.held
    match c { Some(ce) => { walk_expr(ce, w) }; None => {} }
    walk_block(body, w)
    w.held = joined(before, joined(w.held, joined(w.left, w.far, w.na), w.na), w.na)
    if rt::vec_len(w.held) == rt::vec_len(before) { break }
  }
  after := joined(w.ended, w.far, w.na)
  if ends { w.held = joined(w.held, after, w.na) } else { w.held = after }
  w.left = left
  w.ended = ended
}
## A loop over the variable `[vs, vs+vl)`. One over a range counts in the variable: `counts`. Else the variable is an
## item of `coll`, if that is known.
walk_for := fn(vs : usize, vl : usize, counts : bool, coll : Option(ptr(Expr)), body : Option(ptr(mut Stmt)), in out w : CaptWalk) {
  mark : Mark = enter_scope(w)
  bind_name(w, vs, vl, false)
  mut l : CaptLayout = CaptLayout.LayUnshown
  if counts { l = CaptLayout.LayWord }
  else if w.laid {
    match coll { Some(c) => { match w.site { Some(t) => { l = item_layout(t, c) }; None => {} } }; None => {} }
  }
  push_layout(w, vs, vl, l)
  walk_loop(Option.None, true, body, w)
  if counts and w.fl != 0 and str_at((w.src + vs), vl) == str_at((w.src + w.fs), w.fl) { read_slot(w) }
  leave_scope(w, mark)
}
walk_stmts := fn(head : Option(ptr(mut Stmt)), in out w : CaptWalk) {
  mut st := head
  loop {
    match st {
      Some(sq) => {
        match w.stop { Some(end) => { if end == sq { break } }; None => {} }
        x := deref(stmt_p(Stmt, sq))
        match x {
          ## a name is visible behind its declaration, so the initializer still means the outer one
          Stmt::Assign(ns, nl, e, nx) => {
            walk_bound(sq, e, w)
            if not ast::assign_is_reassign(w.src, ns, nl) {
              bind_name(w, ns, nl, false)
              if w.laid { match w.site { Some(t) => { push_layout(w, ns, nl, decl_layout(t, ns, nl, e)) }; None => {} } }
            }
            else if w.fl != 0 and is_closure(w, ns, nl) { w.again = true; meet_set(sq, w); give(CSpan(s = ns, n = nl), e, w) }
            else if hides(w, ns, nl) { write_slot(w) }
          }
          Stmt::Return(e, nx) => { walk_expr(e, w); w.held = rt::vec_cap(deref(w.na), 0) }
          Stmt::ExprStmt(e, nx) => { walk_expr(e, w) }
          Stmt::If(c, th, el, nx) => { walk_expr(c, w); walk_branches(th, el, w) }
          Stmt::CompIf(c, th, el, nx) => { walk_expr(c, w); walk_branches(th, el, w) }
          Stmt::While(c, b, nx) => { walk_loop(Option.Some(c), true, b, w) }
          Stmt::For(fns, fnl, lo, hi, b, nx) => {
            walk_expr(lo, w)
            walk_expr(hi, w)
            walk_for(fns, fnl, unchecked bitcast(usize, hi) != 0, Option.Some(lo), b, w)   ## null-ok: a loop over a container has a null `hi` (ast.al; not an Option)
          }
          Stmt::CompForRange(vs, vl, lo, hi, b, nx) => {
            w.unrolled = true
            walk_expr(lo, w)
            walk_expr(hi, w)
            walk_for(vs, vl, false, Option.None, b, w)
          }
          Stmt::CompFor(vs, vl, iv, b, nx) => { w.unrolled = true; walk_for(vs, vl, false, Option.None, b, w) }
          Stmt::Loop(b, nx) => { walk_loop(Option.None, false, b, w) }
          Stmt::Unchecked(b, nx) => { walk_block(b, w) }
          Stmt::AllocWith(ae, b, nx) => { walk_newly(ae, w); walk_block(b, w) }
          Stmt::Match(sc, ah, nx) => { walk_expr(sc, w); walk_arms(sc, ah, w) }
          Stmt::CompMatch(sc, ah, nx) => {
            w.unrolled = true
            walk_expr(sc, w)
            w.newly += 1
            walk_arms(sc, ah, w)
            w.newly -= 1
          }
          Stmt::DerefAssign(p, e, nx) => { walk_pointed(p, w); walk_expr(e, w) }
          Stmt::IndexAssign(b, ix, e, nx) => { r := sema::sema_place_root_var(b); give(CSpan(s = r.s, n = r.n), e, w); walk_base(b, w); walk_expr(ix, w); walk_expr(e, w) }
          Stmt::FieldAssign(bns, bnl, fs, fl, e, nx) => { walk_expr(e, w); if is_closure(w, bns, bnl) and not w.through { meet_set(sq, w) } }
          Stmt::Break(e, bd, nx) => { walk_newly(e, w); leave_loop(w, bd, true) }
          Stmt::FieldPathAssign(pl, e, nx) => { r := sema::sema_place_root_var(pl); give(CSpan(s = r.s, n = r.n), e, w); walk_newly(pl, w); walk_newly(e, w) }
          Stmt::IndexFieldAssign(b, ix, fs, fl, e, nx) => { r := sema::sema_place_root_var(b); give(CSpan(s = r.s, n = r.n), e, w); w.newly += 1; walk_base(b, w); w.newly -= 1; walk_newly(ix, w); walk_newly(e, w) }
          Stmt::Continue(cd, nx) => { leave_loop(w, cd, false) }
        }
        st = stmt_next(sq)
      }
      None => { break }
    }
  }
}
## The value `e` the statement `sq` assigns. Before the closure an address ends with a pointer only dereferenced there.
walk_bound := fn(sq : ptr(mut Stmt), e : ptr(Expr), in out w : CaptWalk) {
  match w.asks {
    Some(t) => {
      if w.early {
        a : Option(ptr(Expr)) = address_of(e)
        match a {
          Some(x) => { if is_reached(w, x) and only_pointed(t, w, sq) { if w.through { walk_expr(x, w) } else { walk_pinned(x, w) } ; return } }
          None => { v := var_span(e) ; if w.through and w.inner == 0 and is_closure(w, v.s, v.n) and only_pointed(t, w, sq) { return } }
        }
      }
    }
    None => {}
  }
  walk_expr(e, w)
}
## A `break` (`ends`) or `continue` of the loop `depth` loops further out stands here: nothing goes on to the
## statement behind it.
leave_loop := fn(in out w : CaptWalk, depth : usize, ends : bool) {
  if depth != 0 { w.far = joined(w.far, w.held, w.na) }
  else if ends { w.ended = joined(w.ended, w.held, w.na) }
  else { w.left = joined(w.left, w.held, w.na) }
  w.held = rt::vec_cap(deref(w.na), 0)
}
## The variable `e` is, or an empty span when it is something else.
var_span := fn(e : ptr(Expr)) -> CSpan {
  match deref(e) {
    Expr::Var(vs, vn) => { CSpan(s = vs, n = vn) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { CSpan(s = 0, n = 0) }
  }
}
## The name `[s, s+n)` where no binding hides it.
is_unhidden := fn(w : CaptWalk, s : usize, n : usize) -> bool { not names_have(w.scope, s, n, w.src) }

## ---- the uses of a closure ----
## Is `[s, s+n)` the closure here?
is_closure := fn(w : CaptWalk, s : usize, n : usize) -> bool {
  n != 0 and str_at((w.src + s), n) == str_at((w.src + w.fs), w.fl) and is_unhidden(w, s, n)
}
## Is the node `h` met for the first time? The arms of an OR-pattern share one body, which the walk goes over once
## for each.
first_met := fn(in out w : CaptWalk, h : usize) -> bool {
  mut i : usize = 0
  while i < rt::vec_len(w.met) {
    if rt::vec_get(w.met, i) == h { return false }
    i = i + 1
  }
  push_grow(w.met, w.na, h)
  true
}
## The variable `[vs, vs+vn)` is read: note it if it is a further declaration of a captured name.
meet_read := fn(in out w : CaptWalk, vs : usize, vn : usize) {
  if w.inner != 0 or is_unhidden(w, vs, vn) { return }
  if names_have(w.caps, vs, vn, w.src) and not names_have(w.under, vs, vn, w.src) { push_name(w.under, w.na, vs, vn) }
}
meet_use := fn(e : ptr(Expr), in out w : CaptWalk) {
  match deref(e) {
    Expr::Var(vs, vn) => {
      meet_read(w, vs, vn)
      if is_closure(w, vs, vn) {
        if w.inner != 0 { w.nested = true }
        if not w.in_deref { w.bare += 1 }
        ## unchecked-ok: a node handle kept in a word vector, read back by `rename`
        h := unchecked bitcast(usize, e)
        if first_met(w, h) { w.values += 1; w.vs = vs; push_grow(w.vars, w.na, h) }
      } else { meet_hider(w, vs, vn) }
    }
    Expr::Call(cs, cl, nargs, ah) => {
      if is_closure(w, cs, cl) {
        if w.inner != 0 { w.nested = true }
        ## unchecked-ok: a node handle kept in a word vector, read back by `pass_at_calls`
        h := unchecked bitcast(usize, e)
        if first_met(w, h) { push_grow(w.calls, w.na, h) }
      } else { meet_hider(w, cs, cl) }
      meet_args(e, cs, cl, ah, w)
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
}
## Is `[s, s+n)` a variable that hides the closure here?
hides := fn(w : CaptWalk, s : usize, n : usize) -> bool {
  w.fl != 0 and str_at((w.src + s), n) == str_at((w.src + w.fs), w.fl) and not is_unhidden(w, s, n)
}
## Note a read of `[s, s+n)` when that is the variable that hides the closure here.
meet_hider := fn(in out w : CaptWalk, s : usize, n : usize) {
  if hides(w, s, n) { read_slot(w) }
}
## The arguments `ah` of the call `e` of `[cs, cs+cl)`.
meet_args := fn(e : ptr(Expr), cs : usize, cl : usize, ah : Option(ptr(mut Arg)), in out w : CaptWalk) {
  mut g := ah
  mut k : usize = 0
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        v := var_span(ga.e)
        ## unchecked-ok: a node's address, only compared
        if is_closure(w, v.s, v.n) and first_met(w, unchecked bitcast(usize, gq)) {
          w.args += 1
          w.hof = Option.Some(e)
          w.hs = cs
          w.hl = cl
          w.ap = k
        }
        if k == 0 and str_at((w.src + cs), cl) == "dyn_over" {
          w.dynamic = true
          t := addressed(ga.e)
          if is_closure(w, t.s, t.n) { w.erased = true }
        }
        k += 1
        g = ga.next
      }
      None => { break }
    }
  }
}
## The variable whose address `e` takes, or an empty span.
addressed := fn(e : ptr(Expr)) -> CSpan {
  match deref(e) {
    Expr::AddrOf(inner) => { var_span(inner) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { CSpan(s = 0, n = 0) }
  }
}
## The uses of the closure `[fs, fs+fl)` in the statements `head` behind the one that
## binds it, and in the trailing value `val`. What stands before that statement cannot mean the closure.
pub closure_uses := fn(head : Option(ptr(mut Stmt)), val : ptr(Expr), fs : usize, fl : usize, na : ptr(mut rt::Arena), src : ptr(u8)) -> CaptWalk {
  mut w := walk_new(Option.None, fs, fl, na, src)
  walk_stmts(head, w)
  walk_expr(val, w)
  w
}

## `closure_uses`, noting too of which captures `caps` a further declaration is read.
pub closure_uses_of := fn(head : Option(ptr(mut Stmt)), val : ptr(Expr), fs : usize, fl : usize, caps : rt::Vec, na : ptr(mut rt::Arena), src : ptr(u8)) -> CaptWalk {
  mut w := walk_new(Option.None, fs, fl, na, src)
  w.caps = caps
  walk_stmts(head, w)
  walk_expr(val, w)
  w
}

## The call `e`, naming `[cs, cs+cl)` and passing the captures `names` after the `nargs` arguments `ah` it has.
## The nodes are linked by `parser`'s setters.
append_args := fn(e : ptr(Expr), cs : usize, cl : usize, nargs : usize, ah : Option(ptr(mut Arg)), names : rt::Vec, na : ptr(mut rt::Arena)) {
  n := rt::vec_len(names) / 2
  mut chain : Option(ptr(mut Arg)) = Option.None
  mut k := n
  while k > 0 {
    k -= 1
    nm := name_at(names, k)
    chain = Option.Some(parser::gnode(na, Arg(e = parser::newnode(na, Expr.Var(nm.s, nm.n)), next = chain)))
  }
  mut first := ah
  match ah {
    Some(hq) => {
      mut last := hq
      loop {
        match deref(arg_p(last)).next { Some(nq) => { last = nq }; None => { break } }
      }
      parser::set_arg_next(na, last, chain)
    }
    None => { first = chain }
  }
  nc := Expr.Call(cs, cl, nargs + n, first)
  ## unchecked-ok: the AST arena owns the node; the in-place rewrite is the d_lift_expr idiom.
  deref(unchecked bitcast(ptr(mut Expr), e)) = nc
}
## Pass the captures `names` at the call `e`; a callee `[ns, ns+nl)` that is not empty replaces its own.
pass_at := fn(e : ptr(Expr), ns : usize, nl : usize, names : rt::Vec, na : ptr(mut rt::Arena)) {
  match deref(e) {
    Expr::Call(cs, cl, nargs, ah) => {
      if nl == 0 { append_args(e, cs, cl, nargs, ah, names, na) } else { append_args(e, ns, nl, nargs, ah, names, na) }
    }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { panic("captures: a use of a closure to pass its captures at is a call") }
  }
}
## Pass the captures at every direct call of the closure, by the name `f` when it has been given one.
pub pass_at_calls := fn(w : CaptWalk, f : CSpan, names : rt::Vec) {
  mut i : usize = 0
  while i < rt::vec_len(w.calls) {
    ## unchecked-ok: a node handle `meet_use` stored
    e := unchecked bitcast(ptr(Expr), rt::vec_get(w.calls, i))
    pass_at(e, f.s, f.n, names, w.na)
    i = i + 1
  }
}
## At the call the closure is handed to, call the clone `[ns, ns+nl)` and pass it the captures. Another call of
## the same function is left alone: it means the original.
pub pass_at_hof := fn(w : CaptWalk, ns : usize, nl : usize, names : rt::Vec) {
  match w.hof {
    Some(e) => { pass_at(e, ns, nl, names, w.na) }
    None => {}
  }
}

## ---- a name of its own ----
## The x86_64 path that does not go through the shared IR keeps one slot for a name in a whole function, so a
## variable an inner scope binds again is lost behind that scope. What the pass itself lets a function read there
## (the closure, its captures, the parameter a closure arrives in) takes a name nothing else has.
## `pre` stands before the name in its text, `num` makes it unique, `orig` is the name in the source it stands for.
fresh_name := fn(na : ptr(mut rt::Arena), src : ptr(u8), pre : str, stem : str, num : usize, orig : usize) -> CSpan {
  mut n : usize = 0
  ## unchecked-ok: the source base, which a synthesized name's span is relative to (`d_iterfor_name`)
  s := d_iterfor_name(na, unchecked bitcast(usize, src), pre, stem, num, ptr(mut n))
  ast::synth_origin_mark(s, orig)
  CSpan(s = s, n = n)
}
## Let the variable node `h` name `to`.
rename := fn(h : usize, to : CSpan) {
  nv := Expr.Var(to.s, to.n)
  ## unchecked-ok: a node handle the walk stored; the AST arena owns the node, rewritten in place as in `append_args`
  deref(unchecked bitcast(ptr(mut Expr), h)) = nv
}
## Has the name `[s, s+n)` of the function to be told from another variable the walk met, by a name of its own? Yes
## where one takes its slot. A variable of a `loop` used as a value takes none, and wasm finds that one only by a
## name the function has elsewhere too (`wat::name_local_index` answers the function's first local for any other), so
## then the name stays. Next to a payload alone wasm needs the two names apart.
is_clashing := fn(w : CaptWalk, s : usize, n : usize) -> bool {
  if names_have(w.flat, s, n, w.src) { return true }
  names_have(w.every, s, n, w.src) and not names_have(w.own_run, s, n, w.src)
}
## The name of the closure bound by the statement of the site. It gets one of its own, empty when it keeps the
## author's, if it clashes with another variable among its uses `u` (`is_clashing`). Where its own scope binds that
## name twice it keeps the author's, and sema refuses the second (Declarations §6.2).
pub closure_name := fn(t : ptr(Site), u : CaptWalk, fnpos : usize) -> CSpan {
  if u.again or site_binds(t, u.fs, u.fl) or not is_clashing(u, u.fs, u.fl) { return CSpan(s = 0, n = 0) }
  mut pre := ""
  if ast::local_is_mut(u.src, u.fs) { pre = "mut " }
  to := fresh_name(u.na, u.src, pre, "__clo", fnpos, u.fs)
  match deref(stmt_p(Stmt, deref(t).at)) {
    Stmt::Assign(ns, nl, v, nx) => {
      ns2 := Stmt.Assign(to.s, to.n, v, nx)
      deref(deref(t).at) = ns2
    }
    Stmt::While | Stmt::FieldAssign | Stmt::Return | Stmt::If | Stmt::Match | Stmt::For | Stmt::DerefAssign
      | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign | Stmt::Loop | Stmt::Break
      | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf | Stmt::CompFor | Stmt::CompMatch | Stmt::CompForRange
      | Stmt::Unchecked | Stmt::AllocWith => { panic("captures: a closure is bound by an assignment") }
  }
  mut i : usize = 0
  while i < rt::vec_len(u.vars) { rename(rt::vec_get(u.vars, i), to); i = i + 1 }
  to
}
## The same for parameter `k` of `ph`, which a closure arrives in and whose uses are `u`.
pub param_name := fn(ph : Option(ptr(mut Param)), k : usize, u : CaptWalk, fnpos : usize) -> CSpan {
  if not names_have(u.every, u.fs, u.fl, u.src) { return CSpan(s = 0, n = 0) }
  to := fresh_name(u.na, u.src, "", "__arg", fnpos, u.fs)
  mut p := ph
  mut i : usize = 0
  loop {
    match p {
      Some(pq) => {
        mut pm := deref(param_p(pq))
        p = pm.next
        if i == k {
          pm.ns = to.s
          pm.nl = to.n
          deref(pq) = pm
        }
        i += 1
      }
      None => { break }
    }
  }
  to
}

## ---- what a lambda captures ----
meet_free := fn(e : ptr(Expr), in out w : CaptWalk) {
  match deref(e) {
    Expr::Var(s, n) => {
      if is_unhidden(w, s, n) and not is_type_name(w, s, n) {
        ## unchecked-ok: a node handle kept in a word vector, read back by `own_names`
        push_grow(w.vars, w.na, unchecked bitcast(usize, e))
        push_name(w.free, w.na, s, n)
        if w.newly == 0 { push_name(w.seen, w.na, s, n) }
        if w.mixed != 0 { push_name(w.chosen, w.na, s, n) }
      }
    }
    Expr::Field(b, fs, fl) => { meet_base(b, w) }
    Expr::Index(b, ix) => { meet_base(b, w) }
    Expr::Slice(b, lo, hi) => { meet_base(b, w) }
    Expr::CompField(b, f) => { meet_base(b, w) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Try
      | Expr::FloatLit | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => {}
  }
}
## Does the free name `[s, s+n)` stand for a type here? In a type position a name is that of a type, unless the
## function around the lambda binds it: a type parameter, or a comptime value of the type.
is_type_name := fn(w : CaptWalk, s : usize, n : usize) -> bool {
  if not w.typed { return false }
  match w.site { Some(t) => { not site_binds(t, s, n) }; None => { true } }
}
meet_base := fn(b : ptr(Expr), in out w : CaptWalk) {
  v := var_span(b)
  if v.n != 0 and is_unhidden(w, v.s, v.n) { push_name(w.bases, w.na, v.s, v.n) }
}
## What binds a name where the lambda of a site stands: a statement before it at the top level of the function (a
## block there has ended), or a parameter.
Bound := struct { stmt : Option(ptr(mut Stmt)), param : Option(ptr(mut Param)) }
bound_at := fn(t : ptr(Site), s : usize, n : usize) -> Bound {
  src := deref(t).src
  at := deref(t).at
  mut r := Bound(stmt = Option.None, param = Option.None)
  mut st := deref(t).body
  loop {
    match st {
      Some(sq) => {
        if sq == at { break }
        nm := assigned(sq)
        if nm.n != 0 and str_at((src + nm.s), nm.n) == str_at((src + s), n) and not ast::assign_is_reassign(src, nm.s, nm.n) { r.stmt = Option.Some(sq) }
        st = stmt_next(sq)
      }
      None => { break }
    }
  }
  mut p := deref(t).eph
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if str_at((src + pm.ns), pm.nl) == str_at((src + s), n) { r.param = Option.Some(pq) }
        p = pm.next
      }
      None => { break }
    }
  }
  r
}
is_bound := fn(b : Bound) -> bool {
  match b.stmt { Some(q) => { return true }; None => {} }
  match b.param { Some(q) => { return true }; None => {} }
  false
}
## Does the function of the site bind `[s, s+n)` where its lambda stands?
pub site_binds := fn(t : ptr(Site), s : usize, n : usize) -> bool { is_bound(bound_at(t, s, n)) }
## The name the statement `h` binds or assigns, empty when it is no `Stmt::Assign`.
assigned := fn(h : ptr(mut Stmt)) -> CSpan {
  match deref(stmt_p(Stmt, h)) {
    Stmt::Assign(ns, nl, v, nx) => { CSpan(s = ns, n = nl) }
    Stmt::While | Stmt::FieldAssign | Stmt::Return | Stmt::If | Stmt::Match | Stmt::For | Stmt::DerefAssign
      | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign | Stmt::Loop | Stmt::Break
      | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf | Stmt::CompFor | Stmt::CompMatch | Stmt::CompForRange
      | Stmt::Unchecked | Stmt::AllocWith => { CSpan(s = 0, n = 0) }
  }
}
## Is the free name `[s, s+n)` a variable of the function around the lambda? A name that function does not bind is
## a module's own or one of the prelude's namespaces (`target.arch`, `verify.checked`); any other stands for a
## capture too, which sema then refuses as unbound where the closure is built.
is_captured := fn(t : ptr(Site), s : usize, n : usize) -> bool {
  if site_binds(t, s, n) { return true }
  src := deref(t).src
  if d_is_topdecl(s, n, deref(t).decls, src) { return false }
  nm := str_at((src + s), n)
  not (nm == "target" or nm == "Arch" or nm == "verify" or nm == "Ordering")
}
pub Captures := struct {
  names : rt::Vec,
  ## those of them the capture pass once did not find: the program was refused, so nothing depends on how they are
  ## passed, and one whose type is not shown is refused still (`unshown`)
  found : rt::Vec,
  ## those of `found` a named call of an overload set with a generic member reads
  mixed : rt::Vec,
  ## the free variable nodes of the body, and the names of captures that clash with a variable of it (`is_clashing`)
  vars : rt::Vec, bound : rt::Vec,
  ## the captures of a type not known a `.field`, `[index]` or slice is read from
  untyped : rt::Vec,
  ## the captures a `.field`, `[index]` or slice is read from
  parts : rt::Vec,
  ## the captures a use of which reads the variable as a whole
  whole : rt::Vec,
  ## the body has a `comptime for` or `comptime match`
  unrolled : bool,
}
## How many times the name `c` is in `v`.
times_in := fn(v : rt::Vec, c : CSpan, src : ptr(u8)) -> usize {
  mut r : usize = 0
  for i in 0..(rt::vec_len(v) / 2) {
    x := name_at(v, i)
    if str_at((src + x.s), x.n) == str_at((src + c.s), c.n) { r += 1 }
  }
  r
}
## What the lambda of the site captures, whose parameters are `ph` and whose body is `bh` and the value `val`.
pub lambda_captures := fn(t : ptr(Site), ph : Option(ptr(mut Param)), bh : Option(ptr(mut Stmt)), val : ptr(Expr)) -> Captures {
  na := deref(t).na
  src := deref(t).src
  none := rt::vec_cap(deref(na), 0)
  mut w := walk_new(Option.Some(t), 0, 0, na, src)
  bind_params(ph, w)
  walk_stmts(bh, w)
  walk_expr(val, w)
  mut r := Captures(names = none, found = none, mixed = none, vars = w.vars, bound = none, untyped = none, parts = none, whole = none, unrolled = w.unrolled)
  mut i : usize = 0
  while i < rt::vec_len(w.free) {
    c := name_at(w.free, i / 2)
    if not names_have(r.names, c.s, c.n, src) and is_captured(t, c.s, c.n) {
      push_name(r.names, na, c.s, c.n)
      if not names_have(w.seen, c.s, c.n, src) or names_have(w.mine, c.s, c.n, src) {
        push_name(r.found, na, c.s, c.n)
        if names_have(w.chosen, c.s, c.n, src) { push_name(r.mixed, na, c.s, c.n) }
      }
      if is_clashing(w, c.s, c.n) { push_name(r.bound, na, c.s, c.n) }
    }
    i = i + 2
  }
  i = 0
  while i < rt::vec_len(w.bases) {
    c := name_at(w.bases, i / 2)
    if is_captured(t, c.s, c.n) { push_name(r.parts, na, c.s, c.n) }
    i = i + 2
  }
  for k in 0..(rt::vec_len(r.names) / 2) {
    c := name_at(r.names, k)
    if times_in(w.free, c, src) > times_in(w.bases, c, src) { push_name(r.whole, na, c.s, c.n) }
  }
  at := Site(at = deref(t).at, body = deref(t).body, eph = deref(t).eph, decls = deref(t).decls, na = na, src = src, found = r.found, parts = r.parts, whole = r.whole, val = deref(t).val)
  for k in 0..(rt::vec_len(r.parts) / 2) {
    c := name_at(r.parts, k)
    if local_type(t, c.s, c.n).n == 0 and not shows_parts(t, c.s, c.n) and not (is_kept(ptr(at), c.s, c.n) and others_type(t, c.s, c.n).n != 0) { push_name(r.untyped, na, c.s, c.n) }
  }
  r
}
## What the lifted body calls each capture: the author's name, or one of its own where a scope of the body binds that
## again and so takes its slot (`closure_name`).
pub own_names := fn(c : Captures, fnpos : usize, na : ptr(mut rt::Arena), src : ptr(u8)) -> rt::Vec {
  n := rt::vec_len(c.names) / 2
  mut own := rt::vec_cap(deref(na), n * 2)
  for k in 0..n {
    nm := name_at(c.names, k)
    if names_have(c.bound, nm.s, nm.n, src) {
      to := body_name(na, src, fnpos * 32 + k, nm)
      mut i : usize = 0
      while i < rt::vec_len(c.vars) {
        ## unchecked-ok: a node handle `meet_free` stored
        v := var_span(unchecked bitcast(ptr(Expr), rt::vec_get(c.vars, i)))
        if str_at((src + v.s), v.n) == str_at((src + nm.s), nm.n) { rename(rt::vec_get(c.vars, i), body_name(na, src, fnpos * 32 + k, v)) }
        i = i + 1
      }
      push_name(own, na, to.s, to.n)
    } else {
      push_name(own, na, nm.s, nm.n)
    }
  }
  own
}
## The name `__own<num>` in the place of `v`, for each occurrence in a text of its own (`own_name`).
body_name := fn(na : ptr(mut rt::Arena), src : ptr(u8), num : usize, v : CSpan) -> CSpan {
  was := ast::synth_stands_for(v.s, v.n)
  to := fresh_name(na, src, "", "__own", num, was.s)
  ast::synth_for_mark(to.s, was.s, was.n)
  to
}
## The aggregate or written type of the local `[s, s+n)` visible at the site, empty when it has none.
local_type := fn(t : ptr(Site), s : usize, n : usize) -> CSpan {
  src := deref(t).src
  b : Bound = bound_at(t, s, n)
  match b.stmt {
    Some(q) => {
      ty := d_assign_type_span(q, deref(t).decls, src)
      if ty.n != 0 { return ty }
    }
    None => { if is_bound(b) { return CSpan(s = 0, n = 0) } }
  }
  ## The declaration does not tell, but an assignment to the variable may. Any assignment to the name is one to the
  ## variable when the function binds the name once.
  ty := d_local_type_span(deref(t).body, s, n, deref(t).decls, deref(t).na, src)
  if ty.n == 0 { return ty }
  w : CaptWalk = closure_uses(deref(t).body, unchecked bitcast(ptr(Expr), 0), s, n, deref(t).na, src)   ## null-ok: no trailing value
  mut found : usize = 0
  mut i : usize = 0
  while i < rt::vec_len(w.every) {
    c := name_at(w.every, i / 2)
    if str_at((src + c.s), c.n) == str_at((src + s), n) { found += 1 }
    i = i + 2
  }
  if found > 1 { return CSpan(s = 0, n = 0) }
  ty
}
## The initializer of the variable the capture `[s, s+n)` means, where its declaration writes no type.
inferred := fn(t : ptr(Site), s : usize, n : usize) -> Option(ptr(Expr)) {
  b : Bound = bound_at(t, s, n)
  match b.stmt {
    Some(q) => {
      match deref(stmt_p(Stmt, q)) {
        Stmt::Assign(ns, nl, v, _nx) => { if not ast::decl_is_annotated(deref(t).src, ns, nl) { return Option(ptr(Expr)).Some(v) } }
        Stmt::While | Stmt::FieldAssign | Stmt::Return | Stmt::If | Stmt::Match | Stmt::For
          | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign
          | Stmt::Loop | Stmt::Break | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf | Stmt::CompFor
          | Stmt::CompMatch | Stmt::CompForRange | Stmt::Unchecked | Stmt::AllocWith => {}
      }
    }
    None => {}
  }
  Option(ptr(Expr)).None
}
## The type of a capture whose declaration writes none, 0/0 where its initializer does not show one.
shown_type := fn(t : ptr(Site), s : usize, n : usize) -> CSpan {
  v : Option(ptr(Expr)) = inferred(t, s, n)
  match v { Some(e) => { held_type(e, names_here(t)) }; None => { CSpan(s = 0, n = 0) } }
}
## The type of a variable initialized with `e`, 0/0 where that is not certain. An array or a tuple that is no literal is
## not: the emitters do not know the layout of a variable that is a copy of one, and crash where its parts are read.
held_type := fn(e : ptr(Expr), at : nmc::Names) -> CSpan {
  ty := scalar_type(nmc::nc_value_type(e, at), at)
  r := stands_for(ty, at)
  c := str_at((at.src + r.s), 1)
  if ty.n != 0 and (c == "[" or c == "(") { return CSpan(s = 0, n = 0) }
  ty
}
## Is a value of the type `ty` neither a float nor a `str`, which an untyped parameter does not hold?
is_one_word := fn(ty : CSpan, at : nmc::Names) -> bool {
  l : CaptLayout = type_layout(ty, at)
  match l {
    CaptLayout::LayFloat => { false }
    CaptLayout::LayStr => { false }
    CaptLayout::LayWord => { true }
    CaptLayout::LayNamed(_t) => { true }
    CaptLayout::LayOpen(_t) => { true }
    CaptLayout::LayUnshown => { true }
  }
}
is_pointer := fn(ty : CSpan, at : nmc::Names) -> bool {
  r := stands_for(ty, at)
  ## a parameter's type is spelled without the pointee (`nmc::nc_param_type`)
  str_at((at.src + r.s), r.n) == "ptr" or r.n > 4 and str_at((at.src + r.s), 4) == "ptr("
}
## An integer type for the capture `[s, s+n)` whose own declaration shows none (a pointer, the payload of a `match`),
## taken from another declaration of the author's name in the function, 0/0 for none. The twins build no call of a lambda
## with an untyped parameter, and the parameter always had the type written there last. A narrower one than a word may
## not hold the value.
lent_type := fn(t : ptr(Site), s : usize, n : usize) -> CSpan {
  at := names_here(t)
  ty := others_type(t, s, n)
  l : CaptLayout = type_layout(ty, at)
  if not is_word(l) { return CSpan(s = 0, n = 0) }
  if word_bytes(ty, at) == 8 { return ty }
  r := stands_for(ty, at)
  if lower_layout::scalar_name_is_signed(at.src, r.s, r.n) { return nmc::nc_spelled("i64", at) }
  nmc::nc_spelled("u64", at)
}
## How many bytes a value of the integer type `ty` takes; 8 for another type.
word_bytes := fn(ty : CSpan, at : nmc::Names) -> usize {
  r := stands_for(ty, at)
  k : nmc::Kind = nmc::nc_type_kind(r.s, r.n, at, 0)
  match k {
    nmc::Kind::KInt(b, _g) => { b }
    nmc::Kind::KBool => { 1 }
    nmc::Kind::KNone | nmc::Kind::KLit | nmc::Kind::KFloat | nmc::Kind::KWord | nmc::Kind::KView | nmc::Kind::KType
      | nmc::Kind::KElems => { 8 }
  }
}
## ---- the type the declaration of a captured variable shows, where it writes none ----
## The type of a value, `ty.n == 0` where nothing read here shows it. `free`: it is a number, or made of numbers, that
## nothing gives a type but the default of its literal (Types §9.1), so it is passed with `ast::synth_free_mark`.
## `below_zero`: not each of these is known to be 0 or more. `built`: an array or a tuple.
## `len`: how many elements the array has.
OwnType := struct { ty : CSpan, free : bool, below_zero : bool, built : bool, len : usize }
own_none := fn() -> OwnType { OwnType(ty = CSpan(s = 0, n = 0), free = false, below_zero = false, built = false, len = 0) }
own_built := fn(ty : CSpan, free : bool, below_zero : bool, len : usize) -> OwnType {
  OwnType(ty = ty, free = free, below_zero = below_zero, built = true, len = len)
}
## The text `x`, as a type that is not in the source.
spelled := fn(x : str, at : nmc::Names) -> CSpan {
  mut sb := rt::strbuf(deref(at.na), x.len + 8)
  n := rt::push_str(sb, x)
  ## unchecked-ok: the source base, which a synthesized name's span is relative to (`d_iterfor_lit`)
  CSpan(s = unchecked (bitcast(usize, rt::strbuf_base(sb)) - bitcast(usize, at.src)), n = n)
}
is_i64 := fn(ty : CSpan, at : nmc::Names) -> bool { str_at((at.src + ty.s), ty.n) == "i64" }
## The type of the initializer `e` of a variable of the site's function.
value_own := fn(t : ptr(Site), e : ptr(Expr), depth : usize) -> OwnType {
  if depth > 8 { return own_none() }
  at := names_here(t)
  match deref(e) {
    Expr::ArrayLit(_n, h) => { return built_own(t, h, depth) }
    Expr::Slice(b, _lo, _hi) => {
      mut o := own_none()
      match deref(b) {
        ## the slice points into the variable, whose elements lie as its own literal put them
        Expr::Var(s, n) => { v : Option(ptr(Expr)) = inferred(t, s, n) ; match v { Some(x) => { o = value_own(t, x, depth + 1) ; if not o.built { return own_none() } }; None => {} } }
        Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
          | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try
          | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
          | Expr::Bitcast | Expr::Loop => { o = value_own(t, b, depth + 1) }
      }
      mut it := slice_type(e, at)
      if it.n != 0 {
        if not is_view_of(it, nmc::nc_item_in(it, at), at) { return own_none() }
        return OwnType(ty = it, free = false, below_zero = false, built = false, len = 0)
      }
      if not o.built or str_at((at.src + o.ty.s), 1) != "[" { return own_none() }
      it = nmc::nc_item_in(o.ty, at)
      if it.n == 0 { return own_none() }
      view := around("Slice(", it, ")", at)
      return OwnType(ty = view, free = o.free, below_zero = true, built = false, len = 0)
    }
    Expr::Var(s, n) => {
      v : Option(ptr(Expr)) = inferred(t, s, n)
      match v {
        Some(x) => {
          mut o : OwnType = value_own(t, x, depth + 1)
          ## the emitters do not know the layout of an array or a tuple read from a variable
          if o.built { return own_none() }
          ## the variable may hold another value by now than the one it was declared with
          if varies(t, s, n) and may_be_below(t, s, n) { o.below_zero = true }
          return o
        }
        None => {}
      }
    }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => {}
  }
  mut ty := held_type(e, at)
  ## the literal or the result of a generic type, whose arguments are not read
  if ty.n == 0 { ty = d_lit_type_span(e, at.src) }
  if ty.n == 0 { ty = d_call_ret_type_span(e, at.decls, at.src) }
  if ty.n == 0 { return own_none() }
  OwnType(ty = ty, free = is_i64(ty, at), below_zero = not is_from_zero(e, CSpan(s = 0, n = 0), at.src), built = false, len = 0)
}
## Can a parameter have the type `view`, a slice of `item`? A program that writes `Slice` nowhere is compiled without the
## library's `Slice`, and the x86_64 emitter then reads only a slice of whole words, `str`, structs or enums.
is_view_of := fn(view : CSpan, item : CSpan, at : nmc::Names) -> bool {
  mut dv := at.decls
  h := lower_layout::base_type_name(at.src, view.s, view.n)
  if lower_layout::struct_decl_of(ptr(dv), at.src, h.s, h.n) >= 0 { return true }
  if lower_layout::struct_decl_of(ptr(dv), at.src, item.s, item.n) >= 0 { return true }
  if lower_layout::enum_decl_of(ptr(dv), at.src, item.s, item.n) >= 0 { return true }
  t := str_at((at.src + item.s), item.n)
  t == "u64" or t == "usize" or t == "i64" or t == "isize" or t == "f64" or t == "str"
}
## Is `e` a number the source writes as 0 or more, or made of such ones and of the variable `own`?
is_from_zero := fn(e : ptr(Expr), own : CSpan, src : ptr(u8)) -> bool {
  match deref(e) {
    Expr::Num(v, _s, _n) => { v >= 0 }
    ## of the operators only `-` takes two numbers of 0 or more below it
    Expr::Bin(op, l, r) => { op != 17 and is_from_zero(l, own, src) and is_from_zero(r, own, src) }
    Expr::Var(s, n) => { own.n != 0 and str_at((src + s), n) == str_at((src + own.s), own.n) }
    ## an array or a tuple of such ones
    Expr::ArrayLit(_n, h) => {
      mut g : Option(ptr(mut Arg)) = h
      loop {
        match g {
          Some(gq) => { ga := deref(arg_p(gq)) ; if not is_from_zero(ga.e, own, src) { return false } ; g = ga.next }
          None => { return true }
        }
      }
      true
    }
    Expr::BoolLit | Expr::If | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field
      | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::Index | Expr::Try
      | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::Lambda | Expr::FnRef
      | Expr::Bitcast | Expr::Loop => { false }
  }
}
around := fn(a : str, ty : CSpan, b : str, at : nmc::Names) -> CSpan {
  mut sb := rt::strbuf(deref(at.na), a.len + ty.n + b.len + 8)
  rt::push_str(sb, a)
  rt::push_str(sb, str_at((at.src + ty.s), ty.n))
  n := rt::push_str(sb, b)
  spelled(rt::strbuf_base(sb).str_at(n), at)
}
## Is `ty` an integer or a float of a whole word? A literal gives each of its elements a word, and `[u8; 2]` or
## `(u8, u64)` written on a parameter a narrow one less, so only a literal of whole words has the type it seems to.
fills_word := fn(ty : CSpan, at : nmc::Names) -> bool {
  r := stands_for(ty, at)
  is_scalar(ty, at) and word_bytes(ty, at) == 8 and str_at((at.src + r.s), r.n) != "f32"
}
## The type `[T; N]` or `(A, B)` of the literal of the elements `h`. The elements of an array have one type, which one
## that has a type gives the numbers. An element that is no whole word (`fills_word`) shows none here.
built_own := fn(t : ptr(Site), h : Option(ptr(mut Arg)), depth : usize) -> OwnType {
  at := names_here(t)
  square : bool = sema::sema_arraylit_is_array(h, at.src)
  mut sb := rt::strbuf(deref(at.na), 4096)
  rt::push_str(sb, "(")
  mut one := own_none()
  mut free := false
  mut below := false
  mut cnt : usize = 0
  mut g : Option(ptr(mut Arg)) = h
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        o : OwnType = value_own(t, ga.e, depth + 1)
        if o.ty.n == 0 or o.built or not fills_word(o.ty, at) or rt::buf_len(sb) + o.ty.n > 4000 { return own_none() }
        if cnt != 0 { rt::push_str(sb, ", ") }
        rt::push_str(sb, str_at((at.src + o.ty.s), o.ty.n))
        if o.free { free = true }
        if o.free and o.below_zero { below = true }
        if cnt == 0 or one.free and not o.free { one = o }
        cnt += 1
        g = ga.next
      }
      None => { break }
    }
  }
  if cnt == 0 { return own_none() }
  if not square {
    n := rt::push_str(sb, ")")
    return own_built(spelled(rt::strbuf_base(sb).str_at(n), at), free, below, 0)
  }
  mut sl := rt::strbuf(deref(at.na), 32)
  rt::push_str(sl, "; ")
  rt::push_int(sl, i64(cnt))
  m := rt::push_str(sl, "]")
  own_built(around("[", one.ty, rt::strbuf_base(sl).str_at(m), at), one.free, below, cnt)
}
## The type of the value of the captured variable `[s, s+n)`, whose declaration writes none.
own_type := fn(t : ptr(Site), s : usize, n : usize) -> OwnType {
  v : Option(ptr(Expr)) = inferred(t, s, n)
  match v {
    Some(e) => {
      mut o : OwnType = value_own(t, e, 0)
      ## what it was declared with is not what it may hold by now
      if varies(t, s, n) and may_be_below(t, s, n) { o.below_zero = true }
      o
    }
    None => { own_none() }
  }
}
## May a value written to the numbers of the variable `[s, s+n)` behind its declaration be below zero?
may_be_below := fn(t : ptr(Site), s : usize, n : usize) -> bool {
  src := deref(t).src
  b : Bound = bound_at(t, s, n)
  match b.stmt {
    Some(q) => {
      u : CaptWalk = writes_of(t, stmt_next(q), deref(t).val, s, n)
      if u.aimed { return true }
      for i in 0..rt::vec_len(u.given) {
        ## unchecked-ok: a node handle `give` stored
        if not is_from_zero(unchecked bitcast(ptr(Expr), rt::vec_get(u.given, i)), CSpan(s = s, n = n), src) { return true }
      }
      false
    }
    None => { true }
  }
}
## The type another declaration of the author's name in the function has. Main always gave the parameter the last of
## these, and none where there is none; there nothing has to tell the two variables apart, and the parameter is a word.
others_type := fn(t : ptr(Site), s : usize, n : usize) -> CSpan {
  was := ast::synth_stands_for(s, n)
  d_local_type_span(deref(t).body, was.s, was.n, deref(t).decls, deref(t).na, deref(t).src)
}
## Is the captured array, slice, tuple or `str` one whose type its declaration shows, and hidden by a variable that has
## a type? Only then its parts can be read without a type written: the parameter gets its type (`capture_type`).
shows_parts := fn(t : ptr(Site), s : usize, n : usize) -> bool {
  if others_type(t, s, n).n == 0 { return false }
  ty := known_type(t, s, n)
  ty.n != 0 and not is_scalar(ty, names_here(t))
}
## ---- the captures the pass does not touch ----
## A renamed or copied capture must keep the type and the layout of its own declaration, so what is not known for certain
## keeps its name, is not copied, and is passed with the type main gave it (`main_type`).
## The type the declaration of the captured variable writes or shows, 0/0 where it is not certain.
known_type := fn(t : ptr(Site), s : usize, n : usize) -> CSpan {
  b : Bound = bound_at(t, s, n)
  match b.stmt {
    Some(q) => {
      ty := d_assign_type_span(q, deref(t).decls, deref(t).src)
      if ty.n != 0 { return ty }
      o : OwnType = own_type(t, s, n)
      return o.ty
    }
    None => {}
  }
  match b.param { Some(pq) => { nmc::nc_param_type(deref(param_p(pq)), deref(t).src) }; None => { CSpan(s = 0, n = 0) } }
}
is_many := fn(ty : CSpan, at : nmc::Names) -> bool {
  r := stands_for(ty, at)
  c := str_at((at.src + r.s), 1)
  ty.n != 0 and (c == "[" or c == "(")
}
## Is the variable `[s, s+n)`, whose type `known_type` does not tell, an array or a tuple all the same?
seems_many := fn(t : ptr(Site), s : usize, n : usize) -> bool {
  at := names_here(t)
  v : Option(ptr(Expr)) = inferred(t, s, n)
  match v {
    Some(e) => {
      if is_many(nmc::nc_value_type(e, at), at) { return true }
      k : nmc::Kind = nmc::nc_kind(e, at, 0)
      match k {
        nmc::Kind::KElems(_h, _g, _s, _n) => { true }
        nmc::Kind::KNone | nmc::Kind::KLit | nmc::Kind::KInt | nmc::Kind::KBool | nmc::Kind::KFloat | nmc::Kind::KWord
          | nmc::Kind::KView | nmc::Kind::KType => { false }
      }
    }
    None => { false }
  }
}
## Is each element of the array or tuple type `ty` a whole word or a `bool`? Those of the others lie in a literal, in a
## copy and in a parameter in different ways.
fits_words := fn(ty : CSpan, at : nmc::Names) -> bool {
  r := stands_for(ty, at)
  if not is_many(ty, at) { return false }
  mut i : usize = 0
  loop {
    e := nmc::nc_elem_type(at.src, r.s, r.n, i)
    if e.n == 0 { return i != 0 }
    l := stands_for(e, at)
    if not fills_word(e, at) and str_at((at.src + l.s), l.n) != "bool" { return false }
    i += 1
    ## an array has one type for all of its elements
    if str_at((at.src + r.s), 1) == "[" { return true }
  }
  false
}
## The writes of the variable `[s, s+n)` in the statements `head` and the value `val` of the function of the site.
writes_of := fn(t : ptr(Site), head : Option(ptr(mut Stmt)), val : ptr(Expr), s : usize, n : usize) -> CaptWalk {
  mut w := walk_new(Option.None, s, n, deref(t).na, deref(t).src)
  w.asks = Option.Some(t)
  walk_stmts(head, w)
  walk_expr(val, w)
  w
}
## Is the captured variable `[s, s+n)` written again, or may it be, behind the closure? A write made before is in the
## value the closure is made with, but an address taken there may still be used behind it.
is_changed := fn(t : ptr(Site), s : usize, n : usize) -> bool {
  if not varies(t, s, n) { return false }
  u : CaptWalk = writes_of(t, stmt_next(deref(t).at), deref(t).val, s, n)
  if u.aimed or rt::vec_len(u.given) != 0 or rt::vec_len(u.sets) != 0 { return true }
  b : Bound = bound_at(t, s, n)
  mut st := deref(t).body
  match b.stmt { Some(q) => { st = stmt_next(q) }; None => {} }
  mut w := walk_new(Option.None, s, n, deref(t).na, deref(t).src)
  w.asks = Option.Some(t)
  w.early = true
  w.stop = Option.Some(deref(t).at)
  walk_stmts(st, w)
  w.aimed or not all_keep_none(t, w)
}
## The place whose address `e` takes, if it takes one.
address_of := fn(e : ptr(Expr)) -> Option(ptr(Expr)) {
  match deref(e) {
    Expr::AddrOf(inner) => { Option.Some(inner) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::Deref | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { Option.None }
  }
}
## The pointer the place `e` is reached through, else `e` itself.
pointee := fn(e : ptr(Expr)) -> ptr(Expr) {
  match deref(e) {
    Expr::Deref(p) => { p }
    Expr::Field(b, _fs, _fl) => { pointee(b) }
    Expr::Index(b, _ix) => { pointee(b) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::EnumLit | Expr::AddrOf | Expr::StrLit | Expr::ArrayLit
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { e }
  }
}
## Is the pointer the statement `sq` binds only dereferenced before the closure, and not named from it on? In a
## function called before the closure (`site_in`), that is up to its end.
only_pointed := fn(t : ptr(Site), in out from : CaptWalk, sq : ptr(mut Stmt)) -> bool {
  p := assigned(sq)
  if ast::assign_is_reassign(deref(t).src, p.s, p.n) { return false }
  mut w := walk_new(Option.None, p.s, p.n, deref(t).na, deref(t).src)
  w.asks = Option.Some(t)
  w.early = true
  w.through = true
  w.asked = from.asked
  ## null-ok: `site_in` has no statement to stop at
  whole := unchecked bitcast(usize, deref(t).at) == 0
  if not whole { w.stop = Option.Some(deref(t).at) }
  walk_stmts(stmt_next(sq), w)
  if whole { walk_expr(deref(t).val, w) }
  from.asked = w.asked
  if whole { return gets_nowhere(w) }
  if not gets_nowhere(w) { return false }
  u : CaptWalk = closure_uses(Option.Some(deref(t).at), deref(t).val, p.s, p.n, deref(t).na, deref(t).src)
  rt::vec_len(u.vars) == 0 and rt::vec_len(u.calls) == 0 and rt::vec_len(u.sets) == 0
}
## Did the walk `w` for a pointer (`through`) meet nothing that keeps it?
gets_nowhere := fn(w : CaptWalk) -> bool { w.bare == 0 and not w.nested and rt::vec_len(w.calls) == 0 and rt::vec_len(w.sets) == 0 }
## The function with the parameters `ph`, the statements `body` and the value `val`, as a site that stands behind all.
site_in := fn(t : ptr(Site), body : Option(ptr(mut Stmt)), ph : Option(ptr(mut Param)), val : ptr(Expr)) -> Site {
  ## null-ok: no statement of the function is the one looked for
  Site(at = unchecked bitcast(ptr(mut Stmt), 0), body = body, eph = ph, decls = deref(t).decls, na = deref(t).na, src = deref(t).src, found = deref(t).found, parts = deref(t).parts, whole = deref(t).whole, val = val)
}
args_len := fn(ah : Option(ptr(mut Arg))) -> usize {
  mut n : usize = 0
  mut g := ah
  loop { match g { Some(gq) => { n += 1; g = deref(arg_p(gq)).next }; None => { return n } } }
  n
}
param_at := fn(ph : Option(ptr(mut Param)), k : usize) -> Option(ptr(mut Param)) {
  mut p := ph
  mut i : usize = 0
  loop {
    match p {
      Some(pq) => { if i == k { return p } ; i += 1 ; p = deref(param_p(pq)).next }
      None => { return Option.None }
    }
  }
  Option.None
}

## ---- which function a call runs ----
## The call at the node `e` of the name `[cs, cs+cl)` with the arguments `ah`. `named`: it is still written
## `f(b = x)`, as in a body the driver has not come to yet, or is a struct literal.
CalledAt := struct { e : ptr(Expr), cs : usize, cl : usize, ah : Option(ptr(mut Arg)), named : bool }
## How the function a call runs takes its arguments: `fits` them, with its type parameters left out (`open`), and with
## its allocator, the parameter `elided` - 1, left out (Functions §5.5).
Taking := struct { fits : bool, open : bool, elided : usize }
is_type_param := fn(pm : Param, src : ptr(u8)) -> bool { str_at((src + pm.ts), pm.tl) == "type" }
## Is `e` a value, and not a type, where a call may pass either?
is_value := fn(e : ptr(Expr), at : nmc::Names) -> bool {
  match address_of(e) { Some(_x) => { return true }; None => {} }
  nmc::nc_value_type(e, at).n != 0 or nmc::nc_is_literal(e, at)
}
taking := fn(d : Decl, c : CalledAt, at : nmc::Names) -> Taking {
  mut r := Taking(fits = true, open = false, elided = 0)
  if c.named { return r }
  n := args_len(c.ah)
  mut types : usize = 0
  mut need : usize = 0
  mut all : usize = 0
  mut rest := false
  mut p := d.params_head
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        all += 1
        if nmc::nc_is_rest(pm, at.src) { rest = true }
        else if is_type_param(pm, at.src) { types += 1 }
        else if not ast::param_has_default(pm, at.src) { need += 1 }
        p = pm.next
      }
      None => { break }
    }
  }
  match c.ah { Some(gq) => { r.open = types != 0 and is_value(deref(arg_p(gq)).e, at) }; None => {} }
  if rest { return r }
  mut has := n
  if r.open { has += types }
  if has > all { r.fits = false }
  if has < need + types {
    k := d_arena_param_of(d, at.src)
    if k >= 0 and has + 1 >= need + types { r.elided = usize(k) + 1 } else { r.fits = false }
  }
  r
}
## The parameter of `d` that takes argument `k` of the call `c`.
param_for := fn(d : Decl, c : CalledAt, k : usize, at : nmc::Names) -> Option(ptr(mut Param)) {
  if c.named {
    wr := nmc::nc_written(c.cs, c.ah, at.na)
    e := d_arg_e_at(c.ah, k, at.na)
    for j in 0..nmc::nc_written_len(wr) {
      ## unchecked-ok: two nodes' addresses, only compared
      if unchecked bitcast(usize, nmc::nc_written_value(wr, j)) == unchecked bitcast(usize, e) {
        nm := nmc::nc_written_name(wr, j)
        for q in 0..d.arity {
          pm := nmc::nc_param_of(d, q)
          if str_at((at.src + pm.ns), pm.nl) == str_at((at.src + nm.s), nm.n) { return param_at(d.params_head, q) }
        }
      }
    }
    return Option.None
  }
  h : Taking = taking(d, c, at)
  mut p := d.params_head
  mut i : usize = 0
  mut q : usize = 0
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        q += 1
        if not (h.open and is_type_param(pm, at.src)) and h.elided != q {
          if i == k { return p }
          i += 1
        }
        p = pm.next
      }
      None => { return Option.None }
    }
  }
  Option.None
}
## How sure it is that a value of the type `a` is one of the type `b`: 2 when they are one type, 1 when that is not
## known, 0 when they are two.
same_type := fn(a : CSpan, b : CSpan, at : nmc::Names) -> usize {
  mut dv := at.decls
  if a.n == 0 or b.n == 0 { return 1 }
  x := lower_layout::targ_unalias(ptr(dv), at.src, a.s, a.n)
  y := lower_layout::targ_unalias(ptr(dv), at.src, b.s, b.n)
  xt := str_at((at.src + x.s), x.n)
  yt := str_at((at.src + y.s), y.n)
  if xt == yt or word_name(xt) == word_name(yt) { return 2 }
  xc := str_at((at.src + x.s), 1)
  yc := str_at((at.src + y.s), 1)
  if xc == "[" or xc == "(" or yc == "[" or yc == "(" {
    if xc != yc { return if xc == "[" and is_known(CSpan(s = y.s, n = y.n), at) and str_at((at.src + y.s), y.n) != "str" and lower_layout::base_type_name(at.src, y.s, y.n).n == y.n { 0 } else { 1 } }
    if xc == "(" { return 1 }
    return same_type(nmc::nc_item_in(CSpan(s = x.s, n = x.n), at), nmc::nc_item_in(CSpan(s = y.s, n = y.n), at), at)
  }
  xh := lower_layout::base_type_name(at.src, x.s, x.n)
  yh := lower_layout::base_type_name(at.src, y.s, y.n)
  if not is_known(CSpan(s = x.s, n = x.n), at) or not is_known(CSpan(s = y.s, n = y.n), at) { return 1 }
  if str_at((at.src + xh.s), xh.n) == str_at((at.src + yh.s), yh.n) { return 1 }
  ## a type written with its path
  sx := lower_layout::struct_decl_of(ptr(dv), at.src, xh.s, xh.n)
  if sx >= 0 and sx == lower_layout::struct_decl_of(ptr(dv), at.src, yh.s, yh.n) { return 1 }
  ex := lower_layout::enum_decl_of(ptr(dv), at.src, xh.s, xh.n)
  if ex >= 0 and ex == lower_layout::enum_decl_of(ptr(dv), at.src, yh.s, yh.n) { return 1 }
  0
}
word_name := fn(t : str) -> str {
  if t == "usize" { return "u64" }
  if t == "isize" { return "i64" }
  t
}
## Does the type written `ty` name a built-in type or a declared one, and not a type parameter?
is_known := fn(ty : CSpan, at : nmc::Names) -> bool {
  mut dv := at.decls
  if is_scalar(ty, at) or is_pointer(ty, at) or str_at((at.src + ty.s), ty.n) == "str" { return true }
  h := lower_layout::base_type_name(at.src, ty.s, ty.n)
  lower_layout::struct_decl_of(ptr(dv), at.src, h.s, h.n) >= 0 or lower_layout::enum_decl_of(ptr(dv), at.src, h.s, h.n) >= 0
    or lower_layout::brand_underlying(ptr(dv), at.src, h.s, h.n).n != 0
}
## How sure it is that the parameter `pm` of the function `d` takes the argument `e` (`same_type`). A pointer takes a
## place of its pointee too, less surely than a parameter of the argument's own type.
arg_fit := fn(e : ptr(Expr), d : Decl, pm : Param, at : nmc::Names) -> usize {
  if is_type_param(pm, at.src) { return 2 }
  pt := nmc::nc_param_type(pm, at.src)
  aims := is_pointer(pt, at)
  ## `pm.pps`/`pm.ppl` is only the first word of the pointee, of an array `[`
  mut to := CSpan(s = 0, n = 0)
  if aims { to = nmc::nc_points_to(stands_for(pt, at), at) }
  a : Option(ptr(Expr)) = address_of(e)
  match a {
    Some(x) => { if not aims { return if is_known(pt, at) { 0 } else { 1 } } ; return same_type(nmc::nc_value_type(x, at), to, at) }
    None => {}
  }
  if nmc::nc_is_literal(e, at) {
    if not is_known(pt, at) { return 1 }
    r := stands_for(pt, at)
    k : nmc::Kind = nmc::nc_type_kind(r.s, r.n, at, 0)
    match k {
      nmc::Kind::KInt(_b, _g) => { return 2 }
      nmc::Kind::KNone | nmc::Kind::KLit | nmc::Kind::KBool | nmc::Kind::KFloat | nmc::Kind::KWord | nmc::Kind::KView
        | nmc::Kind::KType | nmc::Kind::KElems => { return 0 }
    }
  }
  ty := nmc::nc_value_type(e, at)
  if ty.n == 0 { return 2 }
  if not aims { return same_type(ty, pt, at) }
  if is_pointer(ty, at) { return 2 }
  if same_type(ty, to, at) == 0 { 0 } else { 1 }
}
## How sure it is that the function `d` takes the arguments of the call `c`; 0 when it does not.
call_fit := fn(d : Decl, c : CalledAt, at : nmc::Names) -> usize {
  h : Taking = taking(d, c, at)
  if not h.fits { return 0 }
  mut best : usize = 2
  mut g := c.ah
  mut k : usize = 0
  loop {
    match g {
      Some(gq) => {
        ga := deref(arg_p(gq))
        p : Option(ptr(mut Param)) = param_for(d, c, k, at)
        match p {
          Some(pq) => { f := arg_fit(ga.e, d, deref(param_p(pq)), at) ; if f < best { best = f } }
          None => { if c.named { return 0 } }
        }
        k += 1
        g = ga.next
      }
      None => { break }
    }
  }
  best
}
## What the call `c` may run, two words each: 0 and the index of a declaration, or 1 and the node of a lambda. `of`: only
## the overload set of that declaration, or -1 for any function of the name.
push_fns := fn(in out v : rt::Vec, of : i64, c : CalledAt, at : nmc::Names) {
  t := d_span_tail(at.src, c.cs, c.cl)
  mut best : usize = 0
  for pass in 0..2 {
    for i in 0..rt::vec_len(at.decls) {
      d := deref(decl_at(Decl, rt::vec_get(at.decls, i)))
      mut one := false
      if of < 0 { one = d.is_fn and str_at((at.src + d.name_start), d.name_len) == str_at((at.src + t.s), t.n) }
      else {
        r := deref(decl_at(Decl, rt::vec_get(at.decls, usize(of))))
        one = nmc::nc_is_member(d, r, at.src)
      }
      if one {
        f := call_fit(d, c, at)
        if pass == 0 { if f > best { best = f } } else if f == best and f != 0 { push_name(v, at.na, 0, i) }
      }
    }
  }
}
## The functions the name of `c` is one of in the module the driver is in; when it is `called`, those of its overload set
## that take the arguments. The answer says whether nothing else can be run.
fns_named := fn(in out v : rt::Vec, c : CalledAt, called : bool, at : nmc::Names, depth : usize) -> bool {
  if depth > 8 { return false }
  cs := c.cs
  cl := c.cl
  ri := nmc::nc_run_by_name(at.decls, cs, cl, at.src)
  if ri >= 0 {
    r := deref(decl_at(Decl, rt::vec_get(at.decls, usize(ri))))
    if called {
      push_fns(v, ri, c, at)
      if rt::vec_len(v) != 0 { return true }
      ## a method of another module, by the type of its receiver
      if nmc::nc_is_receiver_call(at.src, cs) { push_fns(v, 0 - 1, c, at) ; return rt::vec_len(v) != 0 }
      ## the only function of a name is run whatever is read here of its arguments, unless nothing binds the name
      if nmc::nc_bound_callee(at.decls, cs, cl, at.src) < 0 { return false }
    }
    for i in 0..rt::vec_len(at.decls) {
      d := deref(decl_at(Decl, rt::vec_get(at.decls, i)))
      mut one := i == usize(ri)
      if not one { one = nmc::nc_is_member(d, r, at.src) }
      if one { push_name(v, at.na, 0, i) }
    }
    return true
  }
  vi := nmc::nc_names_value(at.decls, cs, cl, at.src)
  if vi < 0 { return false }
  d := deref(decl_at(Decl, rt::vec_get(at.decls, usize(vi))))
  was := nmc::nc_go(at.decls, usize(vi))
  known := fns_valued(v, d.value, nmc::nc_here(at.decls, at.na, at.src), depth + 1)
  nmc::nc_go(at.decls, was)
  known and not ast::local_is_mut(at.src, d.name_start)
}
## The same for the functions the value `e` can be.
fns_valued := fn(in out v : rt::Vec, e : ptr(Expr), at : nmc::Names, depth : usize) -> bool {
  if depth > 8 { return false }
  match deref(e) {
    Expr::Var(s, n) => {
      l : Option(nmc::LocalCallee) = nmc::nc_local_called(at.decls, e, s, n, at.src)
      match l { Some(x) => { fns_held(v, x, s, n, at, depth + 1) }; None => { fns_named(v, CalledAt(e = e, cs = s, cl = n, ah = Option.None, named = true), false, at, depth + 1) } }
    }
    ## unchecked-ok: a node handle kept in a word vector, read back by `keeps_out`
    Expr::Lambda => { push_name(v, at.na, 1, unchecked bitcast(usize, e)) ; true }
    Expr::If(_c, th, el) => { a := fns_valued(v, th, at, depth + 1) ; b := fns_valued(v, el, at, depth + 1) ; a and b }
    Expr::Unchecked(x) => { fns_valued(v, x, at, depth + 1) }
    Expr::Num | Expr::BoolLit | Expr::Bin | Expr::Match | Expr::Call | Expr::StructLit | Expr::Field | Expr::EnumLit
      | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index | Expr::Try | Expr::FloatLit
      | Expr::Slice | Expr::CompField | Expr::FnRef | Expr::Bitcast | Expr::Loop => { false }
  }
}
## The same for the local `l`, called as `[cs, cs+cl)`.
fns_held := fn(in out v : rt::Vec, l : nmc::LocalCallee, cs : usize, cl : usize, at : nmc::Names, depth : usize) -> bool {
  match l.init { Some(x) => { return fns_valued(v, x, at, depth) and l.fixed }; None => {} }
  if l.ty.n == 0 { return false }
  ## its initializer stands behind the type
  d := nmc::nc_here_decl(at.decls)
  mut st : Option(ptr(mut Stmt)) = d.body_stmts
  loop {
    match st {
      Some(sq) => {
        nm := assigned(sq)
        if nm.n != 0 and str_at((at.src + nm.s), nm.n) == str_at((at.src + cs), cl) and not ast::local_is_uninit(at.src, nm.s, nm.n) and ast::local_type_span(at.src, nm.s, nm.n).s == l.ty.s {
          match deref(stmt_p(Stmt, sq)) {
            Stmt::Assign(_ns, _nl, x, _nx) => { return fns_valued(v, x, at, depth) and l.fixed }
            Stmt::While | Stmt::FieldAssign | Stmt::Return | Stmt::If | Stmt::Match | Stmt::For | Stmt::DerefAssign
              | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign | Stmt::Loop | Stmt::Break
              | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf | Stmt::CompFor | Stmt::CompMatch | Stmt::CompForRange
              | Stmt::Unchecked | Stmt::AllocWith => {}
          }
        }
        st = stmt_next(sq)
      }
      None => { return false }
    }
  }
  false
}
## Does the parameter `pm` take its argument by its place: is it `out` or `in out`, or a pointer, for which the place of
## its pointee can stand (Types §4.5)? An `in` one is a copy its callee cannot write (Functions §2.1).
place_param := fn(pm : Param, at : nmc::Names) -> bool {
  ast::param_by_place(pm) or ast::param_array_by_place(pm) or is_pointer(nmc::nc_param_type(pm, at.src), at)
}
## The same for parameter `k` of the function type written `ty`: 2 when it does, 1 when not, 0 when `ty` is none.
place_in_type := fn(ty : CSpan, k : usize, at : nmc::Names) -> usize {
  r := stands_for(ty, at)
  src := at.src
  if ty.n == 0 or str_at((src + r.s), 2) != "fn" or lower_layout::ll_ident_byte(src, r.s + 2) { return 0 }
  mut i := r.s + 2
  while str_at((src + i), 1) != "(" { if i >= ast::src_extent() { return 0 } ; i += 1 }
  i += 1
  mut from := i
  mut depth : usize = 0
  mut q : usize = 0
  mut out := false
  while i < ast::src_extent() {
    x := str_at((src + i), 1)
    if depth == 0 and (x == "," or x == ")") {
      if q == k {
        while from < i and (str_at((src + from), 1) == " " or str_at((src + from), 1) == "\n") { from += 1 }
        if from == i { return 0 }
        return if out or is_out(src, from, i) or is_pointer(CSpan(s = from, n = i - from), at) { 2 } else { 1 }
      }
      if x == ")" { return 0 }
      q += 1
      from = i + 1
      out = false
    }
    ## the grammar has no name here (Grammar §3.6), the parser takes one: the mode stands before it
    else if x == ":" and depth == 0 and str_at((src + i + 1), 1) != ":" and str_at((src + i - 1), 1) != ":" { out = is_out(src, from, i) ; from = i + 1 }
    else if x == "(" or x == "[" { depth += 1 }
    else if x == ")" or x == "]" { depth -= 1 }
    i += 1
  }
  0
}
## Does the parameter written at `at`, before `end`, start with the mode `out` or `in out`?
is_out := fn(src : ptr(u8), at : usize, end : usize) -> bool {
  mut i := nmc::nc_skip_blank(src, at, end)
  if str_at((src + i), 3) == "in " { i = nmc::nc_skip_blank(src, i + 3, end) }
  i + 4 <= end and str_at((src + i), 4) == "out "
}
## Do all the functions `v` take argument `k` of the call `c` by its place? Not known of any, the argument is read.
all_place := fn(v : rt::Vec, c : CalledAt, k : usize, at : nmc::Names) -> bool {
  for i in 0..(rt::vec_len(v) / 2) {
    x := name_at(v, i)
    mut p : Option(ptr(mut Param)) = Option.None
    if x.s == 0 { p = param_for(deref(decl_at(Decl, rt::vec_get(at.decls, x.n))), c, k, at) }
    else { p = param_at(lambda_params(x.n), k) }
    match p { Some(pq) => { if not place_param(deref(param_p(pq)), at) { return false } }; None => { return false } }
  }
  rt::vec_len(v) != 0
}
lambda_params := fn(h : usize) -> Option(ptr(mut Param)) {
  ## unchecked-ok: a node handle `fns_valued` stored
  match deref(unchecked bitcast(ptr(Expr), h)) {
    Expr::Lambda(_p, ph, _rs, _rl, _bh, _val) => { ph }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { Option.None }
  }
}
## `site_in` for the lambda `h`.
lambda_site := fn(t : ptr(Site), h : usize) -> Site {
  ## unchecked-ok: a node handle `fns_valued` stored
  match deref(unchecked bitcast(ptr(Expr), h)) {
    Expr::Lambda(_p, ph, _rs, _rl, bh, val) => { site_in(t, bh, ph, val) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call | Expr::StructLit
      | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::Deref | Expr::StrLit | Expr::ArrayLit | Expr::Index
      | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked | Expr::FnRef | Expr::Bitcast
      | Expr::Loop => { panic("captures: the node of a lambda is none") }
  }
}
## The functions the call `c` may run, and whether nothing else can be run. A call of an expression (`fs[0](c)`) has that
## as its argument 0 (`ast::ecallee_mark`).
fns_called := fn(in out v : rt::Vec, c : CalledAt, at : nmc::Names) -> bool {
  if ast::ecallee_is(c.cs) { return fns_valued(v, d_arg_e_at(c.ah, 0, at.na), at, 0) }
  l : Option(nmc::LocalCallee) = local_called(c, at)
  match l { Some(x) => { fns_held(v, x, c.cs, c.cl, at, 0) }; None => { fns_named(v, c, true, at, 0) } }
}
local_called := fn(c : CalledAt, at : nmc::Names) -> Option(nmc::LocalCallee) {
  if c.named { return Option(nmc::LocalCallee).None }
  nmc::nc_local_called(at.decls, c.e, c.cs, c.cl, at.src)
}
## Does the call `c` take its argument `k` by its place? A function value tells by its type.
takes_place := fn(t : ptr(Site), c : CalledAt, k : usize) -> bool {
  at := names_here(t)
  mut ty := CSpan(s = 0, n = 0)
  mut j := k
  if ast::ecallee_is(c.cs) {
    if k == 0 { return false }
    j = k - 1
    ty = nmc::nc_value_type(d_arg_e_at(c.ah, 0, at.na), at)
  } else {
    l : Option(nmc::LocalCallee) = local_called(c, at)
    match l {
      Some(x) => {
        ty = x.ty
        if ty.n == 0 { match x.init { Some(e) => { ty = nmc::nc_value_type(e, at) }; None => {} } }
      }
      None => {
        if nmc::nc_run_by_name(at.decls, c.cs, c.cl, at.src) < 0 {
          vi := nmc::nc_names_value(at.decls, c.cs, c.cl, at.src)
          if vi >= 0 { d := deref(decl_at(Decl, rt::vec_get(at.decls, usize(vi)))) ; lt := ast::local_type_span(at.src, d.name_start, d.name_len) ; ty = CSpan(s = lt.s, n = lt.n) }
        }
      }
    }
  }
  known := place_in_type(ty, j, at)
  if known != 0 { return known == 2 }
  mut v := rt::vec_cap(deref(at.na), 4)
  fns_called(v, c, at)
  all_place(v, c, j, at)
}
## Does the call `c` leave no address of its argument `k` behind (`addr`: the argument is one)? Not of a function that
## is not known. What it may run is noted in `w.asked`, each parameter once, and asked by `all_keep_none`.
keeps_out := fn(t : ptr(Site), in out w : CaptWalk, c : CalledAt, k : usize, addr : bool) -> bool {
  at := names_here(t)
  mut j := k
  if ast::ecallee_is(c.cs) { if k == 0 { return false } ; j = k - 1 }
  mut v := rt::vec_cap(deref(at.na), 4)
  if not fns_called(v, c, at) or rt::vec_len(v) == 0 { return false }
  for i in 0..(rt::vec_len(v) / 2) {
    x := name_at(v, i)
    if x.s == 0 {
      d := deref(decl_at(Decl, rt::vec_get(at.decls, x.n)))
      ## null-ok: a function with no statements and no trailing value has no body here
      if not stmt_any(d.body_stmts) and unchecked bitcast(usize, d.value) == 0 { return false }
      if not ask(t, w, param_for(d, c, j, at), x.n, 0, addr) { return false }
    }
    else if not ask(t, w, param_at(lambda_params(x.n), j), nmc::nc_at(), x.n, addr) { return false }
  }
  true
}
## Note the parameter `p` of the lambda `lam`, or with 0 of the declaration `di`, to be asked. The answer is false when
## there is nothing to ask: no such parameter, or an address (`addr`) for one that is no pointer.
ask := fn(t : ptr(Site), in out w : CaptWalk, p : Option(ptr(mut Param)), di : usize, lam : usize, addr : bool) -> bool {
  match p {
    Some(pq) => {
      pm := deref(param_p(pq))
      was := nmc::nc_go(deref(t).decls, di)
      aims := is_pointer(nmc::nc_param_type(pm, deref(t).src), names_here(t))
      nmc::nc_go(deref(t).decls, was)
      if aims and pm.pmode != 0 or addr and not aims { return false }
      ## unchecked-ok: a node handle kept in a word vector, read back by `all_keep_none`
      h := unchecked bitcast(usize, pq)
      for i in 0..(rt::vec_len(w.asked) / ASK_W) { if rt::vec_get(w.asked, i * ASK_W) == h { return true } }
      push_grow(w.asked, w.na, h)
      push_grow(w.asked, w.na, di)
      push_grow(w.asked, w.na, lam)
      true
    }
    None => { false }
  }
}
## Does none of the functions noted in `w.asked` keep an address of its parameter? One that hands it on notes there
## whom to ask too. One that keeps an address answers for all, whatever has called it, so no answer rests on another
## and their order is free: functions that only hand it to each other keep none.
all_keep_none := fn(t : ptr(Site), in out w : CaptWalk) -> bool {
  mut i : usize = 0
  while i < rt::vec_len(w.asked) {
    ## unchecked-ok: a node handle `ask` stored
    pm := deref(param_p(unchecked bitcast(ptr(mut Param), rt::vec_get(w.asked, i))))
    di := rt::vec_get(w.asked, i + 1)
    lam := rt::vec_get(w.asked, i + 2)
    i += ASK_W
    was := nmc::nc_go(deref(t).decls, di)
    d := nmc::nc_here_decl(deref(t).decls)
    mut site := site_in(t, d.body_stmts, d.params_head, d.value)
    if lam != 0 { site = lambda_site(t, lam) }
    ok := body_keeps_out(ptr(site), w, pm)
    nmc::nc_go(deref(t).decls, was)
    if not ok { return false }
  }
  true
}
## The same for the parameter `pm` of the function `t` alone: a pointer it only dereferences, or a place of which it
## keeps no address.
body_keeps_out := fn(t : ptr(Site), in out from : CaptWalk, pm : Param) -> bool {
  mut w := walk_new(Option.None, pm.ns, pm.nl, deref(t).na, deref(t).src)
  w.asks = Option.Some(t)
  w.early = true
  w.through = is_pointer(nmc::nc_param_type(pm, deref(t).src), names_here(t))
  w.asked = from.asked
  walk_stmts(deref(t).body, w)
  walk_expr(deref(t).val, w)
  from.asked = w.asked
  if w.through { gets_nowhere(w) } else { not w.aimed }
}
## Is the capture `[s, s+n)` one the pass leaves as main has it? One of `t.found` is not: main refused it.
is_kept := fn(t : ptr(Site), s : usize, n : usize) -> bool {
  at := names_here(t)
  if names_have(deref(t).found, s, n, at.src) { return false }
  ty := known_type(t, s, n)
  if ty.n == 0 { return names_have(deref(t).parts, s, n, at.src) or seems_many(t, s, n) }
  if is_many(ty, at) {
    if not fits_words(ty, at) or is_param(t, CSpan(s = s, n = n)) { return true }
    ## read as a whole it is the address of its first element, which a copy without a type written has none of
    return names_have(deref(t).whole, s, n, at.src) and not (written_type(t, s, n).n != 0 and is_changed(t, s, n))
  }
  r := stands_for(ty, at)
  if r.n < 6 or str_at((at.src + r.s), 6) != "Slice(" { return false }
  ## of the slices of narrow elements the x86_64 emitters read only that of `u8`
  e := nmc::nc_item_in(r, at)
  l := stands_for(e, at)
  not is_view_of(r, e, at) or is_scalar(e, at) and not fills_word(e, at) and str_at((at.src + l.s), l.n) != "u8"
}
## The type main gave the parameter for the capture `[s, s+n)`: the last one a declaration of its name in the function has.
main_type := fn(t : ptr(Site), s : usize, n : usize) -> CSpan {
  ty := others_type(t, s, n)
  if ty.n != 0 { return ty }
  was := ast::synth_stands_for(s, n)
  d_param_type_span(deref(t).eph, was.s, was.n, deref(t).decls, deref(t).src)
}
## A capture of `caps` that can be passed neither as main did it nor by its type: one left as it is (`is_kept`) that is
## written behind the closure, whose value main read at the call, and an array or a tuple main refused to capture.
pub unpassed := fn(t : ptr(Site), caps : rt::Vec) -> Option(CSpan) {
  at := names_here(t)
  for k in 0..(rt::vec_len(caps) / 2) {
    c := name_at(caps, k)
    if is_kept(t, c.s, c.n) {
      if is_changed(t, c.s, c.n) { return Option.Some(c) }
    } else if names_have(deref(t).found, c.s, c.n, at.src) {
      ty := known_type(t, c.s, c.n)
      if is_many(ty, at) and not fits_words(ty, at) { return Option.Some(c) }
    }
  }
  Option.None
}
## The type the lifted function's parameter for the capture `[s, s+n)` is declared with, 0/0 for none: an untyped
## parameter is a word. It is the one the variable's own declaration writes or shows. One that is not written is
## given only where it is needed: to a float or a `str`, which are no word, to a capture of `t.found`, of which no
## program that was accepted depends on it, and to a variable that another one of its name hides (`others_type`). Any
## other capture of an inferred type has none, since an operator takes an `i64` and a `u64` together only where one of
## them has no written type.
pub capture_type := fn(t : ptr(Site), s : usize, n : usize) -> CSpan {
  at := names_here(t)
  if is_kept(t, s, n) { return main_type(t, s, n) }
  b : Bound = bound_at(t, s, n)
  match b.stmt {
    Some(_q) => {
      ty := local_type(t, s, n)
      if ty.n != 0 { return scalar_type(ty, at) }
      x := shown_type(t, s, n)
      if x.n != 0 and not is_one_word(x, at) or names_have(deref(t).found, s, n, at.src) { return x }
      o : OwnType = own_type(t, s, n)
      ## hidden, and a number that may be below zero: the type it was declared with, whatever hides it
      renamed := ast::synth_stands_for(s, n).s != s
      r := stands_for(o.ty, at)
      if others_type(t, s, n).n == 0 and not (renamed and o.below_zero and lower_layout::scalar_name_is_signed(at.src, r.s, r.n)) { return CSpan(s = 0, n = 0) }
      if o.ty.n != 0 { return o.ty }
      return lent_type(t, s, n)
    }
    None => {
      match b.param {
        Some(pq) => {
          ## a scalar parameter gives its capture its type too: the twins build no call that passes an untyped one, and
          ## a float or a `str` is no word
          pt := nmc::nc_param_type(deref(param_p(pq)), at.src)
          if is_scalar(pt, at) or not is_one_word(pt, at) { return scalar_type(pt, at) }
          if is_pointer(pt, at) and not names_have(deref(t).found, s, n, at.src) {
            x := lent_type(t, s, n)
            if x.n != 0 { return x }
          }
          ty := d_param_type_span(deref(t).eph, s, n, deref(t).decls, at.src)
          if ty.n == 0 and (names_have(deref(t).found, s, n, at.src) or others_type(t, s, n).n != 0) { return pt }
          return ty
        }
        None => {}
      }
    }
  }
  local_type(t, s, n)
}
## The parameter `[ns, ns+nn)` of the lifted function, or of the clone of the one it is handed to, for the capture `c`.
pub capture_param := fn(t : ptr(Site), c : CSpan, ns : usize, nn : usize) -> Param {
  at := names_here(t)
  ty := capture_type(t, c.s, c.n)
  if is_kept(t, c.s, c.n) { return Param(ns = ns, nl = nn, next = Option.None, ts = ty.s, tl = ty.n, pmode = 0, pps = 0, ppl = 0) }
  mut nm := CSpan(s = ns, n = nn)
  mut ts := ty.s
  mut tn := ty.n
  mut mode : u8 = 0
  mut len : usize = 0
  own := ty.n != 0 and written_type(t, c.s, c.n).n == 0 and not names_have(deref(t).found, c.s, c.n, at.src)
  tuple := str_at((at.src + ty.s), 1) == "("
  ## the emitters read `Slice(T)` from the text behind the name
  if own and ty.n > 6 and str_at((at.src + ty.s), 6) == "Slice(" { nm = typed_name(nm, ty, at) }
  if tuple or own and str_at((at.src + ty.s), 1) == "[" {
    ## as the parser reads `c : [T; N]` and `c : (A, B)`: by the element, with the whole type behind the name
    nm = typed_name(nm, ty, at)
    e := nmc::nc_elem_type(at.src, ty.s, ty.n, 0)
    ts = e.s
    tn = e.n
    mode = 1
    if own { o : OwnType = own_type(t, c.s, c.n); len = o.len }
  }
  if own {
    o : OwnType = own_type(t, c.s, c.n)
    if o.free { ast::synth_free_mark(nm.s, o.below_zero) }
  }
  Param(ns = nm.s, nl = nm.n, next = Option.None, ts = ts, tl = tn, pmode = mode, pps = len, ppl = 0)
}
## The name `nm` in a text of its own, followed by ` : <ty>,`.
typed_name := fn(nm : CSpan, ty : CSpan, at : nmc::Names) -> CSpan {
  mut sb := rt::strbuf(deref(at.na), nm.n + ty.n + 16)
  rt::push_str(sb, str_at((at.src + nm.s), nm.n))
  rt::push_str(sb, " : ")
  rt::push_str(sb, str_at((at.src + ty.s), ty.n))
  n := rt::push_str(sb, ",")
  to := spelled(rt::strbuf_base(sb).str_at(n), at)
  was := ast::synth_stands_for(nm.s, nm.n)
  ast::synth_origin_mark(to.s, ast::span_origin(nm.s))
  ast::synth_for_mark(to.s, was.s, was.n)
  CSpan(s = to.s, n = nm.n)
}
## A capture of `t.found` whose type nothing read here shows, or shows only up to a type parameter: the lifted
## function does not know what that is.
pub unshown := fn(t : ptr(Site)) -> Option(CSpan) {
  for k in 0..(rt::vec_len(deref(t).found) / 2) {
    x := name_at(deref(t).found, k)
    if site_binds(t, x.s, x.n) {
      ty := capture_type(t, x.s, x.n)
      if ty.n == 0 or nmc::nc_is_open(ty, names_here(t)) { return Option.Some(x) }
    }
  }
  Option.None
}

## ---- a name of its own for a captured variable ----
## Is another variable of the function `w` walked (`site_layouts`) bound under the name of the one declared at `[s, s+n)`?
shares_name := fn(w : CaptWalk, s : usize, n : usize) -> bool {
  other_has(w.every, s, n, w.src)
}
## The text backend gives a variable declared in a value block no slot, only the one of its name in the function: put
## one there, never read, behind the closure for the variable `[s, s+n)` that has given its name up.
leave_slot := fn(t : ptr(Site), s : usize, n : usize) {
  na := deref(t).na
  src := deref(t).src
  was := ast::synth_stands_for(s, n)
  nm := spelled(str_at((src + was.s), was.n), names_here(t))
  st := parser::snode(na, Stmt.Assign(nm.s, nm.n, parser::newnode(na, Expr.Num(0, 0, 0)), Option.None))
  parser::set_stmt_next(na, deref(t).at, Option.Some(parser::snode(na, Stmt.Unchecked(Option.Some(st), stmt_next(deref(t).at)))))
}
other_has := fn(v : rt::Vec, s : usize, n : usize, src : ptr(u8)) -> bool {
  for i in 0..(rt::vec_len(v) / 2) {
    c := name_at(v, i)
    if c.s != s and str_at((src + c.s), c.n) == str_at((src + s), n) { return true }
  }
  false
}
## Is the variable `[s, s+n)` the length of an array type written behind its declaration? That is read by its text, up
## to the declaration that follows the function.
is_length := fn(t : ptr(Site), s : usize, n : usize) -> bool {
  src := deref(t).src
  mut end := ast::src_extent()
  for i in 0..rt::vec_len(deref(t).decls) {
    d := deref(decl_at(Decl, rt::vec_get(deref(t).decls, i)))
    if d.name_start > s and d.name_start < end { end = d.name_start }
  }
  mut i := s + n
  while i < end {
    if str_at((src + i), 1) == ";" {
      mut j := i + 1
      while j < end and str_at((src + j), 1) == " " { j += 1 }
      if j + n < end and str_at((src + j), n) == str_at((src + s), n) {
        j += n
        while j < end and str_at((src + j), 1) == " " { j += 1 }
        if j < end and str_at((src + j), 1) == "]" { return true }
      }
    }
    i += 1
  }
  false
}
## Where what stands behind the name of a declaration, an assignment or a parameter ends, as far as it is read: `: T =`,
## `+=`, `: T,`.
tail_end := fn(src : ptr(u8), from : usize) -> usize {
  mut i := from
  mut depth : usize = 0
  while i < ast::src_extent() {
    c := str_at((src + i), 1)
    if depth == 0 and (c == "," or c == ")" or c == "=" or c == "\n" or c == ";" or c == "}") { return i + 1 }
    if c == "(" or c == "[" { depth += 1 }
    if (c == ")" or c == "]") and depth != 0 { depth -= 1 }
    i += 1
  }
  i
}
## The name `__var<num>` in the place of `[s, s+n)`, for each occurrence in a text of its own: a diagnostic has the
## line of the one it replaces. `at_decl`: with what stands around the name.
own_name := fn(t : ptr(Site), num : usize, s : usize, n : usize, at_decl : bool) -> CSpan {
  src := deref(t).src
  was := ast::synth_stands_for(s, n)
  mut pre := ""
  if at_decl and ast::local_is_mut(src, was.s) { pre = "mut " }
  back := was.s + was.n
  mut more : usize = 0
  if at_decl { more = tail_end(src, back) - back }
  tail := str_at((src + back), more)
  mut len : usize = 0
  ## unchecked-ok: the source base, which a synthesized name's span is relative to (`d_iterfor_name`)
  to := d_name_text(deref(t).na, unchecked bitcast(usize, src), pre, num, tail, ptr(mut len))
  ast::synth_origin_mark(to, ast::span_origin(s))
  ast::synth_for_mark(to, was.s, was.n)
  CSpan(s = to, n = len)
}
is_param := fn(t : ptr(Site), c : CSpan) -> bool {
  b : Bound = bound_at(t, c.s, c.n)
  match b.param { Some(_pq) => { true }; None => { false } }
}
## Is the layout of the capture `c`, declared at `own`, no word and also that of another variable of its name? The text
## backend finds the layout of a variable of an inner block by the outer one of its name, so the inner one keeps it;
## it knows that of a payload, whose slot an outer variable of that name would take, and that of an enum behind a
## parameter, which it does not copy. A capture of `t.found` gets its own name all the same: no program with one was accepted before.
lends_layout := fn(t : ptr(Site), w : CaptWalk, c : CSpan, own : usize) -> bool {
  l : CaptLayout = capture_layout(t, c)
  if is_word(l) or names_have(deref(t).found, c.s, c.n, w.src) or names_have(w.pays, c.s, c.n, w.src) { return false }
  if is_enum(l, names_here(t)) and is_param(t, c) { return false }
  mut i : usize = 0
  mut lent := false
  while i < rt::vec_len(w.layouts) {
    s := rt::vec_get(w.layouts, i)
    n := rt::vec_get(w.layouts, i + 1)
    if s != own and str_at((w.src + s), n) == str_at((w.src + c.s), c.n) {
      o : CaptLayout = layout_at(w.layouts, i)
      if is_word(o) { return false }
      m : LayMatch = compare_layouts(l, o, names_here(t))
      match m { LayMatch::Same => { lent = true }; LayMatch::Other => {}; LayMatch::Unsure => {} }
    }
    i = i + LAY_W
  }
  lent
}
## Give each variable of `caps` whose name another variable of the function has too (`shares_name`) a name of its own:
## at its declaration and at every use, in a lambda as well. The emitters that do not go through the shared IR find a
## variable's slot, its type and its layout by its NAME in a function, so a capture handed on behind another binding of
## the name took that one's. The answer says whether a name has changed.
## A name keeps its meaning elsewhere, and so stays, where `dyn_over` finds its environment by it, where it is called,
## bound again in its own scope (sema refuses that, Declarations §6.2), a `comptime` value or an array's length.
pub own_variables := fn(t : ptr(Site), caps : rt::Vec, val : ptr(Expr), fnpos : usize) -> bool {
  src := deref(t).src
  all : CaptWalk = site_layouts(t, val)
  mut changed := false
  for k in 0..(rt::vec_len(caps) / 2) {
    c := name_at(caps, k)
    b : Bound = bound_at(t, c.s, c.n)
    d := declared_at(b)
    if d.n != 0 and not is_kept(t, c.s, c.n) and shares_name(all, d.s, d.n) and not ast::binding_is_comptime(src, d.s) and not is_length(t, d.s, d.n) and not lends_layout(t, all, c, d.s) {
      mut head := deref(t).body
      match b.stmt { Some(q) => { head = stmt_next(q) }; None => {} }
      u : CaptWalk = closure_uses(head, val, d.s, d.n, deref(t).na, src)
      if not u.dynamic and rt::vec_len(u.calls) == 0 and not u.rebound {
        num := fnpos * 64 + k
        if other_has(all.own_run, d.s, d.n, src) and not other_has(all.flat, d.s, d.n, src) { leave_slot(t, d.s, d.n) }
        rename_declared(t, b, num)
        for i in 0..rt::vec_len(u.vars) {
          h := rt::vec_get(u.vars, i)
          ## unchecked-ok: a node handle `meet_use` stored
          v := var_span(unchecked bitcast(ptr(Expr), h))
          rename(h, own_name(t, num, v.s, v.n, false))
        }
        for i in 0..rt::vec_len(u.sets) {
          ## unchecked-ok: a node handle `meet_set` stored
          rename_set(t, unchecked bitcast(ptr(mut Stmt), rt::vec_get(u.sets, i)), num)
        }
        changed = true
      }
    }
  }
  changed
}
declared_at := fn(b : Bound) -> CSpan {
  match b.stmt { Some(q) => { return assigned(q) }; None => {} }
  match b.param { Some(pq) => { pm := deref(param_p(pq)); return CSpan(s = pm.ns, n = pm.nl) }; None => {} }
  CSpan(s = 0, n = 0)
}
rename_declared := fn(t : ptr(Site), b : Bound, num : usize) {
  match b.stmt { Some(q) => { rename_set(t, q, num); return }; None => {} }
  match b.param {
    Some(pq) => {
      mut pm := deref(param_p(pq))
      to := own_name(t, num, pm.ns, pm.nl, true)
      pm.ns = to.s
      pm.nl = to.n
      deref(pq) = pm
    }
    None => {}
  }
}
## The statement `h` declares or assigns the variable, or assigns a field of it.
rename_set := fn(t : ptr(Site), h : ptr(mut Stmt), num : usize) {
  match deref(stmt_p(Stmt, h)) {
    Stmt::Assign(ns, nl, v, nx) => {
      to := own_name(t, num, ns, nl, true)
      ns2 := Stmt.Assign(to.s, to.n, v, nx)
      deref(h) = ns2
    }
    Stmt::FieldAssign(ns, nl, fs, fl, v, nx) => {
      to := own_name(t, num, ns, nl, true)
      ns2 := Stmt.FieldAssign(to.s, to.n, fs, fl, v, nx)
      deref(h) = ns2
    }
    Stmt::While | Stmt::Return | Stmt::If | Stmt::Match | Stmt::For | Stmt::DerefAssign
      | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign | Stmt::Loop | Stmt::Break
      | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf | Stmt::CompFor | Stmt::CompMatch | Stmt::CompForRange
      | Stmt::Unchecked | Stmt::AllocWith => { panic("captures: a variable is assigned by an assignment") }
  }
}

## ---- what the uses pass ----
## Can the variable `[s, s+n)` have another value after the closure is built, or none yet when it is?
varies := fn(t : ptr(Site), s : usize, n : usize) -> bool {
  src := deref(t).src
  b : Bound = bound_at(t, s, n)
  match b.stmt {
    Some(q) => {
      nm := assigned(q)
      return ast::local_is_mut(src, nm.s) or ast::local_is_uninit(src, nm.s, nm.n)
    }
    None => {}
  }
  match b.param { Some(pq) => { return deref(param_p(pq)).pmode != 0 }; None => {} }
  true
}
## The type written on the declaration of the variable `[s, s+n)`, or on the parameter.
written_type := fn(t : ptr(Site), s : usize, n : usize) -> CSpan {
  b : Bound = bound_at(t, s, n)
  match b.stmt {
    Some(q) => {
      nm := assigned(q)
      lt := ast::local_type_span(deref(t).src, nm.s, nm.n)
      CSpan(s = lt.s, n = lt.n)
    }
    None => {
      match b.param {
        Some(pq) => { pm := deref(param_p(pq)); CSpan(s = pm.ts, n = pm.tl) }
        None => { CSpan(s = 0, n = 0) }
      }
    }
  }
}
## Every name the function the closure is handed to binds. The clone made of it (`d_hof_specialize`) takes each
## capture as a parameter, which must not go by one of these.
hof_names := fn(t : ptr(Site), u : CaptWalk) -> rt::Vec {
  none := rt::vec_cap(deref(u.na), 0)
  if u.args == 0 { return none }
  di := nmc::nc_callee(deref(t).decls, u.hs, u.hl, u.src)
  if di == 0 { return none }
  hd := deref(decl_at(Decl, rt::vec_get(deref(t).decls, di - 1)))
  mut w := walk_new(Option.None, u.fs, u.fl, u.na, u.src)
  bind_params(hd.params_head, w)
  walk_stmts(hd.body_stmts, w)
  walk_expr(hd.value, w)
  w.every
}
## A variable of the body `bh` and the value `val` of a lambda that is bound in the body's outermost scope under the name
## of a capture of `caps`, and read where a scope inside has taken its slot (#432). The place that took it. Without the
## capture this program was refused; now it would answer the inner value.
pub body_lost := fn(caps : rt::Vec, bh : Option(ptr(mut Stmt)), val : ptr(Expr), na : ptr(mut rt::Arena), src : ptr(u8)) -> Option(CSpan) {
  for k in 0..(rt::vec_len(caps) / 2) {
    c := name_at(caps, k)
    w : CaptWalk = closure_uses(bh, val, c.s, c.n, na, src)
    match w.lost_top { Some(s) => { return Option.Some(CSpan(s = s, n = c.n)) }; None => {} }
  }
  Option.None
}
## Every binding of the function of the site, whose trailing value is `val`, with its layout.
site_layouts := fn(t : ptr(Site), val : ptr(Expr)) -> CaptWalk {
  mut w := walk_new(Option.Some(t), 0, 0, deref(t).na, deref(t).src)
  w.laid = true
  bind_params(deref(t).eph, w)
  walk_stmts(deref(t).body, w)
  walk_expr(val, w)
  w
}
## The layout of the variable the capture `c` means where the lambda stands.
capture_layout := fn(t : ptr(Site), c : CSpan) -> CaptLayout {
  b : Bound = bound_at(t, c.s, c.n)
  match b.stmt {
    Some(q) => {
      match deref(stmt_p(Stmt, q)) {
        Stmt::Assign(ns, nl, v, nx) => {
          l : CaptLayout = decl_layout(t, ns, nl, v)
          if is_shown(l) { return l }
        }
        Stmt::While | Stmt::FieldAssign | Stmt::Return | Stmt::If | Stmt::Match | Stmt::For | Stmt::DerefAssign
          | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign | Stmt::Loop | Stmt::Break
          | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf | Stmt::CompFor | Stmt::CompMatch | Stmt::CompForRange
          | Stmt::Unchecked | Stmt::AllocWith => {}
      }
      return type_layout(local_type(t, c.s, c.n), names_here(t))
    }
    None => {}
  }
  match b.param {
    Some(pq) => { type_layout(nmc::nc_param_type(deref(param_p(pq)), deref(t).src), names_here(t)) }
    None => { CaptLayout.LayUnshown }
  }
}
is_shown := fn(l : CaptLayout) -> bool {
  match l {
    CaptLayout::LayUnshown => { false }
    CaptLayout::LayWord => { true }
    CaptLayout::LayFloat => { true }
    CaptLayout::LayStr => { true }
    CaptLayout::LayNamed(_t) => { true }
    CaptLayout::LayOpen(_t) => { true }
  }
}
## Where the variable the capture `c` means is declared.
bound_name := fn(t : ptr(Site), c : CSpan) -> usize {
  b : Bound = bound_at(t, c.s, c.n)
  match b.stmt { Some(q) => { nm := assigned(q); return nm.s }; None => {} }
  match b.param { Some(pq) => { return deref(param_p(pq)).ns }; None => {} }
  0
}
## A declaration of a captured name that makes the closure unsupported. `known`: its layout is another one than the
## captured variable's; else that is not known.
pub Clash := struct { at : CSpan, known : bool }
## The declaration that makes the captures `caps` of the closure at the site unsupported: one of a capture's name that
## is not known to have the captured variable's layout, and is read in a function that also uses the closure (the read
## would take the captured variable's layout); or a struct with the name of a captured integer, read or not: a copy of
## the capture takes the struct's layout where the types of the two are taken by name.
pub layout_clash := fn(t : ptr(Site), caps : rt::Vec, u : CaptWalk, val : ptr(Expr)) -> Option(Clash) {
  src := deref(t).src
  at := names_here(t)
  for k in 0..(rt::vec_len(caps) / 2) {
    c := name_at(caps, k)
    if names_have(u.every, c.s, c.n, src) and not is_kept(t, c.s, c.n) {
      l : CaptLayout = capture_layout(t, c)
      own := bound_name(t, c)
      is_read := names_have(u.under, c.s, c.n, src)
      w : CaptWalk = site_layouts(t, val)
      mut i : usize = 0
      while i < rt::vec_len(w.layouts) {
        s := rt::vec_get(w.layouts, i)
        n := rt::vec_get(w.layouts, i + 1)
        if s != own and str_at((src + s), n) == str_at((src + c.s), c.n) {
          o : CaptLayout = layout_at(w.layouts, i)
          if is_word(l) and is_struct(o, at) { return Option.Some(Clash(at = CSpan(s = s, n = n), known = true)) }
          if is_read {
            m : LayMatch = compare_layouts(l, o, at)
            match m {
              LayMatch::Same => {}
              LayMatch::Other => { return Option.Some(Clash(at = CSpan(s = s, n = n), known = true)) }
              LayMatch::Unsure => { return Option.Some(Clash(at = CSpan(s = s, n = n), known = false)) }
            }
          }
        }
        i = i + LAY_W
      }
    }
  }
  Option.None
}
## The type the copy of the capture `c` is declared with, 0/0 for none: the written one, and that of an array or a tuple
## by which the parameter reads it (`capture_type`).
copy_type := fn(t : ptr(Site), c : CSpan) -> CSpan {
  at := names_here(t)
  own := capture_type(t, c.s, c.n)
  if own.n != 0 and (str_at((at.src + own.s), 1) == "(" or str_at((at.src + own.s), 1) == "[") { return own }
  scalar_type(written_type(t, c.s, c.n), at)
}
## The value of that copy: the variable, and for a tuple its elements one by one, since the x86_64 emitters take a tuple
## read from a variable for one word.
copied := fn(t : ptr(Site), c : CSpan, ty : CSpan) -> ptr(Expr) {
  na := deref(t).na
  src := deref(t).src
  if str_at((src + ty.s), 1) != "(" { return parser::newnode(na, Expr.Var(c.s, c.n)) }
  d := declared_at(bound_at(t, c.s, c.n))
  mut n : usize = 0
  while nmc::nc_elem_type(src, ty.s, ty.n, n).n != 0 { n += 1 }
  mut chain : Option(ptr(mut Arg)) = Option.None
  mut k := n
  while k > 0 {
    k -= 1
    it := parser::newnode(na, Expr.Index(parser::newnode(na, Expr.Var(d.s, d.n)), parser::newnode(na, Expr.Num(i64(k), 0, 0))))
    chain = Option.Some(parser::gnode(na, Arg(e = it, next = chain)))
  }
  parser::newnode(na, Expr.ArrayLit(n, chain))
}
## What the uses `u` of the closure at the site pass for each capture `caps`: the variable, or the copy bound behind
## the closure where the variable may have another value at a use, or a scope since binds its name again.
pub closure_copies := fn(t : ptr(Site), caps : rt::Vec, u : CaptWalk, fnpos : usize) -> rt::Vec {
  na := deref(t).na
  src := deref(t).src
  n := rt::vec_len(caps) / 2
  mut names := rt::vec_cap(deref(na), n * 2)
  taken := hof_names(t, u)
  mut last := deref(t).at
  for k in 0..n {
    c := name_at(caps, k)
    if not is_kept(t, c.s, c.n) and (varies(t, c.s, c.n) or names_have(u.every, c.s, c.n, src) or names_have(taken, c.s, c.n, src)) {
      ## `fnpos` makes the name one of this closure, `k` one of this capture (`d_try_capture` takes 32 at most)
      to := fresh_name(na, src, "", "__cap", fnpos * 32 + k, c.s)
      ty := copy_type(t, c)
      if ty.n != 0 { ast::synth_type_mark(to.s, ty.s, ty.n) }
      nst := parser::snode(na, Stmt.Assign(to.s, to.n, copied(t, c, ty), stmt_next(last)))
      parser::set_stmt_next(na, last, Option.Some(nst))
      last = nst
      push_name(names, na, to.s, to.n)
    } else {
      push_name(names, na, c.s, c.n)
    }
  }
  names
}
