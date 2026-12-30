## selfhost::lower::collect_slots — the FRAME-SLOT COLLECTOR: one walk of a function body that reserves
## every local's slot (scalars, structs, tuples, arrays, enums, str/slice fat pairs, `dyn` boxes, lifted
## lambda captures) before a single instruction is emitted, so `slot_of` can answer during emit.
##
## MOD-12: `src/lower.al` supplies module `lower`'s own items and `src/lower/` supplies its children;
## the two halves are ONE module scope (Modules §1), so `driver`'s `lower::` call sites are untouched
## and this file is a DESCENDANT of `lower`. Everything the walk leans on that is NOT imported below —
## `streq`, `decl_at`, `decl_get`, `is_slice_expr`, the `bind_*_slot` binders, the `*_info` shape
## classifiers, and the `Subst` TYPE — binds `lower.al`'s OWN declaration through the ancestor chain
## (Modules §3 for values, TYPE-ANCESTOR for the type), not an unrelated module's same-named
## private duplicate. `is_slice_expr` (also declared in `wat`) and `streq` (also in six other modules,
## with a DIFFERENT body in `aarch64`) are exactly the names `scripts/callee_module_check.sh` exists to
## keep honest across this boundary.
##
## The band names NO module global and declares NO type — the only thing it needs from the parent is
## the ancestor chain. `collect_slots` is re-imported into `lower.al` by BARE NAME so all 43 call
## sites are unchanged and the boundary stays `@inline`-transparent.
arm_p := ast::arm_p
stmt_p := ast::stmt_p
stmt_next := ast::stmt_next
local_type_span := ast::local_type_span
local_is_uninit := ast::local_is_uninit
assign_is_reassign := ast::assign_is_reassign
local_is_comptime := ast::binding_is_comptime
(Bind, Expr, Stmt, bnd_ns, bnd_nl, bnd_next, bind_count, bind_same) := ast
(SVec, CSpan, arg_expr_at, var_name_span) := lower_ctx
(base_type_name, enum_decl_of, enum_elem_words, enum_inst_words, is_niche_folded, pointee_agg_kind, variant_bind_pointee, is_union_decl, struct_decl_of, struct_words, targ_unalias, union_words, variant_payload_type) := lower_layout
## SIBLING child, reached by an EXPLICIT qualified path (Modules §4). It was a bare name until the
## place band moved to `src/lower/place.al`; a bare child-to-child call would bind through the
## unique-declaration leniency, which `scripts/callee_module_check.sh` cannot see.
(field_read_agg) := lower::place
(lower_show_src_line) := lower::ctfold

## #789 — the folded type a value bound to the local `[ns, ns+nl)` must take: its own `Option(ptr(T))`
## annotation, else the folded slot an earlier binding of the same local reserved (`p = Option.None` in a
## loop over `mut p : Option(ptr(T)) = h`); 0/0 when the local is not a folded Option.
folded_local_expect := fn(slots : ptr(SVec), src : ptr(u8), ns : usize, nl : usize) -> CSpan {
  lts := local_type_span(src, ns, nl)
  if lts.n != 0 and is_niche_folded(src, lts.s, lts.n) { return CSpan(s = lts.s, n = lts.n) }
  folded_slot_span(slots, src, ns, nl)
}

## #NNN — the folded type a local binding takes: the folded type of its initializer
## (`folded_value_span`), else its OWN `Option(ptr(T))` annotation. A folded local is ONE word whatever
## initializes it, including a name `collect_slots` cannot type here (a component of a multi-payload
## variant's pattern, which only `emit_match` types); the annotation alone says it is the folded Option.
## 0/0 when the local is neither.
folded_bind_span := fn(v : ptr(Expr), slots : ptr(SVec), decls : ptr(rt::Vec), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> CSpan {
  fvs := folded_value_span(v, folded_local_expect(slots, src, ns, nl), slots, decls, src, a)
  if fvs.n != 0 { return fvs }
  lts := local_type_span(src, ns, nl)
  if lts.n != 0 and is_niche_folded(src, lts.s, lts.n) { return CSpan(s = lts.s, n = lts.n) }
  CSpan(s = 0, n = 0)
}

## Reserve the local `[ns, ns+nl)` as a typed view when `v` is one over a module-global array (`global_view_of`).
bind_global_view := fn(v : ptr(Expr), in out slots : SVec, decls : ptr(rt::Vec), src : ptr(u8), ns : usize, nl : usize, a : rt::Arena) -> bool {
  go : Option(GView) = global_view_of(v, ptr(slots), decls, src, a)
  match go {
    None => { false }
    Some(g) => { bind_slice_slot(slots, src, ns, nl, g.words, u8(g.eek), g.es, g.en); true }
  }
}

## #861 — what `scan_init_from` does at each `x := <b>` / `x := deref(<b>)` it finds for a payload
## binding `b`: report a `deref` copy (the arm must type `b` before its locals are sized), or retype a
## plain copy `x := b` as the typed pointer `b` is.
InitScan := enum { FindDerefInit, RetypeCopies }

## Walk `head` (every block depth) for locals initialized from the name `[bs, bs+bl)`. `FindDerefInit`
## answers whether some `x := deref(b)` exists. `RetypeCopies` gives each `x := b` local that is still an
## untyped one-word scalar the pointer kind `ek` over pointee `[ps, ps+pn)` (answers false).
scan_init_from := fn(mode : InitScan, head : Option(ptr(mut Stmt)), bs : usize, bl : usize, src : ptr(u8), slots : ptr(SVec), ek : u8, ps : usize, pn : usize) -> bool {
  mut s : Option(ptr(mut Stmt)) = head
  loop {
    match s {
      Some(sq) => {
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ns, nl, v, nx) => {
            match mode {
              FindDerefInit => { if expr_derefs_var(v, bs, bl, src) { return true } }
              RetypeCopies => { if expr_is_var(v, bs, bl, src) { retype_ptr_copy(slots, src, ns, nl, ek, ps, pn) } }
            }
            s = nx
          }
          Stmt::While(c, b, nx) => { if scan_init_from(mode, b, bs, bl, src, slots, ek, ps, pn) { return true }; s = nx }
          Stmt::Loop(b, nx) => { if scan_init_from(mode, b, bs, bl, src, slots, ek, ps, pn) { return true }; s = nx }
          Stmt::Unchecked(b, nx) => { if scan_init_from(mode, b, bs, bl, src, slots, ek, ps, pn) { return true }; s = nx }
          Stmt::AllocWith(ae, b, nx) => { if scan_init_from(mode, b, bs, bl, src, slots, ek, ps, pn) { return true }; s = nx }
          Stmt::If(c, th, el, nx) => {
            if scan_init_from(mode, th, bs, bl, src, slots, ek, ps, pn) { return true }
            if scan_init_from(mode, el, bs, bl, src, slots, ek, ps, pn) { return true }
            s = nx
          }
          Stmt::Match(sc, ah, nx) => {
            mut arm : Option(ptr(mut Arm)) = ah
            loop { match arm { Some(armq) => { am := deref(arm_p(armq)); if scan_init_from(mode, am.body_stmts, bs, bl, src, slots, ek, ps, pn) { return true }; arm = am.next }; None => { break } } }
            s = nx
          }
          Stmt::For(fns, fnl, flo, fhi, fb, nx) => { if scan_init_from(mode, fb, bs, bl, src, slots, ek, ps, pn) { return true }; s = nx }
          Stmt::CompIf(ccond, cthen, celse, nx) => {
            if scan_init_from(mode, cthen, bs, bl, src, slots, ek, ps, pn) { return true }
            if scan_init_from(mode, celse, bs, bl, src, slots, ek, ps, pn) { return true }
            s = nx
          }
          Stmt::CompFor(cvs, cvl, civ, cb, nx) => { if scan_init_from(mode, cb, bs, bl, src, slots, ek, ps, pn) { return true }; s = nx }
          Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => { if scan_init_from(mode, rb, bs, bl, src, slots, ek, ps, pn) { return true }; s = nx }
          Stmt::CompMatch(cmsc, cmah, nx) => {
            mut car : Option(ptr(mut Arm)) = cmah
            loop { match car { Some(carq) => { cam := deref(arm_p(carq)); if scan_init_from(mode, cam.body_stmts, bs, bl, src, slots, ek, ps, pn) { return true }; car = cam.next }; None => { break } } }
            s = nx
          }
          Stmt::Break(_bv, _bd, nx) => { s = nx }
          Stmt::Continue(_cd, nx) => { s = nx }
          Stmt::ExprStmt(e, nx) => { s = nx }
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => { s = nx }
          Stmt::FieldPathAssign(pl, fpv, nx) => { s = nx }
          Stmt::Return(rv, nx) => { s = nx }
          Stmt::DerefAssign(ptr, val, nx) => { s = nx }
          Stmt::IndexAssign(ib, ii, iv, nx) => { s = nx }
          Stmt::IndexFieldAssign(fia, fii, ifs, ifl, fiv, nx) => { s = nx }
        }
      }
      None => { break }
    }
  }
  false
}

## Is `v` the name `[bs, bs+bl)` itself?
expr_is_var := fn(v : ptr(Expr), bs : usize, bl : usize, src : ptr(u8)) -> bool {
  vn := var_name_span(v)
  vn.n != 0 and lower_ctx::streq(src, vn.s, vn.n, bs, bl)
}

