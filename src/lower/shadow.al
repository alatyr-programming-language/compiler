## selfhost::lower::shadow — A LOCAL THAT TAKES THE PLACE OF AN OUTER ONE (#2297). Declarations §6.1: an inner
## declaration hides the outer name inside its own scope, and the outer one is visible again after it. The
## legacy emitters of the aarch64, riscv64 and wasm back ends keep one place per NAME of a function, so the
## inner local writes over the outer one, and either is read as the other's type. The shared IR gives each
## its own place; a function reaches a legacy emitter only when the IR does not build it there (one that holds
## a float). Each of them asks here at the inner declaration and traps instead of the store.
##
## A CHILD module under MOD-12: a name it does not import is `lower.al`'s own, through the ancestor chain.
stmt_p := ast::stmt_p
arm_p := ast::arm_p
param_p := ast::param_p
stmt_next := ast::stmt_next
(Arm, Decl, Expr, Param, Stmt) := ast
local_type_span := ast::local_type_span
stmt_same := ast::stmt_same
(CSpan) := lower_ctx
(base_type_name, struct_decl_of, enum_decl_of) := lower_layout

## What declares the inner name: a declaration statement with its initialiser, the variable of a range `for` (an
## integer), or that of a `for` over the collection given.
pub Inner := enum { Local(ptr(Expr)), Index, Item(ptr(Expr)) }

