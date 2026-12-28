## selfhost::ir::atomics — the indivisible memory operations (Concurrency §2, §3; #1992).
##
## `atomic` is ONE access of the memory other threads see: its kind (`AtK`) says which. The address is operand
## `a`, the values stand in the argument pool, and `ty`/`sg` are the type `T` of the location: the access has
## exactly `T`'s width. The result is the value the location held BEFORE the operation, canonical at `T`. A
## compare-and-swap gives that value too; it succeeded exactly when the value equals the expected one, so a
## builder that wants the `bool` of Concurrency §2 compares the two. `fetch_*` wraps and never traps (§2).
##
## The op names no ordering. Every selector gives it `seq_cst`, the strongest, which meets each ordering the
## program may write; the checker has rejected the ones the operation does not take. `fence` is a full barrier.
##
## `volatile::load` and `volatile::store` (§4) are no `atomic`: they are the ordinary `load` and `store`, which
## every selector writes once each, in the order of the program.
## (A child module of `ir`, like `rawins`.)

## What an `atomic` does with the value `o` it finds and its arguments: keep it, `v`, `o + v`, `o - v`, `o & v`,
## `o | v`, `o ^ v`, or `n` when `o == e`. `AtFence` touches no location.
pub AtK := enum { AtLoad, AtStore, AtSwap, AtAdd, AtSub, AtAnd, AtOr, AtXor, AtCas, AtFence, AtNone }

pub at_name := fn(k : AtK) -> str {
  match k {
    AtLoad => { "load" }; AtStore => { "store" }; AtSwap => { "swap" }; AtAdd => { "add" }; AtSub => { "sub" }
    AtAnd => { "and" }; AtOr => { "or" }; AtXor => { "xor" }; AtCas => { "cas" }; AtFence => { "fence" }; AtNone => { "none" }
  }
}
## The number of values in the argument pool.
pub at_nargs := fn(k : AtK) -> usize {
  match k {
    AtStore | AtSwap | AtAdd | AtSub | AtAnd | AtOr | AtXor => { 1 }
    AtCas => { 2 }
    AtLoad | AtFence | AtNone => { 0 }
  }
}
## Whether the kind computes with the value: an integer alone may be there (Concurrency §2).
pub at_is_arith := fn(k : AtK) -> bool {
  match k {
    AtAdd | AtSub | AtAnd | AtOr | AtXor => { true }
    AtLoad | AtStore | AtSwap | AtCas | AtFence | AtNone => { false }
  }
}
pub at_is_fence := fn(k : AtK) -> bool {
  match k {
    AtFence => { true }
    AtLoad | AtStore | AtSwap | AtAdd | AtSub | AtAnd | AtOr | AtXor | AtCas | AtNone => { false }
  }
}
## Whether the operation has a result.
pub at_has_value := fn(k : AtK) -> bool {
  match k {
    AtStore | AtFence | AtNone => { false }
    AtLoad | AtSwap | AtAdd | AtSub | AtAnd | AtOr | AtXor | AtCas => { true }
  }
}
pub op_is_atomic := fn(o : Op) -> bool {
  match o {
    OpAtomic => { true }
    ## wildcard-ok: asks for ONE op among all of `Op`; a new op is no atomic access
    _ => { false }
  }
}
pub i_at := fn(ip : ptr(mut IrInst)) -> AtK { it : IrInst = deref(ip); it.at }

## V8 for `atomic`: the address is a pointer, `T` an integer or a pointer the kind takes, and every value and
## the result have the type and the signedness the op spells.
pub atomic_ok := fn(f : ptr(mut IrFn), ip : ptr(mut IrInst)) -> bool {
  k : AtK = i_at(ip)
  if i_n(ip) != at_nargs(k) or not opndk_is_none(i_bk(ip)) { return false }
  t : Kty = i_ty(ip)
  if at_is_fence(k) { return kty_is_none(t) and no_dst(ip) and opndk_is_none(i_ak(ip)) }
  match k { AtNone => { return false }; AtLoad | AtStore | AtSwap | AtAdd | AtSub | AtAnd | AtOr | AtXor | AtCas | AtFence => {} }
  if not kty_is_int(t) and (not kty_is_ptr(t) or at_is_arith(k)) { return false }
  sg : Sgn = i_sg(ip)
  if kty_is_int(t) == sgn_is_none(sg) { return false }
  if not opndk_is_vreg(i_ak(ip)) or not a_val(f, ip, Kty.KPtr) { return false }
  mut j : usize = 0
  while j < i_n(ip) {
    v := pool_get(f, i_pool(ip) + j)
    vt : Kty = vreg_ty(f, v)
    vs : Sgn = vreg_sg(f, v)
    if not kty_eq(vt, t) or not sgn_eq(vs, sg) { return false }
    j = j + 1
  }
  if not at_has_value(k) { return no_dst(ip) }
  ds : Sgn = dst_sg(f, ip)
  dst_ok(f, ip, t) and sgn_eq(ds, sg)
}