## Is `v` `deref` of the name `[bs, bs+bl)`?
expr_derefs_var := fn(v : ptr(Expr), bs : usize, bl : usize, src : ptr(u8)) -> bool {
  match deref(v) {
    Expr::Deref(p) => { return expr_is_var(p, bs, bl, src) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::Bin | Expr::If | Expr::Match | Expr::Call
      | Expr::StructLit | Expr::Field | Expr::EnumLit | Expr::AddrOf | Expr::StrLit | Expr::ArrayLit
      | Expr::Index | Expr::Try | Expr::FloatLit | Expr::Slice | Expr::CompField | Expr::Unchecked
      | Expr::Lambda | Expr::FnRef | Expr::Bitcast | Expr::Loop => { return false }
  }
}

## Give the local `[ns, ns+nl)` the pointer kind `ek` over `[ps, ps+pn)` when its slot is still the
## untyped one-word scalar a copy of an untyped binding took (same frame word, so no layout moves).
retype_ptr_copy := fn(slots : ptr(SVec), src : ptr(u8), ns : usize, nl : usize, ek : u8, ps : usize, pn : usize) {
  k := slot_of(slots, src, ns, nl)
  if k < 0 { return }
  ue := deref(svec_at(SlotEntry, slots, usize(k)))
  if not lower_ctx::streq(src, ue.ns, ue.nl, ns, nl) or ue.ek != 0 or ue.snl != 0 or ue.is_ref { return }
  deref(svec_at(SlotEntry, slots, usize(k))) = SlotEntry(ns = ue.ns, nl = ue.nl, off = ue.off, sns = ps, snl = pn, ek = ek, estride = ue.estride, eek = ue.eek, is_ref = false, tmod_s = ue.tmod_s, tmod_l = ue.tmod_l, pps = ue.pps, ppl = ue.ppl, is_param = ue.is_param)
}

## Drop the name of slot entry `k`, keeping its frame word (an arm-local binding's collect-time type
## must not leak to the rest of the function).
unname_slot := fn(slots : ptr(SVec), k : usize) {
  ue := deref(svec_at(SlotEntry, slots, k))
  slot_put(slots, k, SlotEntry(ns = 0, nl = 0, off = ue.off, sns = ue.sns, snl = ue.snl, ek = ue.ek, estride = ue.estride, eek = ue.eek, is_ref = ue.is_ref, tmod_s = ue.tmod_s, tmod_l = ue.tmod_l, pps = ue.pps, ppl = ue.ppl, is_param = ue.is_param))
}

## #1827 — the type a local's annotation `[ts, ts+tl)` NAMES: a bare type parameter of the instance
## being lowered is its argument (`T` at `T = ptr(Node)`), and an alias is what it stands for
## (`P := ptr(Node)`, Declarations §1.3, through `targ_unalias`). Any other spelling comes back unchanged,
## so a `ptr(Node)` written out keeps its own span.
ann_named_type := fn(src : ptr(u8), ts : usize, tl : usize, decls : ptr(rt::Vec), sub : ptr(Subst)) -> CSpan {
  mut s := ts
  mut n := tl
  if sub.gpl != 0 and sub.itl != 0 and lower_ctx::streq(src, s, n, sub.gps, sub.gpl) { s = sub.its ; n = sub.itl }
  else if sub.gpl2 != 0 and sub.itl2 != 0 and lower_ctx::streq(src, s, n, sub.gps2, sub.gpl2) { s = sub.its2 ; n = sub.itl2 }
  else if sub.gpl3 != 0 and sub.itl3 != 0 and lower_ctx::streq(src, s, n, sub.gps3, sub.gpl3) { s = sub.its3 ; n = sub.itl3 }
  u := targ_unalias(decls, src, s, n)
  CSpan(s = u.s, n = u.n)
}

## The type of the local `ns` a value loop initializes, when it is a struct or an enum of one word: its
## annotation, else what the checker recorded for the loop; 0/0 for any other local. Without a slot of that
## type a later copy or argument reads the local as a scalar.
loop_word_type := fn(v : ptr(Expr), src : ptr(u8), ns : usize, nl : usize, decls : ptr(rt::Vec), a : rt::Arena, synth : ptr(mut rt::Arena), sub : ptr(Subst)) -> CSpan {
  if not gives_loop(v) { return CSpan(s = 0, n = 0) }
  at : ast::LocalTypeSpan = local_type_span(src, ns, nl)
  mut ts := at.s
  mut tn := at.n
  if tn == 0 {
    sp : ir::TySpell = ir::sty_spell_get_cur(v)
    if not ir::spell_is_text(sp) { return CSpan(s = 0, n = 0) }
    ts = sp.s
    tn = sp.n
  }
  one_word_agg_type(ts, tn, src, decls, a, synth, sub)
}
## The type `[ts, tn)` through this instance, when it is a struct or an enum of one word; 0/0 for any other.
one_word_agg_type := fn(ts : usize, tn : usize, src : ptr(u8), decls : ptr(rt::Vec), a : rt::Arena, synth : ptr(mut rt::Arena), sub : ptr(Subst)) -> CSpan {
  t := ann_named_type(src, ts, tn, decls, sub)
  if is_niche_folded(src, t.s, t.n) { return CSpan(s = 0, n = 0) }
  b := base_type_name(src, t.s, t.n)
  if is_union_decl(decls, src, b.s, b.n) { return CSpan(s = 0, n = 0) }
  if struct_decl_of(decls, src, b.s, b.n) >= 0 {
    g := subst_inst_struct_span(t.s, t.n, decls, src, synth, sub)
    mut rs := t.s
    mut rn := t.n
    if g.n != 0 { rs = g.s ; rn = g.n }
    if struct_words(decls, src, rs, rn, a) == 1 { return CSpan(s = rs, n = rn) }
    return CSpan(s = 0, n = 0)
  }
  if enum_decl_of(decls, src, b.s, b.n) >= 0 and enum_inst_words(decls, src, t.s, t.n, a) == 0 { return t }
  CSpan(s = 0, n = 0)
}
## The element type of `e := s[i]` over a view held as a struct (`named_view_elem`), when the element is a struct or
## an enum of exactly one word; 0/0 for any other value. In a scalar slot its fields would be read off the slot
## beside it.
view_word_elem_type := fn(v : ptr(Expr), slots : ptr(SVec), src : ptr(u8), decls : ptr(rt::Vec), a : rt::Arena, synth : ptr(mut rt::Arena), sub : ptr(Subst)) -> CSpan {
  ix := field_base_index(v)
  if not ix.is_ix { return CSpan(s = 0, n = 0) }
  vn := var_name_span(ix.arr)
  if vn.n == 0 or slot_of(slots, src, vn.s, vn.n) < 0 { return CSpan(s = 0, n = 0) }
  ent := deref(svec_at(SlotEntry, slots, entry_of(slots, src, vn.s, vn.n)))
  bn := base_type_name(src, ent.sns, ent.snl)
  if ent.ek != 2 or str_at((src + bn.s), bn.n) != "Slice" { return CSpan(s = 0, n = 0) }
  et := typearg_at(src, bn.s, bn.n, 0)
  if et.n == 0 { return CSpan(s = 0, n = 0) }
  t := one_word_agg_type(et.s, et.n, src, decls, a, synth, sub)
  b := base_type_name(src, t.s, t.n)
  if t.n != 0 and struct_decl_of(decls, src, b.s, b.n) >= 0 and standard_struct_bytes(decls, src, b.s, b.n, a) != 8 { return CSpan(s = 0, n = 0) }
  t
}
## #2246 — the locals of a value loop's body (`x := loop { … }`, `f(loop { … })`). A `:=` there opens a new
## name (Declarations §6.1), so each local gets a slot of its own even where the function has one of that
## name: the entries it would find are out of reach while the body is collected, and the body's own are out of
## reach everywhere else (`hide_slot`). The loop and its run of entries go into the comptime table
## (`bind_value_loop`), which costs no frame word; the emitter opens that run for the body
## (`value_loop_slots`).
pub collect_loop_body := fn(slots : ptr(SVec), body : ptr(mut Stmt), src : ptr(u8), decls : ptr(rt::Vec), a : rt::Arena, synth : ptr(mut rt::Arena), sub : ptr(Subst), ctslots : ptr(SVec)) {
  collect_own_run(slots, body, SLOT_RUN_LOOP, src, decls, a, synth, sub, ctslots)
}
## `collect_loop_body` for the statement list `body`, recorded as `kind`.
collect_own_run := fn(slots : ptr(SVec), body : ptr(mut Stmt), kind : u8, src : ptr(u8), decls : ptr(rt::Vec), a : rt::Arena, synth : ptr(mut rt::Arena), sub : ptr(Subst), ctslots : ptr(SVec)) {
  lo := svec_len(slots)
  mut hid := SVec(base = 0, len = 0, cap = 0, arena = deref(slots).arena)
  svec_new(hid, deref(slots).arena, 8)
  mut bad := loop_locals_hide(Option.Some(body), false, body, slots, ptr(hid), ctslots, src)
  if bad == 0 { bad = payload_local(Option.Some(body), ctslots, src) }
  collect_slots(deref(slots), Option.Some(body), src, decls, a, synth, sub, ctslots)
  mut i : usize = 0
  while i < svec_len(ptr(hid)) {
    he := deref(svec_at(SlotEntry, ptr(hid), i))
    mut en := deref(slot_at(slots, he.off))
    en.nl = he.nl
    slot_put(slots, he.off, en)
    i += 1
  }
  hi := svec_len(slots)
  for k in lo..hi { hide_slot(slots, k) }
  bind_slot_run(deref(ctslots), body, lo, hi, bad, kind)
}

## Put the slot of an outer local out of reach of the value-loop body `body` for each name declared there, in a
## nested block (`inner`) too: `hid` keeps the name's length and its entry. Where the body also uses the outer
## local, the nested block that declares the name gets a run of its own (`mark_block`) and the slot stays. So
## does a nested block that declares a name the body's own list declares: they are two locals.
## Returns the first declaration that needs the outer local in its own list, whose name is a compile-time one or
## a `for` variable's the body also uses, else 0.
loop_locals_hide := fn(head : Option(ptr(mut Stmt)), inner : bool, body : ptr(mut Stmt), slots : ptr(SVec), hid : ptr(SVec), ctslots : ptr(SVec), src : ptr(u8)) -> usize {
  mut s : Option(ptr(mut Stmt)) = head
  mut bad : usize = 0
  loop {
    match s {
      Some(sq) => {
        mut r : usize = 0
        match deref(sq) {
          Stmt::Assign(ns, nl, _v, _nx) => {
            if not assign_is_reassign(src, ns, nl) {
              if inner and list_declares(Option.Some(body), src, ns, nl) {
                mark_block(ctslots, head)
              } else if inner and stmts_use_name(Option.Some(body), src, ns, nl) {
                ## without a slot of the name yet, a use of it is a constant's or a later local's
                if slot_of(slots, src, ns, nl) >= 0 { mark_block(ctslots, head) }
              } else {
                r = loop_local_hide(ns, nl, body, slots, hid, src)
              }
              ## a compile-time name has no slot to set aside
              if not inner and comptime_slot_is(ctslots, src, ns, nl, ns) { r = ns }
            }
          }
          Stmt::While(_c, b, _nx) => { r = loop_locals_hide(b, true, body, slots, hid, ctslots, src) }
          Stmt::Loop(b, _nx) => { r = loop_locals_hide(b, true, body, slots, hid, ctslots, src) }
          Stmt::Unchecked(b, _nx) => { r = loop_locals_hide(b, true, body, slots, hid, ctslots, src) }
          Stmt::AllocWith(_e, b, _nx) => { r = loop_locals_hide(b, true, body, slots, hid, ctslots, src) }
          Stmt::CompFor(_vs, _vl, _iv, b, _nx) => { r = loop_locals_hide(b, true, body, slots, hid, ctslots, src) }
          Stmt::CompForRange(_vs, _vl, _lo, _hi, b, _nx) => { r = loop_locals_hide(b, true, body, slots, hid, ctslots, src) }
          Stmt::For(vs, vl, _lo, _hi, b, _nx) => {
            r = loop_local_hide(vs, vl, body, slots, hid, src)
            rb := loop_locals_hide(b, true, body, slots, hid, ctslots, src)
            if r == 0 { r = rb }
          }
          Stmt::If(_c, th, el, _nx) => {
            r = loop_locals_hide(th, true, body, slots, hid, ctslots, src)
            re := loop_locals_hide(el, true, body, slots, hid, ctslots, src)
            if r == 0 { r = re }
          }
          Stmt::CompIf(_c, th, el, _nx) => {
            r = loop_locals_hide(th, true, body, slots, hid, ctslots, src)
            re := loop_locals_hide(el, true, body, slots, hid, ctslots, src)
            if r == 0 { r = re }
          }
          Stmt::Match(_sc, ah, _nx) => { r = arms_locals_hide(ah, body, slots, hid, ctslots, src) }
          Stmt::CompMatch(_sc, ah, _nx) => { r = arms_locals_hide(ah, body, slots, hid, ctslots, src) }
          Stmt::FieldAssign | Stmt::Return | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign
            | Stmt::FieldPathAssign | Stmt::Break | Stmt::Continue | Stmt::ExprStmt => {}
        }
        if bad == 0 { bad = r }
        s = stmt_next(sq)
      }
      None => { break }
    }
  }
  bad
}
## Does the statement list `head` itself, not a block in it, declare a local of the name `[ns, ns+nl)`?
list_declares := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize) -> bool {
  mut s : Option(ptr(mut Stmt)) = head
  loop {
    match s {
      Some(sq) => {
        match deref(sq) {
          Stmt::Assign(ds, dl, _v, _nx) => {
            if lower_ctx::streq(src, ds, dl, ns, nl) and not assign_is_reassign(src, ds, dl) { return true }
          }
          Stmt::While | Stmt::FieldAssign | Stmt::Return | Stmt::If | Stmt::Match | Stmt::For
            | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign
            | Stmt::Loop | Stmt::Break | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf | Stmt::CompFor
            | Stmt::CompMatch | Stmt::CompForRange | Stmt::Unchecked | Stmt::AllocWith => {}
        }
        s = stmt_next(sq)
      }
      None => { break }
    }
  }
  false
}
## Mark the statement list `head` for a run of its own: `collect_slots` collects it so when it gets there.
mark_block := fn(cts : ptr(SVec), head : Option(ptr(mut Stmt))) {
  match head {
    Some(hq) => { if slot_run_of(cts, hq, SLOT_RUN_MARK) < 0 { bind_slot_run(deref(cts), hq, 0, 0, 0, SLOT_RUN_MARK) } }
    None => {}
  }
}
arms_locals_hide := fn(head : Option(ptr(mut Arm)), body : ptr(mut Stmt), slots : ptr(SVec), hid : ptr(SVec), ctslots : ptr(SVec), src : ptr(u8)) -> usize {
  mut arm : Option(ptr(mut Arm)) = head
  mut bad : usize = 0
  loop {
    match arm {
      Some(aq) => {
        am := deref(arm_p(aq))
        r := loop_locals_hide(am.body_stmts, true, body, slots, hid, ctslots, src)
        if bad == 0 { bad = r }
        arm = am.next
      }
      None => { break }
    }
  }
  bad
}
loop_local_hide := fn(ns : usize, nl : usize, body : ptr(mut Stmt), slots : ptr(SVec), hid : ptr(SVec), src : ptr(u8)) -> usize {
  if slot_of(slots, src, ns, nl) < 0 { return 0 }
  k := entry_of(slots, src, ns, nl)
  mut he := deref(svec_at(SlotEntry, slots, k))
  he.off = k
  svec_push(deref(hid), he)
  hide_slot(slots, k)
  if ast::binding_is_comptime(src, ns) or stmts_use_name(Option.Some(body), src, ns, nl) { return ns }
  0
}

## The payload names of the value `match` arms around a value loop. An arm's payload has its slot only while
## the arm is emitted, so a body's local whose own layout hangs on one cannot be sized here. They are kept in
## the comptime table (`ek` 251, the name out of reach of its lookups) for as long as the arm is collected.
open_payloads := fn(cts : ptr(SVec), head : Option(ptr(mut Bind))) {
  if deref(cts).cap == 0 { svec_new(deref(cts), deref(cts).arena, 8) }
  mut b : Option(ptr(mut Bind)) = head
  loop {
    match b {
      Some(bq) => {
        svec_push(deref(cts), SlotEntry(ns = bnd_ns(bq), nl = bnd_nl(bq), off = 0, sns = 0, snl = 0, ek = 251, estride = 0, eek = 0, is_ref = false))
        hide_slot(cts, svec_len(cts) - 1)
        b = bnd_next(bq)
      }
      None => { break }
    }
  }
}
close_payloads := fn(cts : ptr(SVec), from : usize) {
  for k in from..svec_len(cts) {
    mut e := deref(slot_at(cts, k))
    if e.ek == 251 { e.ek = SLOT_RUN_SPENT ; slot_put(cts, k, e) }
  }
}
payload_named := fn(cts : ptr(SVec), src : ptr(u8), s : usize, n : usize) -> bool {
  for k in 0..svec_len(cts) {
    e := deref(svec_at(SlotEntry, cts, k))
    if e.ek == 251 and lower_ctx::streq(src, e.ns, e.nl - SLOT_HIDDEN, s, n) { return true }
  }
  false
}
uses_payload := fn(cts : ptr(SVec), src : ptr(u8), e : ptr(Expr)) -> bool {
  for k in 0..svec_len(cts) {
    en := deref(svec_at(SlotEntry, cts, k))
    if en.ek == 251 and expr_uses_name(e, src, en.ns, en.nl - SLOT_HIDDEN) { return true }
  }
  false
}
## Does the declaration `ns := v` in a value loop's body take a payload's name, or its layout from one? An
## annotated local is sized by its annotation, and a `bool` or a whole-word integer takes one untyped word.
local_hangs_on_payload := fn(cts : ptr(SVec), src : ptr(u8), ns : usize, nl : usize, v : ptr(Expr)) -> bool {
  if assign_is_reassign(src, ns, nl) { return false }
  if payload_named(cts, src, ns, nl) { return true }
  if ast::decl_is_annotated(src, ns, nl) or not uses_payload(cts, src, v) { return false }
  vt : ir::VTy = ir::sty_get_cur(v)
  match vt.cls {
    VcBool => { false }
    VcInt => { vt.bytes != 8 }
    VcLit | VcPtr | VcFloat | VcAgg | VcAbsent | VcUnknown => { true }
  }
}
arms_first_bind := fn(head : Option(ptr(mut Arm))) -> usize {
  mut arm : Option(ptr(mut Arm)) = head
  loop {
    match arm {
      Some(aq) => {
        am := deref(arm_p(aq))
        match am.binds_head { Some(bq) => { return bnd_ns(bq) }; None => {} }
        arm = am.next
      }
      None => { break }
    }
  }
  0
}

## The first local of a value-loop body, at any depth, that hangs on a payload (`local_hangs_on_payload`), else 0.
payload_local := fn(head : Option(ptr(mut Stmt)), ctslots : ptr(SVec), src : ptr(u8)) -> usize {
  mut s : Option(ptr(mut Stmt)) = head
  mut r : usize = 0
  loop {
    match s {
      Some(sq) => {
        match deref(sq) {
          Stmt::Assign(ns, nl, v, _nx) => {
            if local_hangs_on_payload(ctslots, src, ns, nl, v) { return ns }
          }
          Stmt::While(_c, b, _nx) => { r = payload_local(b, ctslots, src) }
          Stmt::Loop(b, _nx) => { r = payload_local(b, ctslots, src) }
          Stmt::Unchecked(b, _nx) => { r = payload_local(b, ctslots, src) }
          Stmt::AllocWith(_e, b, _nx) => { r = payload_local(b, ctslots, src) }
          Stmt::CompFor(_vs, _vl, _iv, b, _nx) => { r = payload_local(b, ctslots, src) }
          Stmt::CompForRange(_vs, _vl, _lo, _hi, b, _nx) => { r = payload_local(b, ctslots, src) }
          Stmt::For(vs, vl, lo, _hi, b, _nx) => {
            if uses_payload(ctslots, src, lo) or payload_named(ctslots, src, vs, vl) { return vs }
            r = payload_local(b, ctslots, src)
          }
          Stmt::If(_c, th, el, _nx) => {
            r = payload_local(th, ctslots, src)
            if r == 0 { r = payload_local(el, ctslots, src) }
          }
          Stmt::CompIf(_c, th, el, _nx) => {
            r = payload_local(th, ctslots, src)
            if r == 0 { r = payload_local(el, ctslots, src) }
          }
          Stmt::Match(sc, ah, _nx) => {
            if uses_payload(ctslots, src, sc) { r = arms_first_bind(ah) }
            if r == 0 { r = arms_payload_local(ah, ctslots, src) }
          }
          Stmt::CompMatch(_sc, ah, _nx) => { r = arms_payload_local(ah, ctslots, src) }
          Stmt::FieldAssign | Stmt::Return | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign
            | Stmt::FieldPathAssign | Stmt::Break | Stmt::Continue | Stmt::ExprStmt => {}
        }
        if r != 0 { return r }
        s = stmt_next(sq)
      }
      None => { break }
    }
  }
  0
}
arms_payload_local := fn(head : Option(ptr(mut Arm)), ctslots : ptr(SVec), src : ptr(u8)) -> usize {
  mut arm : Option(ptr(mut Arm)) = head
  loop {
    match arm {
      Some(aq) => {
        am := deref(arm_p(aq))
        r := payload_local(am.body_stmts, ctslots, src)
        if r != 0 { return r }
        arm = am.next
      }
      None => { break }
    }
  }
  0
}