## Does the declaration `[ns, ns+nl)` of the function whose statements are `body` write over a value of an outer
## local or parameter of its name that is read afterwards, or meet a pair of types that one place cannot hold
## (`place_mixes`)? `own_params`: the back end keeps a parameter apart from the locals of its name (wasm).
pub hides_live_local := fn(decls : ptr(rt::Vec), src : ptr(u8), body : Option(ptr(mut Stmt)), ns : usize, nl : usize, by : Inner, own_params : bool) -> bool {
  if ast::span_is_synthetic(ns) { return false }
  ## `_ := v` binds nothing (Grammar §3.1)
  if nl == 1 and str_at((src + ns), 1) == "_" { return false }
  match by {
    Inner::Local(_v) => { if not ast::assign_is_decl(src, ns, nl) { return false } }
    Inner::Index => {}
    Inner::Item(_c) => {}
  }
  mut d : usize = 0
  match fn_of_body(decls, body) { Some(x) => { d = x }; None => { return false } }
  dd := deref(lower_ctx::decl_get(decls, d))
  tail := Option(ptr(Expr)).Some(dd.value)
  mut out : UfcsBind = UfcsBind.Outer
  match ufcs_scope_body(body, tail, ns, nl, src) { Some(x) => { out = x }; None => { return false } }
  if same_bind(out, UfcsBind.Outer) and params_type(src, dd.params_head, ns, nl).n == 0 { return false }
  end := fn_text_end(decls, dd)
  w0 := HideWalk(src = src, body = body, tail = dd.value, d = ns, p = ns, n = nl)
  ## a `for` variable is read from the place of the parameter of its name, whatever lies between them
  if not is_local(by) and not same_bind(out, UfcsBind.Outer) and params_type(src, dd.params_head, ns, nl).n != 0
      and param_apart(w0, decls, dd, by, own_params) and inner_read(w0, dd, end, out, by, false, false) { return true }
  ## a local is in the place of the parameter of its name in the same way
  if is_local(by) and not own_params and not same_bind(out, UfcsBind.Outer) and params_type(src, dd.params_head, ns, nl).n != 0 {
    if place_mixes(w0, decls, dd, UfcsBind.Outer, by, own_params, Option(ptr(Expr)).None) { return true }
    if hidden_read(w0, dd, end, UfcsBind.Outer, by, false) { return true }
  }
  mut coll := Option(ptr(Expr)).None
  ## an index is a word, and spells no type that the inner name is taken for
  mut index := false
  match hidden_kind(w0, body, Hidden.Other) {
    ## the index is the counter of its loop too: the next turn reads it
    Hidden::Counter(sq) => {
      index = true
      if not in_param_place(w0, decls, dd, by, own_params) and turns_again(w0, sq, out, end) { return true }
    }
    ## a payload keeps a place of its own, and a read of the inner name takes it for the payload
    Hidden::Payload => { return inner_read(w0, dd, end, out, by, true, false) }
    Hidden::Item(sq) => {
      match deref(stmt_p(Stmt, sq)) {
        Stmt::For(_fs, _fl, lo, _hi, _b, _nx) => { coll = Option(ptr(Expr)).Some(lo) }
        ## wildcard-ok: `hidden_kind` gives the `for` statement
        _ => {}
      }
      if mixes_above(w0, decls, dd, by, own_params) { return true }
    }
    Hidden::Other => { if mixes_above(w0, decls, dd, by, own_params) { return true } }
  }
  ## so does a parameter that a `for` variable hides, but for an item of a struct type (`place_mixes`)
  if same_bind(out, UfcsBind.Outer) and param_apart(w0, decls, dd, by, own_params) { return inner_read(w0, dd, end, out, by, false, false) }
  if not index and place_mixes(w0, decls, dd, out, by, own_params, coll) { return true }
  if own_params and same_bind(out, UfcsBind.Outer) { return false }
  hidden_read(w0, dd, end, out, by, not own_params and same_bind(out, UfcsBind.Outer) and is_item(by))
}
## Is the hidden binding `out` read past the inner declaration? Every other occurrence of the name in the text is
## asked for the binding it sees; the first one past the function is in neither its statements nor its tail, and so
## are all that follow. `whole`: an item of a struct type takes the place of a parameter from the function's start.
hidden_read := fn(w0 : HideWalk, d : Decl, end : usize, out : UfcsBind, by : Inner, whole : bool) -> bool {
  mut inside := Option(ptr(mut Stmt)).None
  if not is_local(by) { inside = for_body(w0, w0.body) }
  mut p := d.name_start + d.name_len
  while p + w0.n <= end {
    if p != w0.d and lower_ctx::streq(w0.src, p, w0.n, w0.d, w0.n) {
      w := HideWalk(src = w0.src, body = w0.body, tail = w0.tail, d = w0.d, p = p, n = w0.n)
      if sees(w, p, out) and not sees_entry(w0, inside, p) and not binds_anew(w0.src, p, w0.n) and not plain_store(w0.src, p, w0.n) {
        if whole or address_kept(w0.src, p) or read_after(w, out) { return true }
      }
    }
    p += 1
  }
  false
}
## What the inner declaration hides, where that decides: a match payload, the index of a range `for`, the variable
## of a `for` over the collection given, or another binding, one in an expression block among them.
Hidden := enum { Payload, Counter(ptr(mut Stmt)), Item(ptr(mut Stmt)), Other }
hidden_kind := fn(w : HideWalk, head : Option(ptr(mut Stmt)), cur0 : Hidden) -> Hidden {
  mut cur : Hidden = cur0
  mut s := head
  loop {
    match s {
      Some(sq) => {
        nx := stmt_next(sq)
        st : Stmt = deref(stmt_p(Stmt, sq))
        if list_holds(w, s, w.d) and not list_holds(w, nx, w.d) {
          match st {
            Stmt::Assign(ans, _al, _v, _nx) => { if ans == w.d { return cur } }
            Stmt::For(fs, fl, _lo, hi, b, _nx) => {
              if fs == w.d { return cur }
              if list_holds(w, b, w.d) {
                if lower_ctx::streq(w.src, fs, fl, w.d, w.n) {
                  cur = Hidden.Counter(sq)
                  if no_bound(hi) { cur = Hidden.Item(sq) }
                }
                return hidden_kind(w, b, cur)
              }
            }
            Stmt::While(_c, b, _nx) => { if list_holds(w, b, w.d) { return hidden_kind(w, b, cur) } }
            Stmt::Loop(b, _nx) => { if list_holds(w, b, w.d) { return hidden_kind(w, b, cur) } }
            Stmt::Unchecked(b, _nx) => { if list_holds(w, b, w.d) { return hidden_kind(w, b, cur) } }
            Stmt::AllocWith(_ae, b, _nx) => { if list_holds(w, b, w.d) { return hidden_kind(w, b, cur) } }
            Stmt::If(_c, t, e, _nx) => {
              if list_holds(w, t, w.d) { return hidden_kind(w, t, cur) }
              if list_holds(w, e, w.d) { return hidden_kind(w, e, cur) }
            }
            Stmt::Match(_sc, ah, _nx) => { return hidden_in_arms(w, ah, cur) }
            Stmt::CompFor | Stmt::CompForRange | Stmt::CompIf | Stmt::CompMatch | Stmt::FieldAssign | Stmt::Return
              | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign | Stmt::FieldPathAssign | Stmt::Break
              | Stmt::Continue | Stmt::ExprStmt => {}
          }
          return Hidden.Other
        }
        match st {
          Stmt::Assign(ans, anl, _v, _nx) => {
            if lower_ctx::streq(w.src, ans, anl, w.d, w.n) and ast::assign_is_decl(w.src, ans, anl) { cur = Hidden.Other }
          }
          Stmt::While | Stmt::Loop | Stmt::For | Stmt::If | Stmt::Match | Stmt::Unchecked | Stmt::AllocWith
            | Stmt::CompIf | Stmt::CompFor | Stmt::CompForRange | Stmt::CompMatch | Stmt::Return | Stmt::Break
            | Stmt::Continue | Stmt::ExprStmt | Stmt::FieldAssign | Stmt::DerefAssign | Stmt::IndexAssign
            | Stmt::IndexFieldAssign | Stmt::FieldPathAssign => {}
        }
        s = nx
      }
      None => { break }
    }
  }
  Hidden.Other
}
hidden_in_arms := fn(w : HideWalk, ah : Option(ptr(mut Arm)), cur0 : Hidden) -> Hidden {
  mut m := ah
  loop {
    match m {
      Some(mq) => {
        am := deref(arm_p(mq))
        if list_holds(w, am.body_stmts, w.d) {
          mut cur : Hidden = cur0
          mut bd := am.binds_head
          loop {
            match bd {
              Some(bq) => {
                if lower_ctx::streq(w.src, ast::bnd_ns(bq), ast::bnd_nl(bq), w.d, w.n) { cur = Hidden.Payload }
                bd = ast::bnd_next(bq)
              }
              None => { break }
            }
          }
          return hidden_kind(w, am.body_stmts, cur)
        }
        m = am.next
      }
      None => { break }
    }
  }
  Hidden.Other
}
## All bindings of the name around the inner one are in its place: does one further out than the hidden one mix with it
## (`place_mixes`)?
mixes_above := fn(w0 : HideWalk, decls : ptr(rt::Vec), dd : Decl, by : Inner, own_params : bool) -> bool {
  mut q := w0.d
  mut left : usize = 8
  while left > 0 {
    left -= 1
    at := HideWalk(src = w0.src, body = w0.body, tail = w0.tail, d = q, p = q, n = w0.n)
    ## the place where the binding that `q` hides is declared
    mut up := q
    match hidden_kind(at, w0.body, Hidden.Other) {
      Hidden::Item(sq) => { up = for_name(sq, q) }
      Hidden::Counter(sq) => { up = for_name(sq, q) }
      Hidden::Payload => { return false }
      Hidden::Other => { up = typed_name(at, q) }
    }
    if up == q { return false }
    q = up
    mut out : UfcsBind = UfcsBind.Outer
    match ufcs_scope_body(w0.body, Option(ptr(Expr)).Some(w0.tail), q, w0.n, w0.src) { Some(x) => { out = x }; None => { return false } }
    ## the parameter: `hides_live_local` asks for it
    if same_bind(out, UfcsBind.Outer) { return false }
    w := HideWalk(src = w0.src, body = w0.body, tail = w0.tail, d = w0.d, p = w0.d, n = w0.n)
    if is_typed(out) and place_mixes(w, decls, dd, out, by, own_params, Option(ptr(Expr)).None) { return true }
  }
  false
}
is_typed := fn(b : UfcsBind) -> bool {
  match b {
    UfcsBind::Typed(_s, _n) => { true }
    UfcsBind::Init(_v) => { true }
    ## wildcard-ok: a binding of any other kind spells no type here, a kind added later too
    _ => { false }
  }
}
## The name of the `for` statement `sq`, or `q`.
for_name := fn(sq : ptr(mut Stmt), q : usize) -> usize {
  match deref(stmt_p(Stmt, sq)) {
    Stmt::For(fs, _fl, _lo, _hi, _b, _nx) => { fs }
    ## wildcard-ok: `hidden_kind` gives the `for` statement
    _ => { q }
  }
}
## The name of the declaration `k : T` whose binding the occurrence `q` sees, or `q`.
typed_name := fn(w : HideWalk, q : usize) -> usize {
  match ufcs_scope_body(w.body, Option(ptr(Expr)).Some(w.tail), q, w.n, w.src) {
    Some(b) => {
      match b {
        UfcsBind::Typed(s, _n) => {
          c := back_ws(w.src, s)
          if c == 0 or str_at((w.src + c - 1), 1) != ":" { return q }
          e := back_ws(w.src, c - 1)
          if e < w.n or not lower_ctx::streq(w.src, e - w.n, w.n, w.d, w.n) { return q }
          e - w.n
        }
        ## wildcard-ok: a binding of any other kind has no type to find its name by
        _ => { q }
      }
    }
    None => { q }
  }
}
## May the loop `sq` take its next turn past the inner declaration in its body? A `break` of it leaves it; without a
## `continue` before the function's end `end`, no other jump is there.
turns_again := fn(w : HideWalk, sq : ptr(mut Stmt), out : UfcsBind, end : usize) -> bool {
  st : Stmt = deref(stmt_p(Stmt, sq))
  match st {
    Stmt::For(_fs, _fl, _lo, _hi, b, _nx) => {
      f := flow_list(w, b, out)
      if flow_hits(f) or flow_outs(f) { return true }
      if not flow_jumps(f) { return false }
    }
    Stmt::Assign | Stmt::While | Stmt::Loop | Stmt::If | Stmt::Match | Stmt::Unchecked | Stmt::AllocWith | Stmt::CompIf
      | Stmt::CompFor | Stmt::CompForRange | Stmt::CompMatch | Stmt::Return | Stmt::Break | Stmt::Continue
      | Stmt::ExprStmt | Stmt::FieldAssign | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign
      | Stmt::FieldPathAssign => { return true }
  }
  mut p := w.d
  while p + 8 <= end {
    if str_at((w.src + p), 8) == "continue" { return true }
    p += 1
  }
  false
}
## Has a `for` no upper bound, so that it goes over a collection?
no_bound := fn(hi : ptr(Expr)) -> bool {
  ## null-ok: an iterable `For` has no upper bound and carries a null Expr link (ast.al)
  unchecked bitcast(usize, hi) == 0
}
## Is the inner local, of one word, in the place of the parameter of its name, apart from the counter of a `for`?
in_param_place := fn(w : HideWalk, decls : ptr(rt::Vec), d : Decl, by : Inner, own_params : bool) -> bool {
  if own_params or not is_local(by) or params_type(w.src, d.params_head, w.d, w.n).n == 0 { return false }
  k := HideTypes(w = w, decls = decls, params = d.params_head, ms = d.mod_start, ml = d.mod_len)
  h : Held = held_of_inner(k, by, inner_type(k, by))
  is_one_word(h) or is_float(h)
}
## Does the back end keep the parameter that the `for` variable `by` hides in a place of its own?
param_apart := fn(w : HideWalk, decls : ptr(rt::Vec), d : Decl, by : Inner, own_params : bool) -> bool {
  match by {
    Inner::Index => { true }
    Inner::Item(_c) => {
      if own_params { return true }
      k := HideTypes(w = w, decls = decls, params = d.params_head, ms = d.mod_start, ml = d.mod_len)
      not is_struct(k, inner_type(k, by))
    }
    Inner::Local(_v) => { false }
  }
}
## Is the inner name read? With `payload`, one read through `ptr(k)` is right, and the address of the payload is
## the inner one's. A name past the declaration that does not see the hidden binding counts as a read; where the
## walk cannot tell a `for` variable from a payload, one in the loop does. With `passed`, only a read as an
## argument of a call counts.
inner_read := fn(w : HideWalk, d : Decl, end : usize, out : UfcsBind, by : Inner, payload : bool, passed : bool) -> bool {
  mut inside : Option(ptr(mut Stmt)) = Option(ptr(mut Stmt)).None
  match by { Inner::Local(_v) => {}; Inner::Index => { inside = for_body(w, w.body) }; Inner::Item(_c) => { inside = for_body(w, w.body) } }
  ## a `for` in an expression block is not found: it counts as read
  if not is_local(by) and not ast::stmt_any(inside) { return true }
  mut p := d.name_start + d.name_len
  while p + w.n <= end {
    if p != w.d and lower_ctx::streq(w.src, p, w.n, w.d, w.n) {
      kept := payload and address_kept(w.src, p)
      mut inner := false
      match by {
        Inner::Local(_v) => { if p > w.d and expr_or_list_holds(w, p) and not sees(w, p, out) and not sees(w, p, UfcsBind.Outer) and not binds_anew(w.src, p, w.n) { inner = true } }
        Inner::Index => { inner = sees_entry(w, inside, p) and not binds_anew(w.src, p, w.n) }
        Inner::Item(_c) => { inner = sees_entry(w, inside, p) and not binds_anew(w.src, p, w.n) }
      }
      if passed and not is_passed(w.src, p, w.n) { inner = false }
      if inner and not kept { return true }
      if kept and not inner and sees(w, p, out) { return true }
    }
    p += 1
  }
  false
}
expr_or_list_holds := fn(w : HideWalk, at : usize) -> bool { list_holds(w, w.body, at) or expr_holds(w, w.tail, at) }
## Does the occurrence at `at` in the statements `b` see the binding they start with?
sees_entry := fn(w : HideWalk, b : Option(ptr(mut Stmt)), at : usize) -> bool {
  match ufcs_scope_stmts(b, at, w.n, UfcsBind.Outer, w.src) { Some(x) => { is_outer(x) }; None => { false } }
}
## The body of the `for` whose variable is the inner declaration, or None in an expression block.
for_body := fn(w : HideWalk, head : Option(ptr(mut Stmt))) -> Option(ptr(mut Stmt)) {
  none := Option(ptr(mut Stmt)).None
  mut s := head
  loop {
    match s {
      Some(sq) => {
        nx := stmt_next(sq)
        if list_holds(w, s, w.d) and not list_holds(w, nx, w.d) {
          st : Stmt = deref(stmt_p(Stmt, sq))
          match st {
            Stmt::For(fs, _fl, _lo, _hi, b, _nx) => {
              if fs == w.d { return b }
              return for_body(w, b)
            }
            Stmt::While(_c, b, _nx) => { return for_body(w, b) }
            Stmt::Loop(b, _nx) => { return for_body(w, b) }
            Stmt::Unchecked(b, _nx) => { return for_body(w, b) }
            Stmt::AllocWith(_ae, b, _nx) => { return for_body(w, b) }
            Stmt::CompFor(_cs, _cl, _ci, b, _nx) => { return for_body(w, b) }
            Stmt::CompForRange(_rs, _rl, _lo, _hi, b, _nx) => { return for_body(w, b) }
            Stmt::If(_c, t, e, _nx) => { if list_holds(w, t, w.d) { return for_body(w, t) }
              return for_body(w, e) }
            Stmt::CompIf(_c, t, e, _nx) => { if list_holds(w, t, w.d) { return for_body(w, t) }
              return for_body(w, e) }
            Stmt::Match(_sc, ah, _nx) => { return for_body_in_arms(w, ah) }
            Stmt::CompMatch(_sc, ah, _nx) => { return for_body_in_arms(w, ah) }
            Stmt::Assign | Stmt::FieldAssign | Stmt::Return | Stmt::DerefAssign | Stmt::IndexAssign
              | Stmt::IndexFieldAssign | Stmt::FieldPathAssign | Stmt::Break | Stmt::Continue | Stmt::ExprStmt => { return none }
          }
        }
        s = nx
      }
      None => { break }
    }
  }
  none
}
for_body_in_arms := fn(w : HideWalk, ah : Option(ptr(mut Arm))) -> Option(ptr(mut Stmt)) {
  mut m := ah
  loop {
    match m {
      Some(mq) => {
        am := deref(arm_p(mq))
        if list_holds(w, am.body_stmts, w.d) { return for_body(w, am.body_stmts) }
        m = am.next
      }
      None => { break }
    }
  }
  Option(ptr(mut Stmt)).None
}
## The inner declaration `d` and one read `p` of the name it hides, `n` bytes long, in a function.
HideWalk := struct { src : ptr(u8), body : Option(ptr(mut Stmt)), tail : ptr(Expr), d : usize, p : usize, n : usize }
## What control does past the inner declaration, over a statement list that holds it, with the outer value written
## over: it comes to the read, which settles the answer (`Hit`); it leaves the list at its end (`Out`), or by a
## `break` or a `continue` (`Jump`), or may do either (`OutJump`); or it does none of these (`Stop`).
HideFlow := enum { Hit, Out, Jump, OutJump, Stop }
flow_of := fn(hit : bool, out : bool, jump : bool) -> HideFlow {
  if hit { return HideFlow.Hit }
  if out and jump { return HideFlow.OutJump }
  if out { return HideFlow.Out }
  if jump { return HideFlow.Jump }
  HideFlow.Stop
}
flow_hits := fn(f : HideFlow) -> bool {
  match f { HideFlow::Hit => { true }; HideFlow::Out | HideFlow::Jump | HideFlow::OutJump | HideFlow::Stop => { false } }
}
flow_outs := fn(f : HideFlow) -> bool {
  match f { HideFlow::Out | HideFlow::OutJump => { true }; HideFlow::Hit | HideFlow::Jump | HideFlow::Stop => { false } }
}
flow_jumps := fn(f : HideFlow) -> bool {
  match f { HideFlow::Jump | HideFlow::OutJump => { true }; HideFlow::Hit | HideFlow::Out | HideFlow::Stop => { false } }
}

read_after := fn(w : HideWalk, out : UfcsBind) -> bool {
  f := flow_list(w, w.body, out)
  flow_hits(f) or (flow_outs(f) and expr_holds(w, w.tail, w.p))
}
## Every step is taken on the safe side: what is not read as an end of the path goes on to the next statement.
flow_list := fn(w : HideWalk, head : Option(ptr(mut Stmt)), out : UfcsBind) -> HideFlow {
  mut f := HideFlow.Out
  mut past := false
  mut s := head
  loop {
    match s {
      Some(sq) => {
        nx := stmt_next(sq)
        if not past {
          if list_holds(w, s, w.d) and not list_holds(w, nx, w.d) {
            f = flow_in(w, sq, out)
            past = true
          }
        } else {
          if list_holds(w, s, w.p) and not list_holds(w, nx, w.p) { f = HideFlow.Hit }
          f = flow_past(w, sq, out, f)
        }
        if past and (flow_hits(f) or not flow_outs(f)) { return f }
        s = nx
      }
      None => { break }
    }
  }
  f
}
## `f` past the statement `sq`, which does not hold the declaration.
flow_past := fn(w : HideWalk, sq : ptr(mut Stmt), out : UfcsBind, f : HideFlow) -> HideFlow {
  st : Stmt = deref(stmt_p(Stmt, sq))
  match st {
    Stmt::Assign(ans, anl, _v, _nx) => { flow_of(flow_hits(f), flow_outs(f) and not stores_whole(w, ans, anl, out), flow_jumps(f)) }
    Stmt::Return => { flow_of(flow_hits(f), false, flow_jumps(f)) }
    Stmt::Break | Stmt::Continue => { flow_of(flow_hits(f), false, true) }
    Stmt::While | Stmt::Loop | Stmt::For | Stmt::If | Stmt::Match | Stmt::Unchecked | Stmt::AllocWith
      | Stmt::CompIf | Stmt::CompFor | Stmt::CompForRange | Stmt::CompMatch => { flow_of(flow_hits(f), flow_outs(f), true) }
    Stmt::ExprStmt | Stmt::FieldAssign | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign
      | Stmt::FieldPathAssign => { f }
  }
}
## The same for the one statement that holds the declaration.
flow_in := fn(w : HideWalk, sq : ptr(mut Stmt), out : UfcsBind) -> HideFlow {
  st : Stmt = deref(stmt_p(Stmt, sq))
  match st {
    Stmt::Assign(ans, _al, _v, _nx) => { if ans == w.d { return HideFlow.Out } }
    Stmt::For(fs, fl, _lo, _hi, b, _nx) => {
      if fs == w.d { return HideFlow.Out }
      if list_holds(w, b, w.d) {
        ## each turn stores the variable anew (for an index, `turns_again` is asked before)
        if lower_ctx::streq(w.src, fs, fl, w.d, w.n) { return flow_turn(w, b, out) }
        return flow_loop(w, b, out)
      }
    }
    Stmt::While(c, b, _nx) => {
      if list_holds(w, b, w.d) {
        mut f := flow_loop(w, b, out)
        if expr_holds(w, c, w.p) { f = HideFlow.Hit }
        return f
      }
    }
    Stmt::Loop(b, _nx) => { if list_holds(w, b, w.d) { return flow_loop(w, b, out) } }
    Stmt::CompFor(_cs, _cl, _ci, b, _nx) => { if list_holds(w, b, w.d) { return flow_loop(w, b, out) } }
    Stmt::CompForRange(_rs, _rl, _lo, _hi, b, _nx) => { if list_holds(w, b, w.d) { return flow_loop(w, b, out) } }
    Stmt::If(_c, t, e, _nx) => {
      if list_holds(w, t, w.d) { return flow_list(w, t, out) }
      if list_holds(w, e, w.d) { return flow_list(w, e, out) }
    }
    Stmt::CompIf(_c, t, e, _nx) => {
      if list_holds(w, t, w.d) { return flow_list(w, t, out) }
      if list_holds(w, e, w.d) { return flow_list(w, e, out) }
    }
    Stmt::Unchecked(b, _nx) => { if list_holds(w, b, w.d) { return flow_list(w, b, out) } }
    Stmt::AllocWith(_ae, b, _nx) => { if list_holds(w, b, w.d) { return flow_list(w, b, out) } }
    Stmt::Match(_sc, ah, _nx) => { return flow_arms(w, sq, ah, out) }
    Stmt::CompMatch(_sc, ah, _nx) => { return flow_arms(w, sq, ah, out) }
    Stmt::FieldAssign | Stmt::Return | Stmt::DerefAssign | Stmt::IndexAssign | Stmt::IndexFieldAssign
      | Stmt::FieldPathAssign | Stmt::Break | Stmt::Continue | Stmt::ExprStmt => {}
  }
  flow_expr(w, sq)
}
## The declaration is in an expression of the statement: a read anywhere in it may follow.
flow_expr := fn(w : HideWalk, sq : ptr(mut Stmt)) -> HideFlow {
  h := list_holds(w, Option(ptr(mut Stmt)).Some(sq), w.p) and not list_holds(w, stmt_next(sq), w.p)
  flow_of(h, true, true)
}
## The body `b` of a loop that binds the hidden name itself: no turn reads what the one before it left.
flow_turn := fn(w : HideWalk, b : Option(ptr(mut Stmt)), out : UfcsBind) -> HideFlow {
  f := flow_list(w, b, out)
  flow_of(flow_hits(f), true, flow_jumps(f))
}
## The body `b` of a loop: what comes back to its top reads what the body reads before it writes the name again.
flow_loop := fn(w : HideWalk, b : Option(ptr(mut Stmt)), out : UfcsBind) -> HideFlow {
  if list_holds(w, b, w.d) and not sees_entry(w, b, w.d) { return flow_turn(w, b, out) }
  f := flow_list(w, b, out)
  back := flow_outs(f) or flow_jumps(f)
  flow_of(flow_hits(f) or back and read_first(w, b, out), true, flow_jumps(f))
}
read_first := fn(w : HideWalk, b : Option(ptr(mut Stmt)), out : UfcsBind) -> bool {
  mut s := b
  loop {
    match s {
      Some(sq) => {
        nx := stmt_next(sq)
        if not list_holds(w, s, w.p) { return false }
        if not list_holds(w, nx, w.p) { return true }
        st : Stmt = deref(stmt_p(Stmt, sq))
        match st {
          Stmt::Assign(ans, anl, _v, _nx) => {
            if stores_whole(w, ans, anl, out) { return false }
            if lower_ctx::streq(w.src, ans, anl, w.p, w.n) and ast::assign_is_decl(w.src, ans, anl) { return false }
          }
          Stmt::While | Stmt::Loop | Stmt::For | Stmt::If | Stmt::Match | Stmt::Unchecked | Stmt::AllocWith
            | Stmt::CompIf | Stmt::CompFor | Stmt::CompForRange | Stmt::CompMatch | Stmt::Return | Stmt::Break
            | Stmt::Continue | Stmt::ExprStmt | Stmt::FieldAssign | Stmt::DerefAssign | Stmt::IndexAssign
            | Stmt::IndexFieldAssign | Stmt::FieldPathAssign => {}
        }
        s = nx
      }
      None => { break }
    }
  }
  false
}
flow_arms := fn(w : HideWalk, sq : ptr(mut Stmt), ah : Option(ptr(mut Arm)), out : UfcsBind) -> HideFlow {
  mut m := ah
  loop {
    match m {
      Some(mq) => {
        am := deref(arm_p(mq))
        if list_holds(w, am.body_stmts, w.d) {
          mut f := flow_list(w, am.body_stmts, out)
          if flow_outs(f) and expr_holds(w, am.body, w.p) { f = HideFlow.Hit }
          return f
        }
        m = am.next
      }
      None => { break }
    }
  }
  flow_expr(w, sq)
}
list_holds := fn(w : HideWalk, b : Option(ptr(mut Stmt)), at : usize) -> bool { ufcs_found(ufcs_scope_stmts(b, at, w.n, UfcsBind.Outer, w.src)) }
expr_holds := fn(w : HideWalk, e : ptr(Expr), at : usize) -> bool { ufcs_found(ufcs_scope_expr(e, at, w.n, UfcsBind.Outer, w.src)) }
## Does the occurrence at `at` see the binding `out`?
sees := fn(w : HideWalk, at : usize, out : UfcsBind) -> bool {
  match ufcs_scope_body(w.body, Option(ptr(Expr)).Some(w.tail), at, w.n, w.src) {
    Some(b) => { same_bind(b, out) }
    None => { false }
  }
}
## Is `[s, s+n)` the target of an assignment `k = v` of the whole outer binding?
stores_whole := fn(w : HideWalk, s : usize, n : usize, out : UfcsBind) -> bool {
  lower_ctx::streq(w.src, s, n, w.p, w.n) and plain_store(w.src, s, n) and sees(w, s, out)
}
plain_store := fn(src : ptr(u8), s : usize, n : usize) -> bool {
  op := ast::compound_assign_op_at(src, s, n)
  op.len == 0 and ast::assign_is_reassign(src, s, n)
}
## Is the name at `p` that of a declaration or the variable of a `for`, and so no read?
binds_anew := fn(src : ptr(u8), p : usize, n : usize) -> bool {
  if ast::assign_is_decl(src, p, n) { return true }
  b := back_ws(src, p)
  b >= 3 and b < p and str_at((src + b - 3), 3) == "for"
}
## Is the name at `p` a whole argument of a call that is no conversion?
is_passed := fn(src : ptr(u8), p : usize, n : usize) -> bool {
  mut e := p + n
  while str_at((src + e), 1) == " " or str_at((src + e), 1) == "\n" { e += 1 }
  if str_at((src + e), 1) != "," and str_at((src + e), 1) != ")" { return false }
  b := back_ws(src, p)
  if b == 0 { return false }
  if str_at((src + b - 1), 1) == "," { return true }
  if str_at((src + b - 1), 1) != "(" { return false }
  f := back_ws(src, b - 1)
  mut s := f
  while s > 0 and lower_layout::ll_ident_byte(src, s - 1) { s -= 1 }
  if s == f { return false }
  nm := str_at((src + s), f - s)
  not (lower_layout::scalar_name_is_int_conv(nm) or nm == "f64" or nm == "f32" or nm == "char" or nm == "bool" or nm == "ptr" or nm == "deref")
}
## Is the address of the name at `p` bound to a name (`q := ptr(k)`)? A read through it is no occurrence of `k`.
address_kept := fn(src : ptr(u8), p : usize) -> bool {
  mut b := back_ws(src, p)
  if b >= 3 and str_at((src + b - 3), 3) == "mut" { b = back_ws(src, b - 3) }
  if b < 4 or str_at((src + b - 4), 4) != "ptr(" { return false }
  b = back_ws(src, b - 4)
  b > 0 and str_at((src + b - 1), 1) == "="
}
back_ws := fn(src : ptr(u8), p : usize) -> usize {
  mut b := p
  while b > 0 and (str_at((src + b - 1), 1) == " " or str_at((src + b - 1), 1) == "\n" or str_at((src + b - 1), 1) == "\t") { b -= 1 }
  b
}