## Does `e`, the statement `sq` (without its successors), a statement list, an argument list or an arm list read
## or write the local `[ns, ns+nl)` of an enclosing block? A list's own declaration of the name ends the outer
## one's reach there (Declarations §6.1), once its value is evaluated.
expr_uses_name := fn(e : ptr(Expr), src : ptr(u8), ns : usize, nl : usize) -> bool {
  if not ir::expr_present(e) { return false }
  match deref(e) {
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::FnRef => { false }
    Expr::Var(s, n) => { lower_ctx::streq(src, s, n, ns, nl) }
    Expr::Bin(_o, l, r) => { expr_uses_name(l, src, ns, nl) or expr_uses_name(r, src, ns, nl) }
    Expr::If(c, t, f) => { expr_uses_name(c, src, ns, nl) or expr_uses_name(t, src, ns, nl) or expr_uses_name(f, src, ns, nl) }
    Expr::Match(sc, ah) => { expr_uses_name(sc, src, ns, nl) or arms_use_name(ah, src, ns, nl) }
    Expr::Call(cs, cl, _n, g) => { lower_ctx::streq(src, cs, cl, ns, nl) or args_use_name(g, src, ns, nl) }
    Expr::StructLit(_s, _l, _n, g) => { args_use_name(g, src, ns, nl) }
    Expr::Field(b, _fs, _fl) => { expr_uses_name(b, src, ns, nl) }
    Expr::EnumLit(_es, _el, _vs, _vl, _n, g) => { args_use_name(g, src, ns, nl) }
    Expr::AddrOf(p) => { expr_uses_name(p, src, ns, nl) }
    Expr::Deref(p) => { expr_uses_name(p, src, ns, nl) }
    Expr::ArrayLit(_n, g) => { args_use_name(g, src, ns, nl) }
    Expr::Index(b, i) => { expr_uses_name(b, src, ns, nl) or expr_uses_name(i, src, ns, nl) }
    Expr::Try(i) => { expr_uses_name(i, src, ns, nl) }
    Expr::Slice(b, l, h) => { expr_uses_name(b, src, ns, nl) or expr_uses_name(l, src, ns, nl) or expr_uses_name(h, src, ns, nl) }
    Expr::CompField(b, i) => { expr_uses_name(b, src, ns, nl) or expr_uses_name(i, src, ns, nl) }
    Expr::Unchecked(i) => { expr_uses_name(i, src, ns, nl) }
    Expr::Lambda(_p, _ph, _rs, _rl, b, v) => { stmts_use_name(b, src, ns, nl) or expr_uses_name(v, src, ns, nl) }
    Expr::Bitcast(i, _s, _n) => { expr_uses_name(i, src, ns, nl) }
    Expr::Loop(b) => { stmts_use_name(b, src, ns, nl) }
  }
}
stmt_uses_name := fn(sq : ptr(mut Stmt), src : ptr(u8), ns : usize, nl : usize) -> bool {
  match deref(sq) {
    Stmt::Assign(s, n, v, _nx) => { lower_ctx::streq(src, s, n, ns, nl) or expr_uses_name(v, src, ns, nl) }
    Stmt::While(c, b, _nx) => { expr_uses_name(c, src, ns, nl) or stmts_use_name(b, src, ns, nl) }
    Stmt::FieldAssign(s, n, _fs, _fl, v, _nx) => { lower_ctx::streq(src, s, n, ns, nl) or expr_uses_name(v, src, ns, nl) }
    Stmt::Return(v, _nx) => { expr_uses_name(v, src, ns, nl) }
    Stmt::If(c, t, f, _nx) => { expr_uses_name(c, src, ns, nl) or stmts_use_name(t, src, ns, nl) or stmts_use_name(f, src, ns, nl) }
    Stmt::Match(sc, ah, _nx) => { expr_uses_name(sc, src, ns, nl) or arms_use_name(ah, src, ns, nl) }
    Stmt::For(vs, vl, l, h, b, _nx) => {
      if expr_uses_name(l, src, ns, nl) or expr_uses_name(h, src, ns, nl) { return true }
      not lower_ctx::streq(src, vs, vl, ns, nl) and stmts_use_name(b, src, ns, nl)
    }
    Stmt::DerefAssign(p, v, _nx) => { expr_uses_name(p, src, ns, nl) or expr_uses_name(v, src, ns, nl) }
    Stmt::IndexAssign(b, i, v, _nx) => { expr_uses_name(b, src, ns, nl) or expr_uses_name(i, src, ns, nl) or expr_uses_name(v, src, ns, nl) }
    Stmt::IndexFieldAssign(b, i, _fs, _fl, v, _nx) => { expr_uses_name(b, src, ns, nl) or expr_uses_name(i, src, ns, nl) or expr_uses_name(v, src, ns, nl) }
    Stmt::FieldPathAssign(p, v, _nx) => { expr_uses_name(p, src, ns, nl) or expr_uses_name(v, src, ns, nl) }
    Stmt::Loop(b, _nx) => { stmts_use_name(b, src, ns, nl) }
    Stmt::Break(v, _d, _nx) => { expr_uses_name(v, src, ns, nl) }
    Stmt::Continue => { false }
    Stmt::ExprStmt(e, _nx) => { expr_uses_name(e, src, ns, nl) }
    Stmt::CompIf(c, t, f, _nx) => { expr_uses_name(c, src, ns, nl) or stmts_use_name(t, src, ns, nl) or stmts_use_name(f, src, ns, nl) }
    Stmt::CompFor(_vs, _vl, _iv, b, _nx) => { stmts_use_name(b, src, ns, nl) }
    Stmt::CompMatch(sc, ah, _nx) => { expr_uses_name(sc, src, ns, nl) or arms_use_name(ah, src, ns, nl) }
    Stmt::CompForRange(_vs, _vl, l, h, b, _nx) => { expr_uses_name(l, src, ns, nl) or expr_uses_name(h, src, ns, nl) or stmts_use_name(b, src, ns, nl) }
    Stmt::Unchecked(b, _nx) => { stmts_use_name(b, src, ns, nl) }
    Stmt::AllocWith(e, b, _nx) => { expr_uses_name(e, src, ns, nl) or stmts_use_name(b, src, ns, nl) }
  }
}
stmts_use_name := fn(head : Option(ptr(mut Stmt)), src : ptr(u8), ns : usize, nl : usize) -> bool {
  mut s : Option(ptr(mut Stmt)) = head
  loop {
    match s {
      Some(sq) => {
        match deref(sq) {
          Stmt::Assign(ds, dl, v, _nx) => {
            if expr_uses_name(v, src, ns, nl) { return true }
            if lower_ctx::streq(src, ds, dl, ns, nl) { return assign_is_reassign(src, ds, dl) }
          }
          Stmt::While | Stmt::FieldAssign | Stmt::Return | Stmt::If | Stmt::Match | Stmt::For
            | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign
            | Stmt::Loop | Stmt::Break | Stmt::Continue | Stmt::ExprStmt | Stmt::CompIf | Stmt::CompFor
            | Stmt::CompMatch | Stmt::CompForRange | Stmt::Unchecked | Stmt::AllocWith => {
            if stmt_uses_name(sq, src, ns, nl) { return true }
          }
        }
        s = stmt_next(sq)
      }
      None => { break }
    }
  }
  false
}
args_use_name := fn(head : Option(ptr(mut Arg)), src : ptr(u8), ns : usize, nl : usize) -> bool {
  mut g : Option(ptr(mut Arg)) = head
  loop {
    match g {
      Some(gq) => { ga := deref(arg_p(gq)); if expr_uses_name(ga.e, src, ns, nl) { return true } ; g = ga.next }
      None => { break }
    }
  }
  false
}
arms_use_name := fn(head : Option(ptr(mut Arm)), src : ptr(u8), ns : usize, nl : usize) -> bool {
  mut arm : Option(ptr(mut Arm)) = head
  loop {
    match arm {
      Some(aq) => {
        am := deref(arm_p(aq))
        if expr_uses_name(am.body, src, ns, nl) or stmts_use_name(am.body_stmts, src, ns, nl) { return true }
        arm = am.next
      }
      None => { break }
    }
  }
  false
}

## The value loops in the expression `e`, each body collected by `collect_loop_body`.
pub collect_value_slots := fn(slots : ptr(SVec), e : ptr(Expr), src : ptr(u8), decls : ptr(rt::Vec), a : rt::Arena, synth : ptr(mut rt::Arena), sub : ptr(Subst), ctslots : ptr(SVec)) {
  if not ir::expr_present(e) { return }
  match deref(e) {
    Expr::Loop(b) => {
      match b {
        Some(bq) => { collect_loop_body(slots, bq, src, decls, a, synth, sub, ctslots) }
        None => {}
      }
    }
    Expr::Unchecked(i) => { collect_value_slots(slots, i, src, decls, a, synth, sub, ctslots) }
    Expr::Bitcast(i, _s, _n) => { collect_value_slots(slots, i, src, decls, a, synth, sub, ctslots) }
    Expr::Try(i) => { collect_value_slots(slots, i, src, decls, a, synth, sub, ctslots) }
    Expr::Deref(i) => { collect_value_slots(slots, i, src, decls, a, synth, sub, ctslots) }
    Expr::AddrOf(i) => { collect_value_slots(slots, i, src, decls, a, synth, sub, ctslots) }
    Expr::Field(i, _fs, _fl) => { collect_value_slots(slots, i, src, decls, a, synth, sub, ctslots) }
    Expr::Bin(_o, l, r) => {
      collect_value_slots(slots, l, src, decls, a, synth, sub, ctslots)
      collect_value_slots(slots, r, src, decls, a, synth, sub, ctslots)
    }
    Expr::Index(l, r) => {
      collect_value_slots(slots, l, src, decls, a, synth, sub, ctslots)
      collect_value_slots(slots, r, src, decls, a, synth, sub, ctslots)
    }
    Expr::If(c, t, f) => {
      collect_value_slots(slots, c, src, decls, a, synth, sub, ctslots)
      collect_value_slots(slots, t, src, decls, a, synth, sub, ctslots)
      collect_value_slots(slots, f, src, decls, a, synth, sub, ctslots)
    }
    Expr::Slice(b, l, h) => {
      collect_value_slots(slots, b, src, decls, a, synth, sub, ctslots)
      collect_value_slots(slots, l, src, decls, a, synth, sub, ctslots)
      collect_value_slots(slots, h, src, decls, a, synth, sub, ctslots)
    }
    Expr::Match(sc, ah) => {
      collect_value_slots(slots, sc, src, decls, a, synth, sub, ctslots)
      mut arm : Option(ptr(mut Arm)) = ah
      loop {
        match arm {
          Some(aq) => {
            am := deref(arm_p(aq))
            from := svec_len(ctslots)
            open_payloads(ctslots, am.binds_head)
            collect_value_slots(slots, am.body, src, decls, a, synth, sub, ctslots)
            close_payloads(ctslots, from)
            arm = am.next
          }
          None => { break }
        }
      }
    }
    Expr::Call(_s, _l, _n, g) => { collect_arg_slots(slots, g, src, decls, a, synth, sub, ctslots) }
    Expr::StructLit(_s, _l, _n, g) => { collect_part_slots(slots, g, src, decls, a, synth, sub, ctslots) }
    Expr::EnumLit(_es, _el, _vs, _vl, _n, g) => { collect_part_slots(slots, g, src, decls, a, synth, sub, ctslots) }
    Expr::ArrayLit(_n, g) => { collect_part_slots(slots, g, src, decls, a, synth, sub, ctslots) }
    Expr::Num | Expr::BoolLit | Expr::Var | Expr::StrLit | Expr::FloatLit | Expr::CompField | Expr::Lambda
      | Expr::FnRef => {}
  }
}
## The value loops in the parts of a literal. Each part is stored into a word of the literal's own.
collect_part_slots := fn(slots : ptr(SVec), head : Option(ptr(mut Arg)), src : ptr(u8), decls : ptr(rt::Vec), a : rt::Arena, synth : ptr(mut rt::Arena), sub : ptr(Subst), ctslots : ptr(SVec)) {
  collect_arg_slots(slots, head, src, decls, a, synth, sub, ctslots)
  mut g : Option(ptr(mut Arg)) = head
  loop {
    match g {
      Some(gq) => { ga := deref(arg_p(gq)); take_loop_word(ctslots, ga.e); g = ga.next }
      None => { break }
    }
  }
}
collect_arg_slots := fn(slots : ptr(SVec), head : Option(ptr(mut Arg)), src : ptr(u8), decls : ptr(rt::Vec), a : rt::Arena, synth : ptr(mut rt::Arena), sub : ptr(Subst), ctslots : ptr(SVec)) {
  mut g : Option(ptr(mut Arg)) = head
  loop {
    match g {
      Some(gq) => { ga := deref(arg_p(gq)); collect_value_slots(slots, ga.e, src, decls, a, synth, sub, ctslots); g = ga.next }
      None => { break }
    }
  }
}