## What a place holds: a float; an integer narrower than a word; a `bool`; another scalar of one word; an
## aggregate; or a type that is not read here.
Held := enum { FloatWord, Narrow, BoolByte, Word, Agg, Unread }
## Do the hidden binding `out` and the inner one, in one place, give a wrong value even where the hidden one is not
## read again? The back ends find a name's type by its text, and a parameter before a local, so either is read as
## the other: an element or an index of a `for` as the parameter it hides, a narrow integer as a float.
place_mixes := fn(at : HideWalk, decls : ptr(rt::Vec), d : Decl, out : UfcsBind, by : Inner, own_params : bool, coll : Option(ptr(Expr))) -> bool {
  k := HideTypes(w = at, decls = decls, params = d.params_head, ms = d.mod_start, ml = d.mod_len)
  it := inner_type(k, by)
  param := same_bind(out, UfcsBind.Outer)
  ot := bind_type(k, out, at.d, 0)
  match by {
    Inner::Index => {}
    Inner::Item(_c) => {}
    Inner::Local(_v) => {
      if param and is_struct(k, ot) and is_struct(k, it) { return true }
      if param and not own_params and is_enum(k, ot) and is_enum(k, it) { return true }
    }
  }
  o := held_of_bind(k, out, ot)
  i := held_of_inner(k, by, it)
  if not own_params and is_enum(k, it) and (is_float(o) or is_one_word(o)) { return true }
  if not own_params and is_item(by) and is_array(k, ot) and is_array(k, it) { return true }
  if is_struct(k, ot) and is_struct(k, it) {
    ow := words_of(k, ot, 0)
    iw := words_of(k, it, 0)
    if ow.known and iw.known and ot.s != it.s and not same_struct(k, ot, it) {
      if iw.n > ow.n and own_params { return true }
      if iw.n >= ow.n and ow.float { return true }
    }
  }
  match coll { Some(c) => { if not own_params and outgrows_item(k, c, by, it, i) { return true } }; None => {} }
  ## a local with an aggregate's type is passed to a call by its address
  if not own_params and not param and not is_many_words(i) and ot.n != 0 and (is_many_words(o) or is_unread(o)) {
    if inner_read(at, d, fn_text_end(decls, d), out, by, false, true) { return true }
  }
  if param and is_item(by) { return false }
  if is_float(o) { return is_index(by) or is_narrow(i) or is_unread(i) }
  ## a `for` item spells no type to be taken for that of the inner name
  match coll { Some(_c) => { return false }; None => {} }
  is_unread(o) and is_narrow(i)
}
## Is the value of the inner name, of the type `it`, larger than an item of the hidden `for` over `c`? The place has
## the size of the item, so the value writes over what lies next to it. An item that is not read counts as a word.
outgrows_item := fn(k : HideTypes, c : ptr(Expr), by : Inner, it : CSpan, i : Held) -> bool {
  ## an array that is an item itself is held by its address
  if is_item(by) and is_array(k, it) { return false }
  mut iw := place_words(k, it, 0)
  if iw == 0 and is_many_words(i) { iw = 99 }
  mut ow := place_words(k, elem_type(k, expr_type(k, c, 0)), 0)
  if ow == 0 { ow = 1 }
  iw > ow
}
is_float := fn(h : Held) -> bool {
  match h { Held::FloatWord => { true }; Held::Narrow | Held::BoolByte | Held::Word | Held::Agg | Held::Unread => { false } }
}
is_narrow := fn(h : Held) -> bool {
  match h { Held::Narrow => { true }; Held::FloatWord | Held::BoolByte | Held::Word | Held::Agg | Held::Unread => { false } }
}
is_unread := fn(h : Held) -> bool {
  match h { Held::Unread => { true }; Held::FloatWord | Held::Narrow | Held::BoolByte | Held::Word | Held::Agg => { false } }
}
is_many_words := fn(h : Held) -> bool {
  match h { Held::Agg => { true }; Held::FloatWord | Held::Narrow | Held::BoolByte | Held::Word | Held::Unread => { false } }
}
is_one_word := fn(h : Held) -> bool {
  match h { Held::Narrow | Held::BoolByte | Held::Word => { true }; Held::FloatWord | Held::Agg | Held::Unread => { false } }
}
is_index := fn(by : Inner) -> bool { match by { Inner::Index => { true }; Inner::Local(_v) => { false }; Inner::Item(_c) => { false } } }
is_local := fn(by : Inner) -> bool { match by { Inner::Local(_v) => { true }; Inner::Index => { false }; Inner::Item(_c) => { false } } }
is_item := fn(by : Inner) -> bool { match by { Inner::Item(_c) => { true }; Inner::Index => { false }; Inner::Local(_v) => { false } } }
is_enum := fn(k : HideTypes, t : CSpan) -> bool {
  if t.n == 0 { return false }
  b := base_type_name(k.w.src, t.s, t.n)
  enum_decl_of(k.decls, k.w.src, b.s, b.n) >= 0
}
is_array := fn(k : HideTypes, t : CSpan) -> bool { t.n != 0 and str_at((k.w.src + t.s), 1) == "[" }
same_struct := fn(k : HideTypes, x : CSpan, y : CSpan) -> bool {
  a := base_type_name(k.w.src, x.s, x.n)
  b := base_type_name(k.w.src, y.s, y.n)
  struct_decl_of(k.decls, k.w.src, a.s, a.n) == struct_decl_of(k.decls, k.w.src, b.s, b.n)
}
## How many words a value of a type takes, and whether one of them is a float.
WordCount := struct { n : usize, float : bool, known : bool }
words_of := fn(k : HideTypes, t : CSpan, depth : usize) -> WordCount {
  h : Held = held_of_type(k, t, depth)
  if is_float(h) { return WordCount(n = 1, float = true, known = true) }
  if is_one_word(h) { return WordCount(n = 1, float = false, known = true) }
  mut r := WordCount(n = 0, float = false, known = false)
  if depth > 8 or not is_struct(k, t) { return r }
  b := base_type_name(k.w.src, t.s, t.n)
  d := deref(lower_ctx::decl_get(k.decls, usize(struct_decl_of(k.decls, k.w.src, b.s, b.n))))
  mut f := d.fields_head
  r.known = true
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        w := words_of(k, CSpan(s = fd.ts, n = fd.tl), depth + 1)
        r.n += w.n
        if w.float { r.float = true }
        if not w.known { r.known = false }
        f = fd.next
      }
      None => { break }
    }
  }
  r
}
## The words of a value of the type `t` as the twins lay it out, each payload of an enum counted as one; 0 when
## the type is not read.
place_words := fn(k : HideTypes, t : CSpan, depth : usize) -> usize {
  if t.n == 0 or depth > 8 { return 0 }
  if is_array(k, t) {
    n := lower_layout::parse_arr_len(k.w.src, t.s, t.n)
    e := place_words(k, elem_type(k, t), depth + 1)
    if n == 0 or e == 0 { return 99 }
    return n * e
  }
  if is_enum(k, t) {
    b := base_type_name(k.w.src, t.s, t.n)
    d := deref(lower_ctx::decl_get(k.decls, usize(enum_decl_of(k.decls, k.w.src, b.s, b.n))))
    mut most : usize = 0
    mut f := d.fields_head
    loop {
      match f {
        Some(fq) => {
          fd := deref(ast::fld_p(fq))
          if fd.arity > most { most = fd.arity }
          f = fd.next
        }
        None => { break }
      }
    }
    return 1 + most
  }
  w := words_of(k, t, depth)
  w.n
}
is_struct := fn(k : HideTypes, t : CSpan) -> bool {
  if t.n == 0 { return false }
  b := base_type_name(k.w.src, t.s, t.n)
  struct_decl_of(k.decls, k.w.src, b.s, b.n) >= 0
}
## Where the type of a name is read: the walk, the declarations, the parameters of the function and its module.
HideTypes := struct { w : HideWalk, decls : ptr(rt::Vec), params : Option(ptr(mut Param)), ms : usize, ml : usize }
## The type the declaration writes, or the one its initialiser is read to have; 0/0 when neither is read.
inner_type := fn(k : HideTypes, by : Inner) -> CSpan {
  match by {
    Inner::Local(v) => {
      t := local_type_span(k.w.src, k.w.d, k.w.n)
      if t.n != 0 { return CSpan(s = t.s, n = t.n) }
      expr_type(k, v, 0)
    }
    Inner::Index => { CSpan(s = 0, n = 0) }
    Inner::Item(c) => { elem_type(k, expr_type(k, c, 0)) }
  }
}
held_of_inner := fn(k : HideTypes, by : Inner, t : CSpan) -> Held {
  if t.n != 0 { return held_of_type(k, t, 0) }
  match by {
    Inner::Local(v) => { held_of_literal(v) }
    Inner::Index => { Held.Word }
    Inner::Item(c) => {
      match deref(c) {
        Expr::ArrayLit(_n, h) => { match h { Some(hq) => { x := deref(ast::arg_p(hq)); held_of_expr(k, x.e) }; None => { Held.Unread } } }
        Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::Bin | Expr::Unchecked | Expr::Bitcast | Expr::Call
          | Expr::StructLit | Expr::EnumLit | Expr::Var | Expr::If | Expr::Match | Expr::Field | Expr::AddrOf | Expr::Deref
          | Expr::Index | Expr::Try | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Loop => { Held.Unread }
      }
    }
  }
}
held_of_bind := fn(k : HideTypes, b : UfcsBind, t : CSpan) -> Held {
  if t.n != 0 { return held_of_type(k, t, 0) }
  match b {
    UfcsBind::Init(v) => { held_of_literal(v) }
    ## wildcard-ok: a binding of any other kind has no literal to read, a kind added later too
    _ => { Held.Unread }
  }
}
held_of_expr := fn(k : HideTypes, e : ptr(Expr)) -> Held {
  t := expr_type(k, e, 0)
  if t.n != 0 { return held_of_type(k, t, 0) }
  held_of_literal(e)
}
## The kind of an expression that spells no type.
held_of_literal := fn(e : ptr(Expr)) -> Held {
  match deref(e) {
    Expr::FloatLit => { Held.FloatWord }
    Expr::BoolLit => { Held.BoolByte }
    Expr::Num | Expr::AddrOf | Expr::Lambda | Expr::FnRef => { Held.Word }
    Expr::StrLit | Expr::ArrayLit | Expr::StructLit | Expr::EnumLit | Expr::Slice => { Held.Agg }
    Expr::Bin(op, l, r) => {
      if lower_layout::ex_is_cmp_op(op) { return Held.BoolByte }
      x := held_of_literal(l)
      if is_float(x) { return x }
      held_of_literal(r)
    }
    Expr::Unchecked(x) => { held_of_literal(x) }
    Expr::If(_c, t, _f) => { held_of_literal(t) }
    Expr::Bitcast | Expr::Call | Expr::Var | Expr::Match | Expr::Field | Expr::Deref | Expr::Index | Expr::Try
      | Expr::CompField | Expr::Loop => { Held.Unread }
  }
}
held_of_type := fn(k : HideTypes, t : CSpan, depth : usize) -> Held {
  if t.n == 0 or depth > 8 { return Held.Unread }
  b := base_type_name(k.w.src, t.s, t.n)
  nm := str_at((k.w.src + b.s), b.n)
  if nm == "f64" or nm == "f32" { return Held.FloatWord }
  if nm == "bool" { return Held.BoolByte }
  if nm == "u64" or nm == "i64" or nm == "usize" or nm == "isize" or nm == "ptr" or nm == "fn" { return Held.Word }
  if lower_layout::scalar_name_is_int_conv(nm) or nm == "char" { return Held.Narrow }
  if nm == "str" or b.n == 0 or str_at((k.w.src + t.s), 1) == "[" { return Held.Agg }
  u := lower_layout::brand_underlying(k.decls, k.w.src, b.s, b.n)
  if u.n != 0 { return held_of_type(k, CSpan(s = u.s, n = u.n), depth + 1) }
  if struct_decl_of(k.decls, k.w.src, b.s, b.n) >= 0 or enum_decl_of(k.decls, k.w.src, b.s, b.n) >= 0 { return Held.Agg }
  Held.Unread
}
## The type of the binding `b` of the name at `at`, as text.
bind_type := fn(k : HideTypes, b : UfcsBind, at : usize, depth : usize) -> CSpan {
  match b {
    UfcsBind::Outer => { params_type(k.w.src, k.params, at, k.w.n) }
    UfcsBind::Typed(s, n) => { CSpan(s = s, n = n) }
    UfcsBind::Init(v) => { expr_type(k, v, depth + 1) }
    ## wildcard-ok: a binding of any other kind spells no type here, a kind added later too
    _ => { CSpan(s = 0, n = 0) }
  }
}
## The type of `e` as text, where a declaration writes it; else 0/0.
expr_type := fn(k : HideTypes, e : ptr(Expr), depth : usize) -> CSpan {
  src := k.w.src
  none := CSpan(s = 0, n = 0)
  if depth > 8 { return none }
  match deref(e) {
    Expr::Var(s, n) => {
      if not ast::is_source_name(s) { return none }
      match ufcs_scope_body(k.w.body, Option(ptr(Expr)).Some(k.w.tail), s, n, src) {
        Some(b) => {
          if same_bind(b, UfcsBind.Outer) { return params_type(src, k.params, s, n) }
          bind_type(k, b, s, depth)
        }
        None => { none }
      }
    }
    Expr::StructLit(s, n, _k, _h) => { CSpan(s = s, n = n) }
    Expr::EnumLit(s, n, _vs, _vn, _k, _h) => { CSpan(s = s, n = n) }
    Expr::Call(s, n, _k, _h) => { call_type(k, s, n) }
    Expr::Bitcast(_x, s, n) => { CSpan(s = s, n = n) }
    Expr::Unchecked(x) => { expr_type(k, x, depth + 1) }
    Expr::If(_c, t, _f) => { expr_type(k, t, depth + 1) }
    Expr::Bin(op, l, r) => {
      if lower_layout::ex_is_cmp_op(op) { return none }
      t := expr_type(k, l, depth + 1)
      if t.n != 0 { return t }
      expr_type(k, r, depth + 1)
    }
    Expr::Field(b, s, n) => { field_type(k, expr_type(k, b, depth + 1), s, n) }
    Expr::Index(b, _i) => { elem_type(k, expr_type(k, b, depth + 1)) }
    Expr::Deref(b) => {
      t := expr_type(k, b, depth + 1)
      if t.n == 0 { return none }
      h := base_type_name(src, t.s, t.n)
      if str_at((src + h.s), h.n) != "ptr" { return none }
      p := lower_layout::typearg_at(src, h.s, h.n, 0)
      CSpan(s = p.s, n = p.n)
    }
    Expr::Num | Expr::BoolLit | Expr::StrLit | Expr::FloatLit | Expr::Match | Expr::AddrOf | Expr::ArrayLit
      | Expr::Try | Expr::Slice | Expr::CompField | Expr::Lambda | Expr::FnRef | Expr::Loop => { none }
  }
}
## The type a call gives: the one a conversion names, or the declared result of a function that is not generic.
call_type := fn(k : HideTypes, s : usize, n : usize) -> CSpan {
  src := k.w.src
  nm := str_at((src + s), n)
  if lower_layout::scalar_name_is_int_conv(nm) or nm == "f64" or nm == "f32" or nm == "char" or nm == "bool" { return CSpan(s = s, n = n) }
  if lower_layout::brand_underlying(k.decls, src, s, n).n != 0 { return CSpan(s = s, n = n) }
  c := resolve_callee_idx(k.decls, src, s, n, k.ms, k.ml)
  if c < 0 { return CSpan(s = 0, n = 0) }
  d := deref(lower_ctx::decl_get(k.decls, usize(c)))
  if d.is_generic { return CSpan(s = 0, n = 0) }
  CSpan(s = d.ret_ts, n = d.ret_tl)
}
## The declared type of the field `[s, s+n)` of the struct `t`.
field_type := fn(k : HideTypes, t : CSpan, s : usize, n : usize) -> CSpan {
  src := k.w.src
  if t.n == 0 { return t }
  p := lower_layout::type_behind_ptrs(src, t.s, t.n)
  h := base_type_name(src, p.s, p.n)
  i := struct_decl_of(k.decls, src, h.s, h.n)
  if i < 0 { return CSpan(s = 0, n = 0) }
  d := deref(lower_ctx::decl_get(k.decls, usize(i)))
  mut f := d.fields_head
  loop {
    match f {
      Some(fq) => {
        fd := deref(ast::fld_p(fq))
        if lower_ctx::streq(src, fd.ns, fd.nl, s, n) { return CSpan(s = fd.ts, n = fd.tl) }
        f = fd.next
      }
      None => { break }
    }
  }
  CSpan(s = 0, n = 0)
}
## The element type of the array or slice type `t`.
elem_type := fn(k : HideTypes, t : CSpan) -> CSpan {
  src := k.w.src
  if t.n == 0 { return t }
  if str_at((src + t.s), 1) == "[" {
    e := lower_layout::targ_arr_elem(src, t.s, t.n)
    return CSpan(s = e.s, n = e.n)
  }
  h := base_type_name(src, t.s, t.n)
  if str_at((src + h.s), h.n) != "Slice" { return CSpan(s = 0, n = 0) }
  p := lower_layout::typearg_at(src, h.s, h.n, 0)
  CSpan(s = p.s, n = p.n)
}
## The index of the function whose statement list is `body`.
fn_of_body := fn(decls : ptr(rt::Vec), body : Option(ptr(mut Stmt))) -> Option(usize) {
  for i in 0..rt::vec_len(deref(decls)) {
    d := deref(lower_ctx::decl_get(decls, i))
    if ast::stmt_any(body) and stmt_same(d.body_stmts, body) { return Option(usize).Some(i) }
  }
  Option(usize).None
}
## The offset the text of the function `d` ends before: the nearest declaration name after its own.
fn_text_end := fn(decls : ptr(rt::Vec), d : Decl) -> usize {
  mut end := ast::src_extent()
  for i in 0..rt::vec_len(deref(decls)) {
    x := deref(lower_ctx::decl_get(decls, i))
    if x.name_len != 0 and x.name_start > d.name_start and x.name_start < end { end = x.name_start }
  }
  end
}
params_type := fn(src : ptr(u8), head : Option(ptr(mut Param)), ns : usize, nl : usize) -> CSpan {
  mut p := head
  loop {
    match p {
      Some(pq) => {
        pm := deref(param_p(pq))
        if lower_ctx::streq(src, pm.ns, pm.nl, ns, nl) { return CSpan(s = pm.ts, n = pm.tl) }
        p = pm.next
      }
      None => { break }
    }
  }
  CSpan(s = 0, n = 0)
}
same_bind := fn(x : UfcsBind, y : UfcsBind) -> bool {
  match x {
    UfcsBind::Outer => { is_outer(y) }
    ## wildcard-ok: asks whether `y` is of the kind `x` is
    UfcsBind::Typed(xs, _xn) => { match y { UfcsBind::Typed(ys, _yn) => { xs == ys }; _ => { false } } }
    ## wildcard-ok: asks whether `y` is of the kind `x` is
    UfcsBind::Init(xv) => { match y { UfcsBind::Init(yv) => { xv == yv }; _ => { false } } }
    ## wildcard-ok: the bindings this walk cannot tell apart count as one, so that a read is never missed
    _ => { not is_outer(y) and not is_spelled(y) }
  }
}
## wildcard-ok: asks for one kind
is_outer := fn(b : UfcsBind) -> bool { match b { UfcsBind::Outer => { true }; _ => { false } } }
is_spelled := fn(b : UfcsBind) -> bool {
  match b {
    UfcsBind::Typed(_s, _n) => { true }
    UfcsBind::Init(_v) => { true }
    ## wildcard-ok: asks for two kinds
    _ => { false }
  }
}