pub collect_slots := fn(in out slots : SVec, head : Option(ptr(mut Stmt)), src : ptr(u8), decls : ptr(rt::Vec), a : rt::Arena, synth : ptr(mut rt::Arena), sub : ptr(Subst), ctslots : ptr(SVec)) {
  match head {
    Some(hq) => {
      m := slot_run_of(ctslots, hq, SLOT_RUN_MARK)
      if m >= 0 {
        slot_run_become(ctslots, usize(m), SLOT_RUN_SPENT)
        collect_own_run(ptr(slots), hq, SLOT_RUN_BLOCK, src, decls, a, synth, sub, ctslots)
        return
      }
    }
    None => {}
  }
  mut s : Option(ptr(mut Stmt)) = head
  loop {
    match s {
      Some(sq) => {
        st := deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ns, nl, v, nx) => {
            collect_value_slots(ptr(slots), v, src, decls, a, synth, sub, ctslots)
            ## A scalar `comptime` binding is erased after semantic validation. Record its value in the
            ## separate compile-time table and deliberately skip the ordinary frame-slot classifiers.
            if local_is_comptime(src, ns) {
              bind_comptime_slot(deref(ctslots), src, ns, nl, v)
              s = nx
              continue
            }
            ## A later ordinary binding shadows an earlier comptime binding. Record that event in the
            ## side table before reserving the ordinary frame slot; lookup uses the event's source offset,
            ## so uses in an earlier branch still see the earlier comptime value.
            bind_comptime_shadow(deref(ctslots), ns, nl)
            ## A `name := S(…)` binding gets a struct slot (base + nfields reserved); a
            ## `name := E.V(…)` binding gets an enum slot (base + 1 discriminant + max_arity
            ## payload words reserved); any other value is a scalar single slot.
            ## resolve a module-CONSTANT Var RHS to its value (`p := ORIGIN` / `s := MSG`) so the binding
            ## sizes `p` by the const's struct/str value — the copy rides the existing struct-lit/str-lit path.
            if local_is_uninit(src, ns, nl) {
              if is_module_mut_global(decls, src, ns, nl) == false { bind_uninit_slot(slots, src, ns, nl, decls, a) }
              s = nx
              continue
            }
            ## A module-level const STRUCT field is not a bare Var, so const_rhs cannot resolve it. Ask the
            ## same `const_field_rhs` emit_st_assign asks before any slot-shape classifier runs; otherwise
            ## `v := app.version` reserves one scalar word even though its const field is a two-word str
            ## view, and the later call ABI passes `v`'s ptr word instead of its pair address. (#716: the
            ## inline `match deref(v)` this replaces never took its `Field` arm — see the helper.)
            mut v := const_field_rhs(const_rhs_sized(v, decls, src, ptr(slots), ctslots, ns), decls, src, a, ptr(slots), ctslots)
            ## #1139 — size `s := unchecked mk(…)` from the peeled aggregate-returning call, exactly
            ## as `emit_st_assign` stores it.
            v = granted_agg_call_rhs(v, decls, src, a).e
            rqa := require_agg_parts(v, decls, src, a)
            si := struct_lit_info(v)
            ei := enum_lit_info(v)
            ti := str_lit_info(v)
            ai := array_lit_info(v)
            if is_module_mut_global(decls, src, ns, nl) {
              ## a write to a MUTABLE module GLOBAL (`COUNTER = …`) — no local slot; the global is
              ## `.data`-addressed by label. (Never a `:=` binding: `mut NAME := …` is a module decl.)
            } else if slot_of(ptr(slots), src, ns, nl) < 0 and assign_is_reassign(src, ns, nl)
                      and gref_unresolved(decls, src, ns, nl) {
              ## Modules §3 — `NAME = v` where `NAME` is a global of a module this one may not address.
              ## Binding a slot here is what turned a cross-module write into a frame store that smashed
              ## the stack, so reject. A DECLARATION (`NAME := v` / `NAME : T = v`) is excluded above: it
              ## introduces a new local and legitimately shadows the global's spelling.
              reject_gref_unresolved(decls, src, ns, nl)
            } else if local_type_span(src, ns, nl).n != 0 and driver::d_is_dyn_annotation(src, local_type_span(src, ns, nl).s, local_type_span(src, ns, nl).n) {
              ## FN-11: `d : dyn fn(…)->R = dyn_over(…)` — a two-word {code, env} fat pair (dormant: src/lib
              ## declare no `dyn` type, so this never fires there → fixpoint-neutral).
              bind_dyn_slot(slots, src, ns, nl)
            } else if fnref_info(v).is_r and stmts_have_dyn_over(head, src, ns, nl, a) {
              ## FN-11: a static-closure STORE `s := fn(…){…}` (lifted to FnRef) consumed by
              ## `dyn_over(ptr(mut s))` — bind `s` as the capture ENV storage (ek 12). The capture COUNT is
              ## the lifted lambda's arity minus the `dyn` type's user-arg count (the captures are the trailing
              ## params d_try_capture appended); reserve that many env words. Fall back to 1 if the dyn local's
              ## type can't be recovered (single-capture, the prior behaviour).
              fr := fnref_info(v)
              nu := dyn_store_nuser(head, src, ns, nl, a)
              lidx := lam_idx_by_fnpos(decls, fr.fnpos)
              mut ncap := 1
              if lidx >= 0 and nu >= 0 {
                larity := deref(lower_ctx::decl_get(decls, usize(lidx))).arity
                if i64(larity) > nu { ncap = usize(i64(larity) - nu) }
              }
              bind_dyn_store_slot(slots, src, ns, nl, fr.fnpos, fr.ms, fr.ml, ncap)
            } else if rqa.ok {
              ## `r := R(U(…))` is an aggregate value even though the parser represents the constructor as a
              ## normal Call. Reserve the COMPLETE underlying layout; the require alias is nominally
              ## distinct but layout-identical to U (§8.1). Enum aliases must retain `ek = 3`, otherwise
              ## later match/argument/return consumers see a struct-sized block but lose the tag semantics.
              rk := require_agg_kind(decls, src, rqa.under.s, rqa.under.n)
              rw := require_agg_words(rqa.under, decls, src, a)
              if rk == 3 { bind_enum_slot(slots, decls, src, ns, nl, rqa.under.s, rqa.under.n, rw) }
              else { bind_struct_slot(slots, decls, src, ns, nl, rqa.under.s, rqa.under.n, rw) }
            } else if folded_bind_span(v, ptr(slots), decls, src, ns, nl, a).n != 0 {
              ## #775 — a NICHE-FOLDED `Option(ptr(T))` local is ONE word whatever initializes it: a call, a
              ## variant literal with a folded head, another folded local or parameter, a field read or
              ## `deref(p).f`. Recording the full `Option(ptr(T))` span (ek 3) is what routes the assignment to
              ## `emit_folded_option_assign` and a `match` to the folded dispatch. #789 — a bare `Option.None` /
              ## `Option.Some(q)` takes the local's own folded type (`folded_local_expect`), so re-assigning a
              ## folded local from one is the same one word, not a wider `[disc, payload]` re-binding.
              fvs := folded_bind_span(v, ptr(slots), decls, src, ns, nl, a)
              bind_enum_slot(slots, decls, src, ns, nl, fvs.s, fvs.n, 1)
            } else if si.is_s {
              ## Types §9.4: inside a generic INSTANCE a construction head over the callee's own type
              ## parameter (`b := Box(T)(v = x)`) resolves to the instantiation (`Box(P)`) — the raw
              ## `Box(T)` sizes the `v : T` field as ONE word, so the local reserved (and later read) a
              ## truncated aggregate. 0/0 → the raw span, byte-identical, for every other construction.
              gsi := subst_inst_struct_span(si.ss, si.sl, decls, src, synth, sub)
              mut sis := si.ss
              mut sin := si.sl
              if gsi.n != 0 { sis = gsi.s ; sin = gsi.n }
              nf := struct_words(decls, src, sis, sin, a)
              bind_struct_slot(slots, decls, src, ns, nl, sis, sin, nf)
            } else if ei.is_e and is_union_decl(decls, src, ei.es, ei.el) {
              ## RAW UNION construction `u := U.m(value)` (spec Types §6.3) — the write form parses as the SAME
              ## variant-ctor `EnumLit` as an enum. Bind a struct-LIKE slot (ek 2) carrying the union TYPE span
              ## and sized by the union's MAX member width (`union_words`, NO discriminant — untagged overlap),
              ## so a later read `u.m` resolves via the struct field path with `field_word_offset → 0` (every
              ## member at offset 0). Dormant for the self-host build (`src/`+`lib/` declare no union).
              bind_struct_slot(slots, decls, src, ns, nl, ei.es, ei.el, union_words(decls, src, ei.es, ei.el, a))
            } else if ei.is_e {
              ## §8 `@niche`: `o : Option(ptr(T)) = Option.Some(p)/Option.None` is NICHE-FOLDED — ONE word
              ## (`None`=0, `Some(p)`=p), no discriminant (Types §6.2/§8, Memory §4.2). The enum LITERAL span
              ## `ei.es` is the BARE `Option` (no type-arg), so recover the payload type from the local's
              ## DECLARED annotation (`local_type_span`); if folded, reserve ONE word and store the FULL span
              ## (`Option(ptr(T))`) as the slot's type so `emit_enum_match`/the Assign construct read the fold.
              ## Non-folded (every corpus enum local) → the byte-identical `[disc, payload]` path below.
              lts := local_type_span(src, ns, nl)
              if lts.n != 0 and is_niche_folded(src, lts.s, lts.n) {
                bind_enum_slot(slots, decls, src, ns, nl, lts.s, lts.n, 1)
              } else {
                ## The enum LITERAL span `ei.es` is the BARE `Option` (no type-arg). When the immediate payload
                ## is itself an AGGREGATE literal (`o := Option.Some(Option.Some(42))`), that bare span loses the
                ## inner type: the slot under-sizes AND a `match o` binds the payload as a SCALAR (its declared
                ## type is the un-substituted param `T`). Recover the full instance type (`Option(Option(T))`) so
                ## the slot sizes correctly and the outer match binds the inner-enum payload as an enum. A SCALAR
                ## payload (the common case) synthesizes nothing → keeps the bare span (byte-identical).
                efl0 := enum_lit_full(v)
                arg0e := arg_expr_at(efl0.phead, 0, a)
                mut es2 := ei.es
                mut el2 := ei.el
                if enum_lit_full(v).np >= 1 {
                  av := var_agg_info(arg0e, ptr(slots), src)
                  ## #716 — `expr_is_call` asks over a pointer PARAMETER; the inline `match deref(arg0e)`
                  ## it replaces was lowered against tag 0, so `acall` was never set.
                  mut acall := expr_is_call(arg0e)
                  if acall { acall = enum_ret_call_d(arg0e, decls, src, a) }
                  if enum_lit_full(arg0e).is_e or struct_lit_info(arg0e).is_s or av.ek == 2 or av.ek == 3 or acall {
                    ft := synth_lit_type(v, decls, src, a, synth, ptr(slots))
                    if ft.n != 0 { es2 = ft.s; el2 = ft.n }
                  }
                }
                ## The local's DECLARED type decides its layout when it names an enum (`h : Option(S) =
                ## Option.None`): the bare literal head `Option` names no type argument, so it sized `T` as one
                ## word and the local took two words of a three-word value — a store through `ptr(h)` or a
                ## re-assignment then overran its neighbour (#899). Only a SCALAR literal payload (no synthesized
                ## type above) defers to it; a declared instance never makes the local narrower.
                lta := local_type_span(src, ns, nl)
                if lta.n != 0 and es2 == ei.es and el2 == ei.el and enum_decl_of(decls, src, base_type_name(src, lta.s, lta.n).s, base_type_name(src, lta.s, lta.n).n) >= 0 and is_union_decl(decls, src, lta.s, lta.n) == false {
                  if enum_type_payload_words(decls, src, lta.s, lta.n, a) >= enum_type_payload_words(decls, src, es2, el2, a) { es2 = lta.s; el2 = lta.n }
                }
                mut mx := enum_type_payload_words(decls, src, es2, el2, a)
                ## A direct enum literal may carry a complete array payload even when its constructor
                ## span is the bare enum head (`Opt.Some([Row; N])`). Keep the literal-specific answer
                ## as a floor for synthesized/generic contexts without changing scalar enum sizing.
                lapt := enum_lit_array_payload_words(v, decls, src, a)
                if lapt > mx { mx = lapt }
                bind_enum_slot(slots, decls, src, ns, nl, es2, el2, 1 + mx)
              }
            } else if ti.is_s and fixed_array_byte_eek(src, ns, nl) != 0 {
              ## `local : [u8|i8|bits8; N] = embed(...)` is represented by the parser as a StrLit, but
              ## its declared array type selects the packed byte slot. Keep it before the ordinary str
              ## branch so direct indexing, `.len`, address-of, and byte loads use the array ABI.
              lts := local_type_span(src, ns, nl)
              bind_array_slot(slots, src, ns, nl, parse_arr_len(src, lts.s, lts.n), AElem(eek = fixed_array_byte_eek(src, ns, nl), ess = 0, esl = 0, stride = 1))
            } else if ti.is_s {
              ## a `name := "…"` binding gets a str slot (ptr + len = 2 reserved words)
              bind_str_slot(slots, src, ns, nl)
            } else if is_slice_expr(v) and slice_arr_stride(v, ptr(slots), src) != 0 {
              ## a `s := arr[lo..hi]` binding whose base is a raw SCALAR/FLOAT array — a TYPED slice VIEW
              ## (ek 5 is_ref + a runtime len word), NOT a str byte-view, so `s[i]` reads elements (§4).
              sesp := slice_arr_espan(v, ptr(slots), src)
              bind_slice_slot(slots, src, ns, nl, slice_arr_stride(v, ptr(slots), src), slice_arr_eek(v, ptr(slots), src), sesp.s, sesp.n)
            } else if bind_global_view(v, slots, decls, src, ns, nl, a) {
              ## a `s := G[lo..hi]` binding over a module-global array of structs or enums: the same typed view.
            } else if is_sub_call(v, decls, src, a) or is_strat_call(v, decls, src) or is_bytes_call(v, decls, src) or is_slice_expr(v) {
              ## a `name := sub(s, start, len)` / `str_at(base, len)` / `bytes(x)` / `base[lo..hi]`
              ## binding (a str VIEW) is a str value too — a str slot (ptr + len = 2 reserved words),
              ## like a literal binding.
              bind_str_slot(slots, src, ns, nl)
            } else if ai.is_a {
              ## a `name := [e0, …]` binding gets an array slot (base + nel*stride element words);
              ## the element layout is read from the first literal element (scalar / struct / enum).
              mut aelem := arr_elem_info(ai.ehead, src, decls, a, ptr(slots))
              ## A numeric literal has no scalar type of its own. An explicit `[u8|i8|bits8; N]`
              ## annotation therefore overrides the literal's default word element kind and selects
              ## the byte-packed local storage tier. Inferred `[1, 2, …]` remains the historical word
              ## array and stays fixpoint-neutral.
              beek := fixed_array_byte_eek(src, ns, nl)
              if beek != 0 { aelem = AElem(eek = beek, ess = 0, esl = 0, stride = 1) }
              ## #808 — `xs : [Option(ptr(T)); N] = [Option.None, …]`: the annotation decides the one-word
              ## folded element (the bare literal head names no type argument).
              fae := folded_array_elem_span(src, ns, nl)
              ## #1181 — `t : [Slice(u8); 2] = [a[0..3], b]`: the declared view element is two words
              ## (Types §7) whatever the first element's syntax; a str literal already answered this.
              if fae.n != 0 { aelem = AElem(eek = 3, ess = fae.s, esl = fae.n, stride = 1) }
              else if view_array_elem_decl(src, ns, nl) { aelem = AElem(eek = 4, ess = 0, esl = 0, stride = 2) }
              else if tuple_type_has_byte_component(src, ns, nl) { aelem = AElem(eek = 12, ess = 0, esl = ai.nel, stride = tuple_standard_byte_words(decls, src, ns, nl, a)) }
              bind_array_slot(slots, src, ns, nl, ai.nel, aelem)
            } else if is_cas_call(v, src) {
              ## a `r := atomic::cas_*(…)` binding — reserve `r` as a 2-word tuple `(current, succeeded)`;
              ## the Assign emits `cmpxchg` into the two slots (`r.0` current, `r.1` succeeded 0/1).
              bind_array_slot(slots, src, ns, nl, 2, AElem(eek = 0, ess = 0, esl = 0, stride = 1))
            } else if fixed_array_byte_return_len(v, decls, src, a) >= 1 {
              ## BYTES: a bounded `r := f(…)` where `f` returns `[u8; N]`, 1 <= N <= 16. The
              ## returned one- or two-word carrier is copied into the same packed byte block used by typed
              ## locals, so `r[k]` reuses the existing byte-address/load path. Wider or non-u8 array returns
              ## do not match and are rejected below instead of falling through to a scalar slot.
              rnel := usize(fixed_array_byte_return_len(v, decls, src, a))
              bind_array_slot(slots, src, ns, nl, rnel, AElem(eek = 8, ess = 0, esl = 0, stride = 1))
            } else if fixed_array_ret_call(v, decls, src, a) {
              lower_show_src_line(src, ns)
              panic("selfhost: unsupported fixed-array return shape; only [u8; N] with 1 <= N <= 16 is supported")
            } else if tuple_ret_call(v, decls, src, a) {
              ## a `name := f(…)` binding where `f` returns a TUPLE `(…)` — reserve `name` as an N-word
              ## scalar array (like a tuple LITERAL binding); the components arrive %rax/%rdx/… and are
              ## stored into the N slots. `t.0`/`t.1` then read them via the array-element path.
              bind_array_slot(slots, src, ns, nl, call_ret_tuple_words(v, decls, src, a), AElem(eek = 0, ess = 0, esl = 0, stride = 1))
            } else if str_ret_call(v, decls, src, a) or gen_ret_str_infer(v, ptr(slots), decls, src, a) {
              ## a `name := f(…)` binding where `f` returns a `str` — reserve `name` as a str (ptr + len
              ## = 2 slots); the result arrives ptr/%rax, len/%rdx. WITHOUT this it sized as a scalar
              ## (1 slot), dropping the len + breaking the by-ref str reads of a later use.
              ## `gen_ret_str_infer` is the same binding for a GENERIC callee returning its own type
              ## parameter with the type argument OMITTED and inferred `str` (`t := id(s)`), which the
              ## positional `str_ret_call` cannot see.
              bind_str_slot(slots, src, ns, nl)
            } else if ufcs_ret_struct_span(v, ptr(slots), decls, src, a).n != 0 {
              ## Hunk C: an implicit-UFCS `r := o.unwrap()` / `o.expect(m)` returning a MULTI-WORD struct
              ## payload `T` (recovered from the receiver's slot type, e.g. `Option(Rec)` → `Rec`) — reserve
              ## `r` as that struct so both return words are stored (the emit re-tags the same `unwrap__Rec`
              ## instance). `gen_ret_struct_span` misses it (the UFCS type-arg is the receiver Var, not a struct).
              ucsp := ufcs_ret_struct_span(v, ptr(slots), decls, src, a)
              bind_struct_slot(slots, decls, src, ns, nl, ucsp.s, ucsp.n, struct_words(decls, src, ucsp.s, ucsp.n, a))
            } else if gen_ret_struct_span(v, decls, src, a).n != 0 {
              ## a `p := id(P, …)` where a GENERIC fn returns its type param (substituted to the struct P)
              ## — reserve `p` as that struct; the instance delivers it in the return registers.
              gcsp := gen_ret_struct_span(v, decls, src, a)
              bind_struct_slot(slots, decls, src, ns, nl, gcsp.s, gcsp.n, struct_words(decls, src, gcsp.s, gcsp.n, a))
            } else if gen_ret_sret_span(v, decls, src, a).n != 0 {
              ## a `c := mk(S, …)` where a GENERIC fn returns its type param substituted to a struct TOO WIDE
              ## for the register-return budget (>= 8 words) — reserve `c` as that struct; its ADDRESS is the
              ## instance's hidden %rdi and the callee writes the result straight into these slots (the SRET
              ## dual of the branch above, mirroring the concrete `sret_ret_call` binding). Without it `c` fell
              ## through to a bare SCALAR slot and every field read 0 (a silent miscompile).
              gssp := gen_ret_sret_span(v, decls, src, a)
              bind_struct_slot(slots, decls, src, ns, nl, gssp.s, gssp.n, struct_words(decls, src, gssp.s, gssp.n, a))
            } else if slice_ret_view_call(v, decls, src, a, sub.gps, sub.gpl, sub.its, sub.itl, sub.gps2, sub.gpl2, sub.its2, sub.itl2) {
              ## #1211 — `r := f(…)` with `f -> Slice(T)`, `T` a struct, enum or `str`: bind `r` as a typed
              ## slice VIEW, like `r := t[lo..hi]`, BEFORE `struct_ret_call` (which owns every call once the
              ## lib declares `Slice`) binds it as the nominal two-word struct and drops the element: a
              ## `for p in r` then bound `p` as one scalar word. A scalar element keeps the struct binding.
              vsri := slice_ret_elem(v, decls, src, a, sub.gps, sub.gpl, sub.its, sub.itl, sub.gps2, sub.gpl2, sub.its2, sub.itl2)
              bind_slice_slot(slots, src, ns, nl, vsri.stride, vsri.eek, vsri.ess, vsri.esl)
            } else if struct_ret_call(v, decls, src, a) {
              ## a `name := f(…)` binding where `f` returns a 2-word struct — reserve `name` as that
              ## struct (2 slots); the result arrives in %rax/%rdx and is stored into the two slots.
              ## When `f` is GENERIC returning `Slice(<typeparam>)` over a STRUCT element (`omap_values ->
              ## Slice(V)`, V a struct), record the SUBSTITUTED span (`Slice(Rec)`) so a later `v := name[i]`
              ## recovers the concrete element for the whole-element copy; a raw/scalar-element call keeps the
              ## declared span (byte-identical) since `subst_slice_ret_span` returns 0/0 for it.
              ## Types §9.4: when `f` is GENERIC returning a generic-struct APPLICATION over its own type
              ## parameter (`mkbox(T, x) -> Box(T)`) called at an AGGREGATE type-arg, record the RESOLVED
              ## application (`Box(P)`) instead — the raw `Box(T)` sizes the payload field as ONE word, so
              ## the binding took one word of a wider value (a silent truncation).
              raw_csp := call_ret_struct_span(v, decls, src, a)
              sub_csp := subst_slice_ret_span(v, decls, src, a, synth, sub.gps, sub.gpl, sub.its, sub.itl, sub.gps2, sub.gpl2, sub.its2, sub.itl2)
              gen_csp := subst_gen_struct_ret_span(v, decls, src, a, synth)
              mut csp_s := raw_csp.s
              mut csp_n := raw_csp.n
              if sub_csp.n != 0 { csp_s = sub_csp.s; csp_n = sub_csp.n }
              if gen_csp.n != 0 { csp_s = gen_csp.s; csp_n = gen_csp.n }
              else {
                ## #1257: the same application when the call omits its type arguments (`v[1..3]`)
                ucs := ufcs_gen_struct_ret_span(v, ptr(slots), decls, src, a, synth)
                if ucs.n != 0 { csp_s = ucs.s; csp_n = ucs.n }
              }
              nf := struct_words(decls, src, csp_s, csp_n, a)
              bind_struct_slot(slots, decls, src, ns, nl, csp_s, csp_n, nf)
            } else if slice_ret_call(v, decls, src, a) {
              ## a `r := f(…)` binding where `f` returns `Slice(T)` BY VALUE (§7.2), the `Slice` type-decl
              ## ABSENT from `decls` (else `struct_ret_call` above owns it, byte-identically) — reserve `r`
              ## as an ek-5 TYPED SLICE (2 words {ptr, len}, `is_ref`, runtime-len marker for a scalar/float
              ## element, or the element type span for a struct/enum element). The call delivers ptr/%rax +
              ## len/%rdx; the Assign emit stores them into the two words. `r.len`/`r[i]`/`for x in r` then
              ## read it exactly like a `s := arr[lo..hi]` view. Without this `r` bound as a BARE SCALAR
              ## (dropping `.ptr`/`.len` → `.len` read 0, `[i]` garbage — the silent-0 miscompile).
              sri := slice_ret_elem(v, decls, src, a, sub.gps, sub.gpl, sub.its, sub.itl, sub.gps2, sub.gpl2, sub.its2, sub.itl2)
              bind_slice_slot(slots, src, ns, nl, sri.stride, sri.eek, sri.ess, sri.esl)
            } else if sret_ret_call(v, decls, src, a) {
              ## a `name := f(…)` binding where `f` returns a struct > 7 words (SRET) — reserve `name` as
              ## that struct; its ADDRESS is passed to the callee as the hidden %rdi, which writes the
              ## result straight into these slots (no register-copy after the call).
              csp := call_ret_struct_span(v, decls, src, a)
              nf := struct_words(decls, src, csp.s, csp.n, a)
              bind_struct_slot(slots, decls, src, ns, nl, csp.s, csp.n, nf)
            } else if call_ret_ty_span(v, decls, src, a).n != 0 and is_niche_folded(src, call_ret_ty_span(v, decls, src, a).s, call_ret_ty_span(v, decls, src, a).n) {
              ## §8 `@niche`: a `o := f(…)` where `f` returns `Option(ptr(T))` — the folded return delivers ONE
              ## word in %rax (see `emit_return_value`), so bind `o` as a 1-word FOLDED slot carrying the
              ## `Option(ptr(T))` type span, so a later `match o` uses the folded dispatch. Placed before the
              ## generic/enum-return branches because a folded return is NOT recognized as an enum
              ## (`enum_decl_of` doesn't resolve the parenthesized instance) — those branches miss it.
              crt := call_ret_ty_span(v, decls, src, a)
              bind_enum_slot(slots, decls, src, ns, nl, crt.s, crt.n, 1)
            } else if gen_ret_enum_span(v, decls, src, a).n != 0 {
              ## a `o := id(Opt, …)` where a GENERIC fn returns its type param (substituted to the enum Opt)
              ## — reserve `o` as that enum; the instance delivers disc/%rax + payload/%rdx.
              gesp := gen_ret_enum_span(v, decls, src, a)
              bind_enum_slot(slots, decls, src, ns, nl, gesp.s, gesp.n, 1 + enum_inst_words(decls, src, gesp.s, gesp.n, a))
            } else if enum_ret_call_d(v, decls, src, a) {
              ## a `name := f(…)` binding where `f` returns an ENUM — reserve `name` as that enum
              ## (disc + max-payload words); the result arrives disc/%rax, payload/%rdx (the passes'
              ## `pr := parse_program(…)` then `match pr`). When `f` is GENERIC and its return enum's
              ## payload is a callee type-PARAM (`wrap -> Opt(T)`), record the SUBSTITUTED span
              ## (`Opt(Pt)`) so the slot is sized + the `match` binds the payload as the concrete type,
              ## not the un-substituted param; a raw (concrete-return) call keeps the declared span
              ## (byte-identical).
              raw_es := call_ret_enum_span_d(v, decls, src, a)
              sub_es := subst_enum_ret_span(v, decls, src, a, synth, sub.gps, sub.gpl, sub.its, sub.itl, sub.gps2, sub.gpl2, sub.its2, sub.itl2)
              mut es_s := raw_es.s
              mut es_n := raw_es.n
              if sub_es.n != 0 { es_s = sub_es.s; es_n = sub_es.n }
              mx := enum_inst_words(decls, src, es_s, es_n, a)
              bind_enum_slot(slots, decls, src, ns, nl, es_s, es_n, 1 + mx)
            } else if try_ok_struct_span(v, ptr(slots), decls, src, a).n != 0 {
              ## `x := <call>?` where the callee returns `Result(Struct, E)` — bind `x` as the Ok-payload
              ## STRUCT so `x.field` resolves to `x`'s base (the `?` delivers the payload word 0 there). A
              ## bare-scalar binding made `x.tag` read `base-1` (a stale slot → the type-mismatch miscompile).
              tos := try_ok_struct_span(v, ptr(slots), decls, src, a)
              bind_struct_slot(slots, decls, src, ns, nl, tos.s, tos.n, struct_words(decls, src, tos.s, tos.n, a))
            } else if addr_struct_span(v, ptr(slots), src).n != 0 {
              ## a `p := ptr(<struct local>)` binding — record p as a pointer-to-struct (ek 7) carrying
              ## the pointee struct's type, so a later `s := deref(p)` copies the right words.
              asp := addr_struct_span(v, ptr(slots), src)
              bind_ptrstruct_slot(slots, src, ns, nl, asp.s, asp.n)
            } else if addr_place_struct_span(v, ptr(slots), decls, src, a).n != 0 {
              ## #1992: `p := ptr(g)`, `ptr(x.s)`, `ptr(xs[i])` — the same for a global, a field and an element.
              plp := addr_place_struct_span(v, ptr(slots), decls, src, a)
              bind_ptrstruct_slot(slots, src, ns, nl, plp.s, plp.n)
            } else if struct_path_span(v, ptr(slots), decls, src, a).n != 0 {
              ## #1992: `c := x.xs[1]`, `c := v.s` over a struct: `c` holds the whole struct, not its first word.
              psp := struct_path_span(v, ptr(slots), decls, src, a)
              bind_struct_slot(slots, decls, src, ns, nl, psp.s, psp.n, struct_words(decls, src, psp.s, psp.n, a))
            } else if addr_ptrptr_struct_span(v, ptr(slots), src).n != 0 {
              ## a `pp := ptr(mut p)` binding where `p` is a pointer-to-struct (ek 7) — a POINTER-TO-POINTER-
              ## to-struct. Bind `pp` as a 1-word scalar carrying the ULTIMATE pointee struct span (eek-1
              ## marker), so `deref(deref(pp)).field` resolves + `p2 := deref(pp)` infers ek-7. A u64/scalar
              ## double pointer (inner `p` not ek 7) never reaches here → binds scalar as before.
              ## Named `pps`, not `app` — #666, and the rename is a WORKAROUND, not that issue's fix. With
              ## this local named `app` the checker refuses the field read below as an unbound name;
              ## renaming the local removes it, and so does renaming `package.al`'s manifest handle (also
              ## `app`) without touching this file, while inserting a line into `package.al` does not — so
              ## it is the NAME, not the buffer layout. It is not the nesting either: the same probe at
              ## this module's top level reproduces, while the same probe in `src/lower/place.al` does
              ## not, and one built on a same-module struct is accepted here. #666 carries the full table.
              ## This module only became visible to the checker with #655; renaming one local is the
              ## emission-neutral way to keep that fix to one slice.
              pps := addr_ptrptr_struct_span(v, ptr(slots), src)
              bind_ptrptrstruct_slot(slots, src, ns, nl, pps.s, pps.n)
            } else if is_deref_arr_copy(v, src, ns, deref_arr_decl_type(v, src, ns, nl, CSpan(s = 0, n = 0), x86_deref_arr_pointee(v, ptr(slots), src))) {
              ## #1809 — `v : [T; N] = deref(p)`: reserve `v` as the WHOLE `N`-element block; the emitter
              ## copies every element out of the pointee (`deref_arr_copy` is the one shape both read).
              ## #1828 — and `t := deref(p)` over `p : ptr([T; N])`, whose type is `p`'s pointee.
              match deref_arr_copy(v, src, ns, deref_arr_decl_type(v, src, ns, nl, CSpan(s = 0, n = 0), x86_deref_arr_pointee(v, ptr(slots), src))) {
                DacBytes(dn, dk) => { bind_array_slot(slots, src, ns, nl, dn, AElem(eek = dk, ess = 0, esl = 0, stride = 1)) }
                DacWords(dn) => { bind_array_slot(slots, src, ns, nl, dn, AElem(eek = 0, ess = 0, esl = 0, stride = 1)) }
                DacNone => {}
              }
            } else if deref_ptrptr_pointee_span(v, ptr(slots), src).n != 0 {
              ## a `p2 := deref(pp)` binding where `pp` is a pointer-to-pointer-to-struct (eek-1 marker) —
              ## `deref(pp)` is a `ptr(mut Struct)`, so bind `p2` as an ek-7 pointer-to-struct carrying the
              ## pointee span, so a later `deref(p2).field` resolves. The pointer VALUE (`&Struct`) is stored
              ## 1-word by the scalar Assign emit (deref_struct_span(deref(pp)) is 0 since `pp` is ek 0, so no
              ## struct-copy path fires). The bind-mid dual of the direct `deref(deref(pp)).field`.
              ppp := deref_ptrptr_pointee_span(v, ptr(slots), src)
              bind_ptrstruct_slot(slots, src, ns, nl, ppp.s, ppp.n)
            } else if index_elem_ptrstruct_span(v, ptr(slots), src).n != 0 {
              ## a `p := s[i]` binding where `s` is a POINTER-element slice (eek 7, from a `[ptr(mut b0), …]`
              ## literal) — record `p` as a pointer-to-struct (ek 7) carrying the pointee span, so a later
              ## `deref(p).field` resolves through it (the element's inferred type is `ptr(mut <pointee>)`).
              ## Without this `p` bound scalar and `deref(p).field` read 0. The pointer VALUE stores 1-word
              ## (the scalar Assign emit). The element-read dual of the `p := ptr(x)` / `n := node.next` binds.
              ips := index_elem_ptrstruct_span(v, ptr(slots), src)
              bind_ptrstruct_slot(slots, src, ns, nl, ips.s, ips.n)
            } else if deref_struct_span(v, ptr(slots), src).n != 0 {
              ## a `s := deref(p)` binding where p is a pointer-to-struct — reserve `s` as that struct
              ## (the words are copied in from the arena/pointee — the read dual of the multi-word store).
              dsp := deref_struct_span(v, ptr(slots), src)
              nf := struct_words(decls, src, dsp.s, dsp.n, a)
              bind_struct_slot(slots, decls, src, ns, nl, dsp.s, dsp.n, nf)
            } else if deref_field_struct_span(v, ptr(slots), decls, src, a).n != 0 {
              ## a `ab := deref(v.arena)` binding — the deref'd struct FIELD is a `ptr(mut Struct)`;
              ## reserve `ab` as that pointee struct (the words are copied in from the pointee on emit).
              dfs := deref_field_struct_span(v, ptr(slots), decls, src, a)
              nf := struct_words(decls, src, dfs.s, dfs.n, a)
              bind_struct_slot(slots, decls, src, ns, nl, dfs.s, dfs.n, nf)
            } else if deref_call_struct_span(v, decls, src, a).n != 0 {
              ## a `s := deref(get(T, …))` binding — reserve s as struct T (the call returns a pointer
              ## into the arena; the words are copied in).
              dcs := deref_call_struct_span(v, decls, src, a)
              nf := struct_words(decls, src, dcs.s, dcs.n, a)
              bind_struct_slot(slots, decls, src, ns, nl, dcs.s, dcs.n, nf)
            } else if deref_call_ret_struct_span(v, decls, src, a, sub.gps, sub.gpl, sub.its, sub.itl, sub.gps2, sub.gpl2, sub.its2, sub.itl2).n != 0 {
              ## a `existing := deref(key_at(K, …))` binding inside a generic INSTANCE — the callee returns
              ## `ptr(mut K)`; resolve K to the concrete instance struct + reserve `existing` as it (so the
              ## eq/hash call passes it BY REFERENCE, not as a scalar). Fires only inside an instance.
              drs := deref_call_ret_struct_span(v, decls, src, a, sub.gps, sub.gpl, sub.its, sub.itl, sub.gps2, sub.gpl2, sub.its2, sub.itl2)
              nf := struct_words(decls, src, drs.s, drs.n, a)
              bind_struct_slot(slots, decls, src, ns, nl, drs.s, drs.n, nf)
            } else if deref_call_pointee_unresolved(v, decls, src, a) {
              reject_deref_call_pointee(v, src)
            } else if deref_view_pointee_span(v, ptr(slots), decls, src, a, sub).n != 0 or deref_addr_view_ptr_local(v, ptr(slots), src) {
              ## CLAYOUT S3(b) — `v := deref(<pointer to a §7 VIEW>)`: the pointee IS the two-word
              ## `{ptr, len}` pair, so `v` is a str LOCAL (2 words), exactly like `v := <str var>`. The
              ## pointer may be a bitcast local, a `ptr(mut str)` annotation, an eek-6 call-derived
              ## pointer local, or the CALL itself (`deref(val_at(K, V, m, a, i))` at `V = str`) — the
              ## pointee is recovered by TYPE-PARAMETER POSITION, never by name. Before this the binding
              ## fell to the SCALAR slot below: one word survived, so `v.len` read the neighbouring slot
              ## and `str_eq(v, …)` compared against a garbage length — a silent wrong value (I11).
              ##
              ## The second alternative is the INFERRED pointer local `q := ptr(<str local>)` (issue
              ## #483). `deref_view_pointee_span` is SPAN-valued and there is no `str` span anywhere in
              ## the source to hand it — `str` is structural, the binding spells no type and carries no
              ## `bitcast` — so the annotated and bitcast spellings bound the pair here while the
              ## inferred one fell to the SCALAR slot and `ss.len` answered 0 on a clean compile.
              ## `deref_addr_view_ptr_local` answers the SHAPE question this binder has ("is the pointee
              ## the two-word pair") off the SAME source scan the inline `deref(q).len` read uses
              ## (#456/#482), so the two spellings of one read cannot disagree. Purely ADDITIVE: every
              ## pointer the span resolver already resolved takes the unchanged first alternative.
              ##
              ## WHICH VIEW, not just how many words — issue #484. `str` and `[T]` are the same §7 pair,
              ## so both reserve two words, but they are NOT the same slot: `bind_str_slot` reserves two
              ## BYTE-indexed words (ek 4) while `bind_slice_slot` reserves two ELEMENT-indexed ones
              ## (ek 5) carrying the element stride, kind and type span. Binding every view pointee as a
              ## `str` made `ss.len` correct and `ss[1]` read BYTE 1 of element 0 — 0 on a clean compile,
              ## and only after #484 fixed the ADDRESS: while `ptr(v)` still handed back the array base
              ## the same `ss[1]` SEGFAULTED, so the mis-typed binding was hidden behind a crash.
              ##
              ## The element layout is READ, never recomputed. For the INFERRED spelling
              ## (`q := ptr(v)`) the source scan names `v`, so `v`'s own slot supplies
              ## `estride`/`eek`/element span — the same copy the `t := <Slice(T) var>` bind already makes.
              ## For the ANNOTATED / BITCAST / call-derived spellings there is no source local, only the
              ## pointee TYPE span, so the element comes out of `array_elem_span` and through
              ## `slice_elem_layout`, the one home `slice_ret_elem` also uses. A `str` pointee has no
              ## element span at all (`array_elem_span` answers 0/0) and keeps `bind_str_slot` unchanged.
              avs := deref_addr_view_ptr_local_span(v, ptr(slots), src)
              dvp := deref_view_pointee_span(v, ptr(slots), decls, src, a, sub)
              mut vb_is_slice := false
              mut vb_stride := 1
              mut vb_eek : u8 = 0
              mut vb_ess := 0
              mut vb_esl := 0
              if avs.n != 0 {
                avent := deref(svec_at(SlotEntry, ptr(slots), entry_of(ptr(slots), src, avs.s, avs.n)))
                if avent.ek == 5 {
                  vb_is_slice = true
                  vb_stride = avent.estride
                  vb_eek = avent.eek
                  vb_ess = avent.sns
                  vb_esl = avent.snl
                }
              } else if dvp.n != 0 {
                aes := array_elem_span(src, dvp.s, dvp.n)
                if aes.n != 0 {
                  sei := slice_elem_layout(decls, src, aes.s, aes.n, a)
                  vb_is_slice = true
                  vb_stride = sei.stride
                  vb_eek = sei.eek
                  vb_ess = sei.ess
                  vb_esl = sei.esl
                }
              }
              if vb_is_slice { bind_slice_slot(slots, src, ns, nl, vb_stride, vb_eek, vb_ess, vb_esl) }
              else { bind_str_slot(slots, src, ns, nl) }
            } else if deref_enum_pointee_span(v, ptr(slots), decls, src, a, sub).n != 0 {
              ## a `st := deref(node_ptr(E, …))` / `v := deref(p)` binding (p a pointer-to-enum, #790) —
              ## reserve it as enum E (disc + max-payload words) so a following `match` is recognized as an
              ## enum match (ek 3); the words are copied in from the pointee on the emit side.
              dce := deref_enum_pointee_span(v, ptr(slots), decls, src, a, sub)
              mx := enum_inst_words(decls, src, dce.s, dce.n, a)
              bind_enum_slot(slots, decls, src, ns, nl, dce.s, dce.n, 1 + mx)
            } else if deref_inst_enum_span(v, ptr(slots), decls, src, a, sub).n != 0 {
              ## #1369 — the pointee is an enum only through the instance substitution (the map's
              ## `existing := deref(key_at(K, …))`, `k := deref(okp)` at an enum `K`): reserve it as that
              ## enum (one word if niche-folded, else disc + widest payload), so `eq(existing, key)` /
              ## `hash(K, k)` pass it BY REFERENCE and every payload word is copied in.
              die := deref_inst_enum_span(v, ptr(slots), decls, src, a, sub)
              bind_enum_slot(slots, decls, src, ns, nl, die.s, die.n, enum_elem_words(decls, src, die.s, die.n, a))
            } else if call_ret_ptrstruct_span(v, decls, src, a).n != 0 {
              ## a `ep := node_ptr(S, …)` / `ep := decl_at(S, …)` binding — record `ep` as a
              ## pointer-to-struct (ek 7) carrying the pointee struct's type, so a later
              ## `eold := deref(ep)` copies the right words and `eold.field` resolves (the AST
              ## list-update path; the pointer itself is stored 1-word by the scalar Assign emit).
              cps := call_ret_ptrstruct_span(v, decls, src, a)
              bind_ptrstruct_slot(slots, src, ns, nl, cps.s, cps.n)
            } else if call_ret_ptrstruct_ret_span(v, decls, src, a).n != 0 {
              ## a `p := get(…)` binding where `get` is a non-generic fn returning `ptr(Struct)` —
              ## record `p` as a pointer-to-struct (ek 7) carrying the pointee struct span, so a later
              ## `deref(p).f` / `p.f` resolves the field through the pointer (§4 pointer-returning calls).
              ## The pointer itself is stored 1-word by the scalar Assign emit (ek 7 is a 1-word pointer).
              crp := call_ret_ptrstruct_ret_span(v, decls, src, a)
              bind_ptrstruct_slot(slots, src, ns, nl, crp.s, crp.n)
            } else if gen_ret_ptrstruct_span(v, decls, src, a).n != 0 {
              ## a `p := get(P, …)` binding where a GENERIC `get` returns `ptr(mut T)` (T → the concrete
              ## struct P) — record `p` as a pointer-to-struct (ek 7) so `deref(p).f` resolves the field
              ## through the pointer. The generic dual of the `call_ret_ptrstruct_ret_span` branch above.
              grp := gen_ret_ptrstruct_span(v, decls, src, a)
              bind_ptrstruct_slot(slots, src, ns, nl, grp.s, grp.n)
            } else if call_agg_pointee_bind(v, decls, src, a, sub).n != 0 {
              ## #1302 — `slot := dq_elem(T, ptr(d), i)` INSIDE an instance: the callee returns
              ## `ptr(mut <its type parameter>)` and the call names the ENCLOSING instance's `T`, so
              ## `gen_ret_ptrstruct_span` (a concrete argument only) missed it and `slot` bound as a bare
              ## scalar; a later `v := deref(slot)` then took ONE word of a multi-word struct or enum
              ## (`deque::pop_front` at `T = S2` / `Option(u64)`). Resolve the pointee by position through
              ## the instance (`call_ret_pointee_span`) and bind `slot` as the pointer kind the pointee
              ## asks for: ek 7 for a struct, ek 6 for a multi-word enum.
              cap := call_agg_pointee_bind(v, decls, src, a, sub)
              if struct_decl_of(decls, src, cap.s, cap.n) >= 0 { bind_ptrstruct_slot(slots, src, ns, nl, cap.s, cap.n) }
              else { bind_ptrenum_slot(slots, src, ns, nl, cap.s, cap.n) }
            } else if call_view_pointee_bind(v, decls, src, a, sub).n != 0 {
              ## CLAYOUT S3(b) — `slot := dq_elem(T, ptr(d), i)` at `T = str`: a pointer LOCAL whose
              ## pointee is a §7 VIEW. Bind it as the eek-6 marked scalar carrying the RESOLVED pointee
              ## span, so the later `deref(slot) = x` store and `deref(slot)` read move BOTH words. Placed
              ## AFTER every pointer-to-STRUCT branch, so a struct pointee keeps its ek-7 binding.
              cvp := call_view_pointee_bind(v, decls, src, a, sub)
              bind_ptrview_slot(slots, src, ns, nl, cvp.s, cvp.n)
            } else if call_scalar_pointee_bind(v, decls, src, a, sub).n != 0 {
              ## #1254 — `slot := dq_elem(T, ptr(d), i)` at a SUB-WORD `T` (`u8`, `i16`, `bool`, …): the
              ## scalar dual of the eek-6 branch above. Bind the plain scalar with the resolved pointee
              ## in `pps`/`ppl`, so `deref(slot) = x` and `v := deref(slot)` move the element's width.
              ## The value type is what the default scalar binding below records (the annotation, else
              ## the inferred type), so the slot changes only in its pointee.
              cpb := call_scalar_pointee_bind(v, decls, src, a, sub)
              clt := local_type_span(src, ns, nl)
              cit := infer_local_scalar_type(v, ptr(slots), decls, src, a)
              cvs := if clt.n != 0 { clt.s } else { cit.s }
              cvl := if clt.n != 0 { clt.n } else { cit.n }
              bind_ptrscalar_slot(slots, src, ns, nl, cvs, cvl, cpb.s, cpb.n)
            } else if field_ptrstruct_span(v, ptr(slots), decls, src, a).n != 0 {
              ## a `n := node.next` binding where field `next` is `ptr(Struct)` — record `n` as a
              ## pointer-to-struct (ek 7) carrying the pointee span, so `deref(n).field` resolves through
              ## the pointer (linked-list / tree traversal via a struct ptr field). Without this `n` was a
              ## scalar and `deref(n).field` read `0`. The pointer value stores 1-word (the scalar Assign emit).
              fps := field_ptrstruct_span(v, ptr(slots), decls, src, a)
              bind_ptrstruct_slot(slots, src, ns, nl, fps.s, fps.n)
            } else if var_ptrstruct_span(v, ptr(slots), src).n != 0 {
              ## a `cur := <ptr-to-struct var/param>` binding (e.g. `cur := head`, head a `ptr(Node)` param) —
              ## copy the ek-7 pointee so `deref(cur).field` resolves; the linked-list/tree walk cursor.
              vps := var_ptrstruct_span(v, ptr(slots), src)
              bind_ptrstruct_slot(slots, src, ns, nl, vps.s, vps.n)
            } else if bitcast_struct_target(v, decls, src).n != 0 {
              ## `y := bitcast(<UserStruct>, x)` — the parser-preserved aggregate reinterpret: reserve `y`
              ## as the TARGET struct (so `y.field` resolves against IT, not the source type), and the emit
              ## word-copies the source aggregate's slots (same size — bitcast's contract). Neutral: `src/`
              ## has no user-struct bitcast, so this branch never fires when self-building.
              bts := bitcast_struct_target(v, decls, src)
              bind_struct_slot(slots, decls, src, ns, nl, bts.s, bts.n, struct_words(decls, src, bts.s, bts.n, a))
            } else if bitcast_enum_target(v, decls, src).n != 0 {
              ## `y := bitcast(<UserEnum>, x)` — the enum arm of the same parser-preserved reinterpret:
              ## reserve `y` as the TARGET enum (discriminant + max-payload words) so a following
              ## `match y` is recognized as an enum match (ek 3) and the payload words have slots to
              ## land in. Without it the binding fell through to the SCALAR slot below and only the
              ## discriminant survived, so the right arm was selected over a zeroed payload.
              ## Neutral: `src/` has no enum bitcast, so this branch never fires when self-building.
              bte := bitcast_enum_target(v, decls, src)
              bind_enum_slot(slots, decls, src, ns, nl, bte.s, bte.n, 1 + enum_inst_words(decls, src, bte.s, bte.n, a))
            } else if bitcast_ptrstruct_span_sub(v, decls, src, a, sub.gps, sub.gpl, sub.its, sub.itl, sub.gps2, sub.gpl2, sub.its2, sub.itl2, sub.gps3, sub.gpl3, sub.its3, sub.itl3).n != 0 {
              ## `vp := unchecked bitcast(ptr(Struct), addr)` (NO type annotation) — record `vp` as a
              ## pointer-to-struct (ek 7) carrying the POINTEE struct span (recovered from the bitcast
              ## TARGET), so a later `p := deref(vp)` copies the right words and `vp.f` / `deref(vp).f`
              ## resolve the aggregate THROUGH the pointer rather than reading zeros. The type-annotated
              ## form is handled by the `local_type_span` branch below; this covers the INFERRED local.
              ## The `_sub` variant also resolves a type-PARAM pointee (`bitcast(ptr(mut V), …)` inside a
              ## generic `OMap(K,V)` method) via the Subst → the omap struct-value shift/store copies whole.
              ## Neutral for src/: its ptr-struct bitcasts are all `ptr(mut usize)` (scalar → 0/0) or handled
              ## unchanged (concrete pointee → same span, no subst).
              bps := bitcast_ptrstruct_span_sub(v, decls, src, a, sub.gps, sub.gpl, sub.its, sub.itl, sub.gps2, sub.gpl2, sub.its2, sub.itl2, sub.gps3, sub.gpl3, sub.its3, sub.itl3)
              bind_ptrstruct_slot(slots, src, ns, nl, bps.s, bps.n)
            } else if var_agg_info(v, ptr(slots), src).ek == 2 {
              ## `x := <struct var>` — reserve `x` as that struct; the emit side word-copies the source.
              va := var_agg_info(v, ptr(slots), src)
              nf := aggregate_words(decls, src, va.s, va.n, a)
              bind_struct_slot(slots, decls, src, ns, nl, va.s, va.n, nf)
            } else if var_agg_info(v, ptr(slots), src).ek == 3 {
              ## `x := <enum var>` — reserve `x` as that enum (disc + max-payload words).
              va := var_agg_info(v, ptr(slots), src)
              mx := enum_inst_words(decls, src, va.s, va.n, a)
              bind_enum_slot(slots, decls, src, ns, nl, va.s, va.n, 1 + mx)
            } else if fixed_arr_copy_len(v, ptr(slots), src, ns, nl, local_type_span(src, ns, nl).s, local_type_span(src, ns, nl).n) > 0 {
              ## #937 — `ys : [T; N] = xs` (and `ys = xs`): reserve `ys` as the WHOLE `N`-element block,
              ## taking the element kind / type span / stride from the SOURCE slot, which Types §4.1 makes
              ## the same `[T; N]`. Without this the binding fell through to the SCALAR slot: `ys` owned ONE
              ## word, its element addresses ran up into `xs`'s block, and `ys[i]` answered `xs[i-1]` —
              ## MEASURED 12 where `[5,7,9]` owes 16. A `Var` source only: a LITERAL is bound by the
              ## `ai.is_a` branch above, and an unannotated `ys := xs` keeps its located refusal.
              cvsn := var_name_span(v)
              csent := deref(svec_at(SlotEntry, ptr(slots), entry_of(ptr(slots), src, cvsn.s, cvsn.n)))
              bind_array_slot(slots, src, ns, nl, usize(fixed_arr_copy_len(v, ptr(slots), src, ns, nl, local_type_span(src, ns, nl).s, local_type_span(src, ns, nl).n)), AElem(eek = csent.eek, ess = csent.sns, esl = csent.snl, stride = csent.estride))
            } else if view_var_kind(v, ptr(slots), src) == 4 {
              ## Types §9.4 — `t := <str var>`: a `str` is a 2-word `{ptr, len}` VIEW, so reserve `t` as a
              ## str LOCAL (both words) exactly like a `t := "…"` / `t := sub(…)` binding. Without this it
              ## fell through to the SCALAR slot below — one word — and the emit stored only the pointer:
              ## `t.len` then read the neighbouring slot (0) and, for a str PARAM source, the stored word
              ## was the caller's pair ADDRESS rather than the data pointer. Both SILENT.
              bind_str_slot(slots, src, ns, nl)
            } else if view_var_kind(v, ptr(slots), src) == 5 {
              ## §7.2 — `t := <Slice(T) var>`, annotated or not: reserve `t` as a slice VIEW local (2 words {ptr, len}),
              ## carrying the SOURCE slot's element stride / kind / type span so `t.len`, `t[i]` and
              ## `for x in t` read it exactly like the source view. Same silent word-1 drop as above.
              ## (`Slice(u8)`/`Slice(u32)` PARAMS never had the bug: an element type outside the
              ## `known_scalar_slice` set makes `bind_param` fall through to the NOMINAL `Slice` struct
              ## decl — `ek 2` — whose ordinary 2-word struct-var copy path was already correct.)
              vsvn := var_name_span(v)
              vsent := deref(svec_at(SlotEntry, ptr(slots), entry_of(ptr(slots), src, vsvn.s, vsvn.n)))
              bind_slice_slot(slots, src, ns, nl, vsent.estride, vsent.eek, vsent.sns, vsent.snl)
            } else if field_read_agg(v, ptr(slots), decls, src, a).kind == 2 {
              ## `x := s.f` where `f` is a STRUCT field — reserve `x` as that struct; the emit copies the
              ## field's words from the base struct (an aggregate-field extract, not a scalar).
              fa := field_read_agg(v, ptr(slots), decls, src, a)
              bind_struct_slot(slots, decls, src, ns, nl, fa.s, fa.n, struct_words(decls, src, fa.s, fa.n, a))
            } else if field_read_agg(v, ptr(slots), decls, src, a).kind == 3 {
              ## `x := s.f` where `f` is an ENUM field — reserve `x` as that enum (disc + max-payload).
              fa := field_read_agg(v, ptr(slots), decls, src, a)
              bind_enum_slot(slots, decls, src, ns, nl, fa.s, fa.n, 1 + enum_inst_words(decls, src, fa.s, fa.n, a))
            } else if field_read_agg(v, ptr(slots), decls, src, a).kind == 4 {
              ## `x := s.f` where `f` is a `str` field — reserve `x` as a str LOCAL (ptr + len = 2 words,
              ## ek 4), so `x.len` / `x.ptr` / `x[i]` read it like any other str; the emit copies BOTH of
              ## the field's words in. Was a scalar slot → word 0 only, `x.len` read 0 (silent).
              bind_str_slot(slots, src, ns, nl)
            } else if global_field_agg(v, decls, src, a).kind == 2 {
              ## `x := STATE.f` (STATE a global struct, f a STRUCT field) — reserve x as that struct.
              ga := global_field_agg(v, decls, src, a)
              bind_struct_slot(slots, decls, src, ns, nl, ga.s, ga.n, struct_words(decls, src, ga.s, ga.n, a))
            } else if global_field_agg(v, decls, src, a).kind == 3 {
              ## `x := STATE.f` (STATE a global struct, f an ENUM field) — reserve x as that enum.
              ga := global_field_agg(v, decls, src, a)
              bind_enum_slot(slots, decls, src, ns, nl, ga.s, ga.n, 1 + enum_inst_words(decls, src, ga.s, ga.n, a))
            } else if is_mut_struct_global_var(v, decls, src) {
              ## `p := STATE` — RHS is a mutable STRUCT global; reserve `p` as that struct (the emit side
              ## word-copies the CURRENT `.data` cells — a runtime snapshot, not the compile-time init).
              gsli := struct_lit_info(mut_global_value(decls, src, var_name_span(v).s, var_name_span(v).n))
              bind_struct_slot(slots, decls, src, ns, nl, gsli.ss, gsli.sl, struct_words(decls, src, gsli.ss, gsli.sl, a))
            } else if is_mut_enum_global_var(v, decls, src) {
              ## `s := STATE` — RHS is a mutable ENUM global; reserve `s` as that enum (disc + max-payload
              ## words); the emit copies its `.data` words in (a snapshot). A following `match s` then works.
              geli := enum_lit_info(mut_global_value(decls, src, var_name_span(v).s, var_name_span(v).n))
              bind_enum_slot(slots, decls, src, ns, nl, geli.es, geli.el, 1 + enum_inst_words(decls, src, geli.es, geli.el, a))
            } else if bin_operator_ret_struct(v, decls, src, ptr(slots), a).n != 0 {
              ## `r := a <op> b` where `<op>` is a user operator RETURNING a struct (`@inline` or the
              ## non-inline fallback) — reserve `r` as that struct so `r.field` resolves (the routed
              ## operator delivers word 0; a 1-word struct is stored like a scalar). `src/`'s scalar Bins
              ## never match → neutral.
              brs := bin_operator_ret_struct(v, decls, src, ptr(slots), a)
              bind_struct_slot(slots, decls, src, ns, nl, brs.s, brs.n, struct_words(decls, src, brs.s, brs.n, a))
            } else if loop_word_type(v, src, ns, nl, decls, a, synth, sub).n != 0 {
              ## #2193 — `o := loop { … break mk() … }` of a one-word struct or enum: its own slot, so a later
              ## copy or argument reads the aggregate.
              lwt := loop_word_type(v, src, ns, nl, decls, a, synth, sub)
              if struct_decl_of(decls, src, base_type_name(src, lwt.s, lwt.n).s, base_type_name(src, lwt.s, lwt.n).n) >= 0 { bind_struct_slot(slots, decls, src, ns, nl, lwt.s, lwt.n, 1) }
              else { bind_enum_slot(slots, decls, src, ns, nl, lwt.s, lwt.n, 1) }
            } else if view_word_elem_type(v, ptr(slots), src, decls, a, synth, sub).n != 0 {
              ewt := view_word_elem_type(v, ptr(slots), src, decls, a, synth, sub)
              if struct_decl_of(decls, src, base_type_name(src, ewt.s, ewt.n).s, base_type_name(src, ewt.s, ewt.n).n) >= 0 { bind_struct_slot(slots, decls, src, ns, nl, ewt.s, ewt.n, 1) }
              else { bind_enum_slot(slots, decls, src, ns, nl, ewt.s, ewt.n, 1) }
            } else {
              ## a `name := arr[i]` of an AGGREGATE-element array binds `name` as that aggregate
              ## (a whole-element READ into a struct/enum local); any other value is a scalar slot.
              ivl := index_value_layout(v, ptr(slots), src, decls, a)
              if ivl.is_agg and ivl.eek == 2 {
                nf := struct_words(decls, src, ivl.ess, ivl.esl, a)
                bind_struct_slot(slots, decls, src, ns, nl, ivl.ess, ivl.esl, nf)
              } else if ivl.is_agg and ivl.eek == 3 {
                mx := enum_inst_words(decls, src, ivl.ess, ivl.esl, a)
                bind_enum_slot(slots, decls, src, ns, nl, ivl.ess, ivl.esl, 1 + mx)
              } else if ivl.is_agg and ivl.eek == 4 {
                ## a `name := strs[i]` whole-element read of a str-array binds `name` as a str local
                ## (2 words); emit_elem_copy_in copies the {ptr, len} pair into its slots.
                bind_str_slot(slots, src, ns, nl)
              } else if match_if_agg_kind(v, decls, src, a).kind != 0 {
                ## a `name := match/if { … => <agg/str> }` binding — size `name` by the value's kind
                ## (struct/enum/tuple/str); the Assign emit delivers each arm/branch's value into its slots.
                mak := match_if_agg_kind(v, decls, src, a)
                if mak.kind == 2 { bind_struct_slot(slots, decls, src, ns, nl, mak.s, mak.n, struct_words(decls, src, mak.s, mak.n, a)) } else {
                  if mak.kind == 3 { bind_enum_slot(slots, decls, src, ns, nl, mak.s, mak.n, 1 + enum_inst_words(decls, src, mak.s, mak.n, a)) } else {
                    if mak.kind == 5 { bind_array_slot(slots, src, ns, nl, mak.nel, arr_elem_info(mak.ehead, src, decls, a, ptr(slots))) } else {
                      bind_str_slot(slots, src, ns, nl)
                    }
                  }
                }
              } else if struct_branch_span(v, ptr(slots), decls, src, a).n != 0 {
                ## #1992: `name := if c { t } else { mk() }`, the first branch a place of a struct.
                bsp := struct_branch_span(v, ptr(slots), decls, src, a)
                bind_struct_slot(slots, decls, src, ns, nl, bsp.s, bsp.n, struct_words(decls, src, bsp.s, bsp.n, a))
              } else if value_is_float(v, ptr(slots), src, decls, a) or float_ret_call(v, decls, src) {
                ## a `name : f64 = …` / `name := f64(…)` / float-arithmetic / `name := floatfn(…)`
                ## binding — one word, ek 9. (A float-RETURNING call delivers in %xmm0; the scalar store
                ## reads it back via `emit_gas`, which moves %xmm0→%rax for such a call.)
                bind_float_slot(slots, src, ns, nl)
              } else {
                lts := local_type_span(src, ns, nl)
                if lts.n != 0 {
                  ## a `p : ptr(<opt mut> Struct) = …` local (e.g. `bitcast(ptr(Pt), addr)`): bind as a
                  ## POINTER-TO-STRUCT (ek 7) carrying the POINTEE struct span, so `p.f` / `p.f = v`
                  ## resolve through the pointer (the down-growing pointee layout) rather than as a bare
                  ## scalar whose fields collapse onto p's own slot. Preserves the pointee type that a
                  ## bitcast-to-`ptr(Struct)` established. A non-struct-pointer annotation stays ek 0.
                  ## #1827 — read the pointee off the type the annotation NAMES: a bare type parameter
                  ## (`q : T` at `T = ptr(Node)`) through this instance, an alias (`q : P`, `P := ptr(Node)`)
                  ## through its declaration. Read off the spelling, both bound `q` as a scalar and
                  ## `deref(q).b` lowered to the constant 0.
                  pty := ann_named_type(src, lts.s, lts.n, decls, sub)
                  pps := ptr_pointee_struct_span(src, pty.s, pty.n, decls, a)
                  ## A DECLARED `x : f64 = …` / `x : f32 = …` local binds as a FLOAT slot (ek 9) so a later
                  ## `u64(x)` TRUNCATES the float instead of reading its raw IEEE bits as an integer. The
                  ## value-driven classification above misses it when the initializer is an INDIRECT call
                  ## through a fn VALUE (which has no `Decl` to read a return type from — FN-6). `src/`
                  ## declares no `: f64`/`: f32` local, and every `lib/` one has a float-valued RHS already
                  ## classified above, so this reclassifies nothing that built before → fixpoint-neutral.
                  ltn := str_at((src + lts.s), lts.n)
                  if ltn == "f64" or ltn == "f32" { bind_float_slot(slots, src, ns, nl) } else {
                    pes := ptr_pointee_enum_span(src, pty.s, pty.n, decls)
                    if pps.n != 0 { bind_ptrstruct_slot(slots, src, ns, nl, pps.s, pps.n) }
                    else if pes.n != 0 { bind_ptrenum_slot(slots, src, ns, nl, pes.s, pes.n) }
                    else { bind_slot_typed(slots, src, ns, nl, lts.s, lts.n) }
                  }
                }
                else {
                  ## No declared type — INFER the scalar type from the init (`x := f(…)` / `x := T(y)` /
                  ## `x := <var>`) and record it, so `x`'s arithmetic routes to num.al's guarded operators
                  ## (widening checked coverage). 0/0 → leave untyped (direct wrapping lowering, as before).
                  its := infer_local_scalar_type(v, ptr(slots), decls, src, a)
                  if its.n != 0 { bind_slot_typed(slots, src, ns, nl, its.s, its.n) }
                  else { bind_slot(slots, src, ns, nl) }
                }
              }
            }
            if slot_of(ptr(slots), src, ns, nl) >= 0 {
              dk := deref(svec_at(SlotEntry, ptr(slots), entry_of(ptr(slots), src, ns, nl))).ek
              if dk == 2 or dk == 3 { take_loop_word(ctslots, v) }
            }
            s = nx
          }
          Stmt::While(c, b, nx) => {
            collect_value_slots(ptr(slots), c, src, decls, a, synth, sub, ctslots)
            collect_slots(slots, b, src, decls, a, synth, sub, ctslots)
            s = nx
          }
          Stmt::Loop(b, nx) => {
            collect_slots(slots, b, src, decls, a, synth, sub, ctslots)
            s = nx
          }
          Stmt::Unchecked(b, nx) => {
            collect_slots(slots, b, src, decls, a, synth, sub, ctslots)
            s = nx
          }
          Stmt::AllocWith(ae, b, nx) => {
            collect_value_slots(ptr(slots), ae, src, decls, a, synth, sub, ctslots)
            collect_slots(slots, b, src, decls, a, synth, sub, ctslots)
            s = nx
          }
          Stmt::Break(bv, _bd, nx) => { if ir::expr_present(bv) { collect_value_slots(ptr(slots), bv, src, decls, a, synth, sub, ctslots) } ; s = nx }
          Stmt::Continue(_cd, nx) => { s = nx }
          ## A bare expression statement (a call evaluated for effect, result discarded) introduces
          ## no new local — no slot is reserved.
          Stmt::ExprStmt(e, nx) => { collect_value_slots(ptr(slots), e, src, decls, a, synth, sub, ctslots); s = nx }
          ## A struct field mutation `var.field = e` introduces no new local — the base var was
          ## already bound (as a struct local) by an earlier `Assign`, so no slot is reserved.
          Stmt::FieldAssign(bns, bnl, fns, fnl, fv, nx) => {
            collect_value_slots(ptr(slots), fv, src, decls, a, synth, sub, ctslots)
            take_loop_word(ctslots, fv)
            s = nx
          }
          ## A nested-field store `o.i.v = e` introduces no new local (base + value are read, not bound).
          Stmt::FieldPathAssign(pl, fpv, nx) => {
            collect_value_slots(ptr(slots), pl, src, decls, a, synth, sub, ctslots)
            collect_value_slots(ptr(slots), fpv, src, decls, a, synth, sub, ctslots)
            take_loop_word(ctslots, fpv)
            s = nx
          }
          ## An early `return e` introduces no new local (the value expr is read, not bound).
          Stmt::Return(rv, nx) => {
            collect_value_slots(ptr(slots), rv, src, decls, a, synth, sub, ctslots)
            s = nx
          }
          ## A `deref(p) = v` store introduces no new local (the pointer + value are read).
          Stmt::DerefAssign(ptr, val, nx) => {
            collect_value_slots(ptr(slots), ptr, src, decls, a, synth, sub, ctslots)
            collect_value_slots(ptr(slots), val, src, decls, a, synth, sub, ctslots)
            take_loop_word(ctslots, val)
            s = nx
          }
          ## An `arr[i] = v` write introduces no new local — the array local was already bound (by
          ## an earlier `Assign` of an array literal), and the index + value are read, not bound.
          Stmt::IndexAssign(ib, ii, iv, nx) => {
            collect_value_slots(ptr(slots), ib, src, decls, a, synth, sub, ctslots)
            collect_value_slots(ptr(slots), ii, src, decls, a, synth, sub, ctslots)
            collect_value_slots(ptr(slots), iv, src, decls, a, synth, sub, ctslots)
            s = nx
          }
          ## An `a[i].f = v` element-field write introduces no new local (the array local was bound
          ## by an earlier `Assign`; the index + value are read, not bound).
          Stmt::IndexFieldAssign(fia, fii, ifs, ifl, fiv, nx) => {
            collect_value_slots(ptr(slots), fia, src, decls, a, synth, sub, ctslots)
            collect_value_slots(ptr(slots), fii, src, decls, a, synth, sub, ctslots)
            collect_value_slots(ptr(slots), fiv, src, decls, a, synth, sub, ctslots)
            s = nx
          }
          ## A statement-position `if` / `match`: recurse into the branch / arm body statement
          ## lists so any locals THEY introduce (an `Assign` inside a branch) get a frame slot.
          ## The branches share the function frame (no per-block scoping in this slice).
          Stmt::If(c, th, el, nx) => {
            collect_value_slots(ptr(slots), c, src, decls, a, synth, sub, ctslots)
            collect_slots(slots, th, src, decls, a, synth, sub, ctslots)
            collect_slots(slots, el, src, decls, a, synth, sub, ctslots)
            s = nx
          }
          Stmt::Match(sc, ah, nx) => {
            collect_value_slots(ptr(slots), sc, src, decls, a, synth, sub, ctslots)
            ## Resolve the scrutinee's enum type (a `Var` slot ek 3), then for each arm bind a SINGLE
            ## struct/enum-typed payload binding as a REAL aggregate slot (ek 2/3) with its resolved type — so a
            ## `j := <payload binding>` inside the arm infers the payload's aggregate type (var_agg_info reads ek
            ## + type span) instead of a scalar slot (a later `match j` would then read only word 0 → wrong arm).
            ## `emit_match` re-aliases each payload binding per arm (last-wins), so this reservation is unused at
            ## emit on every backend — it only feeds collect-time slot typing. Bound before each arm's recursion;
            ## left in the map (payload names are arm-local). Multi-binding / scalar payloads keep the scalar path.
            msc := var_name_span(sc)
            mut mes := 0
            mut mel := 0
            if msc.n != 0 {
              ment := deref(svec_at(SlotEntry, ptr(slots), entry_of(ptr(slots), src, msc.s, msc.n)))
              if lower_ctx::streq(src, ment.ns, ment.nl, msc.s, msc.n) and ment.ek == 3 { mes = ment.sns; mel = ment.snl }
            }
            mut arm : Option(ptr(mut Arm)) = ah
            loop {
              match arm {
                Some(armq) => {
                  am := deref(arm_p(armq))
                  if mes != 0 {
                    mnb := bind_count(am.binds_head)
                    if mnb == 1 {
                      mpty := variant_payload_type(decls, src, mes, mel, am.vs, am.vl, a)
                      if mpty.n != 0 {
                        match am.binds_head {
                          Some(mbh) => {
                            mpbn := base_type_name(src, mpty.s, mpty.n)
                            ## #1318 — a `Slice(T)` payload of struct/enum/str elements is a slice VIEW, so a
                            ## `for x in <binding>` in the arm sizes its loop var as the element (the library's
                            ## `Slice` is also a struct decl, which would bind the nominal two-word struct).
                            mspl := slice_payload_layout(decls, src, mpty.s, mpty.n, a)
                            if mspl.is_slice { bind_slice_slot(slots, src, bnd_ns(mbh), bnd_nl(mbh), mspl.stride, mspl.eek, mspl.ess, mspl.esl) }
                            else if struct_decl_of(decls, src, mpbn.s, mpbn.n) >= 0 { bind_struct_slot(slots, decls, src, bnd_ns(mbh), bnd_nl(mbh), mpty.s, mpty.n, struct_words(decls, src, mpty.s, mpty.n, a)) }
                            else if enum_decl_of(decls, src, mpbn.s, mpbn.n) >= 0 { bind_enum_slot(slots, decls, src, bnd_ns(mbh), bnd_nl(mbh), mpty.s, mpty.n, 1 + enum_inst_words(decls, src, mpty.s, mpty.n, a)) }
                            else if is_niche_folded(src, mes, mel) {
                              ## #768 — a folded `Some(p)` over `ptr(S)` / `ptr(E)`: type `p` as the pointer-to-struct /
                              ## pointer-to-enum local an annotation would give it, so `n := deref(p)` in the arm binds a
                              ## struct copy (the emit-time alias in `emit_match` carries the same kind).
                              mpt := variant_bind_pointee(decls, src, mes, mel, am.vs, am.vl, 1, 0, a)
                              mpk := pointee_agg_kind(decls, src, mpt.s, mpt.n)
                              if mpk == 7 { bind_ptrstruct_slot(slots, src, bnd_ns(mbh), bnd_nl(mbh), mpt.s, mpt.n) }
                              else if mpk == 6 { bind_ptrenum_slot(slots, src, bnd_ns(mbh), bnd_nl(mbh), mpt.s, mpt.n) }
                            }
                          }
                          None => {}
                        }
                      }
                    }
                  }
                  ## #861 — a `ptr(S)` / `ptr(E)` payload binding `q` of an ORDINARY enum that a local in the arm
                  ## is initialized from took no type at collect time, so `m := deref(q)` reserved one untyped
                  ## word (its fields read 0) and `r := q` was an untyped scalar (`deref(r).f` read 0). A `deref`
                  ## copy needs `q` typed BEFORE the arm's locals are sized: only such an arm reserves the typed
                  ## entry (one word; `emit_match` still aliases `q` to the payload), unnamed after the arm since
                  ## payload names are arm-local. A plain copy `r := q` is retyped in place afterwards — the
                  ## same word, so no other frame moves.
                  plo := svec_len(ptr(slots))
                  if mes != 0 and is_niche_folded(src, mes, mel) == false {
                    pnb := bind_count(am.binds_head)
                    mut pb := am.binds_head
                    mut pbi : usize = 0
                    loop {
                      match pb {
                        Some(pbq) => {
                          if slot_of(ptr(slots), src, bnd_ns(pbq), bnd_nl(pbq)) < 0 and scan_init_from(InitScan.FindDerefInit, am.body_stmts, bnd_ns(pbq), bnd_nl(pbq), src, ptr(slots), 0, 0, 0) {
                            ppt := variant_bind_pointee(decls, src, mes, mel, am.vs, am.vl, pnb, pbi, a)
                            ppk := pointee_agg_kind(decls, src, ppt.s, ppt.n)
                            if ppk == 7 { bind_ptrstruct_slot(slots, src, bnd_ns(pbq), bnd_nl(pbq), ppt.s, ppt.n) }
                            else if ppk == 6 { bind_ptrenum_slot(slots, src, bnd_ns(pbq), bnd_nl(pbq), ppt.s, ppt.n) }
                          }
                          pbi += 1
                          pb = bnd_next(pbq)
                        }
                        None => { break }
                      }
                    }
                  }
                  phi := svec_len(ptr(slots))
                  collect_slots(slots, am.body_stmts, src, decls, a, synth, sub, ctslots)
                  for pk in plo..phi { unname_slot(ptr(slots), pk) }
                  if mes != 0 and is_niche_folded(src, mes, mel) == false {
                    rnb := bind_count(am.binds_head)
                    mut rb := am.binds_head
                    mut rbi : usize = 0
                    loop {
                      match rb {
                        Some(rbq) => {
                          if slot_of(ptr(slots), src, bnd_ns(rbq), bnd_nl(rbq)) < 0 {
                            rpt := variant_bind_pointee(decls, src, mes, mel, am.vs, am.vl, rnb, rbi, a)
                            rpk := pointee_agg_kind(decls, src, rpt.s, rpt.n)
                            if rpk == 7 or rpk == 6 { scan_init_from(InitScan.RetypeCopies, am.body_stmts, bnd_ns(rbq), bnd_nl(rbq), src, ptr(slots), rpk, rpt.s, rpt.n) }
                          }
                          rbi += 1
                          rb = bnd_next(rbq)
                        }
                        None => { break }
                      }
                    }
                  }
                  arm = am.next
                }
                None => { break }
              }
            }
            s = nx
          }
          ## A `for i in lo .. hi { body }` introduces the loop variable `i` as a scalar local
          ## (its own frame slot), then recurses into the body for any locals THAT introduces.
          Stmt::For(fns, fnl, flo, fhi, fb, nx) => {
            collect_value_slots(ptr(slots), flo, src, decls, a, synth, sub, ctslots)
            collect_value_slots(ptr(slots), fhi, src, decls, a, synth, sub, ctslots)
            ## The loop var: an element of a FLOAT array (`ek==5, eek==9`) iterates as a float local
            ## (`ek==9`, the xmm path); otherwise a plain scalar slot. Only the iterable form (fhi==0)
            ## has a Var iterable to inspect; a range-`for`'s `flo` is the lo bound.
            mut lv_float := false
            mut lv_agg : u8 = 0        ## 2 = struct-element array, 3 = enum-element array (the loop var is that aggregate)
            mut lv_str := false        ## a str-ELEMENT slice/array (eek 4): the loop var is a 2-word str
            mut lv_es := 0
            mut lv_el := 0
            if unchecked bitcast(usize, fhi) == 0 {
              fbv := var_name_span(flo)
              ## a global ARRAY iterable (`for e in ARR`, ARR a `mut` array global) has NO frame slot — check
              ## it FIRST and bind the loop var from the ArrayLit's first element (a STRUCT element → an
              ## aggregate loop var; a scalar element leaves lv_agg 0 → scalar). Reading a slot for it (the
              ## `else`) would deref entry_of == -1 = garbage.
              gmgv := if fbv.n != 0 { mut_global_value(decls, src, fbv.s, fbv.n) } else { unchecked bitcast(ptr(Expr), 0) }
              if unchecked bitcast(usize, gmgv) != 0 and array_lit_info(gmgv).is_a {
                gmgvehi := array_lit_info(gmgv)
                gesli := struct_lit_info(arg_expr_at(gmgvehi.ehead, 0, a))
                if gesli.is_s { lv_agg = 2; lv_es = gesli.ss; lv_el = gesli.sl }
              } else {
                if fbv.n != 0 {
                  fse := deref(svec_at(SlotEntry, ptr(slots), entry_of(ptr(slots), src, fbv.s, fbv.n)))
                  if fse.ek == 5 and fse.eek == 9 { lv_float = true }
                  if fse.ek == 5 and fse.eek == 2 { lv_agg = 2; lv_es = fse.sns; lv_el = fse.snl }
                  if fse.ek == 5 and fse.eek == 3 { lv_agg = 3; lv_es = fse.sns; lv_el = fse.snl }
                }
                ## a `str`-element iterable (a `Slice(str)` local or param, a `[str; N]` local, a range slice
                ## of one, or a `Slice(str)`-returning call): the loop var is a 2-word str. The emitter asks
                ## the same `for_iter_str_elem`, so the binding and the element copy agree (#1177).
                lv_str = for_iter_str_elem(flo, ptr(slots), decls, src, a, sub.gps, sub.gpl, sub.its, sub.itl, sub.gps2, sub.gpl2, sub.its2, sub.itl2)
                ## a struct/enum-element `Slice(T)`-returning call iterated directly: the loop var is that
                ## aggregate. The emitter asks the same `for_call_agg_elem` (#1211).
                fca := for_call_agg_elem(flo, decls, src, a, sub.gps, sub.gpl, sub.its, sub.itl, sub.gps2, sub.gpl2, sub.its2, sub.itl2)
                if fca.eek == 2 { lv_agg = 2; lv_es = fca.ess; lv_el = fca.esl }
                if fca.eek == 3 { lv_agg = 3; lv_es = fca.ess; lv_el = fca.esl }
              }
            }
            if lv_agg == 2 { bind_struct_slot(slots, decls, src, fns, fnl, lv_es, lv_el, struct_words(decls, src, lv_es, lv_el, a)) } else {
              if lv_agg == 3 { bind_enum_slot(slots, decls, src, fns, fnl, lv_es, lv_el, 1 + enum_inst_words(decls, src, lv_es, lv_el, a)) } else {
                if lv_str { bind_str_slot(slots, src, fns, fnl) } else {
                  if lv_float { bind_float_slot(slots, src, fns, fnl) } else { bind_slot(slots, src, fns, fnl) }
                }
              }
            }
            ## ITERABLE `for x in <slice>` (fhi == 0): reserve a hidden loop-index slot immediately after
            ## the loop var. Range-`for` (fhi != 0) reserves nothing.
            ## #1330 — the entry is OWNED by this loop: it carries no name (`nl = 0`, so no `slot_of` lookup
            ## ever finds it) and records the loop var's span start in `ns`, unique to this `for`, so
            ## `for_index_slot` finds this reservation. "Right after the loop var" holds only when the var's
            ## name is fresh here: a name bound earlier in the function (a sibling scope that has ended,
            ## Declarations §6.1) keeps its first slot, the binders above no-op, and `slot_of(x) + 1` is
            ## whatever was bound after that first binding (a live local the index overwrote).
            ## For a NON-VAR iterable (`for x in f()` / `for c in bytes(s)` — a call/expr, not a Var) also
            ## reserve a 2-word {ptr,len} MATERIALIZATION temp (the two entries right after the index) so the iterable is
            ## evaluated ONCE before the loop into a place the counted loop reads (one-time materialization).
            if unchecked bitcast(usize, fhi) == 0 {
              ioff := svec_len(ptr(slots))
              svec_push(slots, SlotEntry(ns = fns, nl = 0, off = ioff, sns = 0, snl = 0, ek = 0, estride = 1, eek = 0, is_ref = false))
              if var_name_span(flo).n == 0 {
                tpo := svec_len(ptr(slots))
                svec_push(slots, SlotEntry(ns = 0, nl = 0, off = tpo, sns = 0, snl = 0, ek = 0, estride = 1, eek = 0, is_ref = false))
                tlo := svec_len(ptr(slots))
                svec_push(slots, SlotEntry(ns = 0, nl = 0, off = tlo, sns = 0, snl = 0, ek = 0, estride = 1, eek = 0, is_ref = false))
              }
            }
            collect_slots(slots, fb, src, decls, a, synth, sub, ctslots)
            s = nx
          }
          Stmt::CompIf(ccond, cthen, celse, nx) => {
            collect_slots(slots, cthen, src, decls, a, synth, sub, ctslots)
            collect_slots(slots, celse, src, decls, a, synth, sub, ctslots)
            s = nx
          }
          Stmt::CompFor(cvs, cvl, civ, cb, nx) => {
            collect_slots(slots, cb, src, decls, a, synth, sub, ctslots)
            s = nx
          }
          Stmt::CompForRange(rvs, rvl, rlo, rhi, rb, nx) => {
            ## `comptime for i in lo .. hi { body }` — the loop var `i` is a scalar local set to each
            ## constant during the unroll; reserve its slot, then collect the body's locals (the body is
            ## emitted once per iteration into these same slots).
            rb0 := bind_slot(slots, src, rvs, rvl)
            collect_slots(slots, rb, src, decls, a, synth, sub, ctslots)
            s = nx
          }
          Stmt::CompMatch(cmsc, cmah, nx) => {
            mut car : Option(ptr(mut Arm)) = cmah
            loop { match car { Some(carq) => { cam := deref(arm_p(carq)); collect_slots(slots, cam.body_stmts, src, decls, a, synth, sub, ctslots); car = cam.next }; None => { break } } }
            s = nx
          }
        }
      }
      None => { break }
    }
  }
}
