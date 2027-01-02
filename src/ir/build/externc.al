## selfhost::ir::build::externc — which calls of an `@extern` declaration the builder hands the x86_64 selector as
## a `call_c` (#1992).
##
## What a target's C convention carries is its selector's to say (`lower::isel::ccall` on x86_64), so this asks
## only what the instruction needs: a convention the target knows, and types that mean here what they mean where
## the declaration is written. A selector that declines leaves the caller to the legacy emitter, which is there
## on x86_64. `aarch64-ir` has none, so its own rule is stricter (`ib_callc_sig_ok`).
##
## A child of `ir::build` (Modules §3): it reaches the `ib_*` helpers by bare name.
(Decl, Param) := ast
param_p := ast::param_p

## Whether the program is being emitted by the x86_64 selector (`lower::isel`'s `x86_isel_plan`).
mut XC_SYSV : bool = false
pub xc_set_sysv := fn(on : bool) { XC_SYSV = on }
pub xc_sysv := fn() -> bool { XC_SYSV }

## Whether the call of the `@extern` declaration `d` is built for x86_64: C's convention (Functions §6.2, by
## `@abi(c)` or, without an `@abi`, by the target's default), and a signature that resolves alike from here. A
## `...` rest is no type, and has a meaning only under `@abi(c)` (Functions §7.3).
pub xc_on := fn(bp : ptr(mut IbB), in out a : rt::Arena, d : Decl) -> bool {
  if not XC_SYSV or d.is_generic { return false }
  src := ib_b_src(bp)
  decls := ib_b_decls(bp)
  c : bool = lower::abi_c::callee_is_abi_c(src, d.name_start, d.name_len)
  abi : Option(usize) = ib_value_attr(src, d.name_start, d.name_len, "abi")
  match abi {
    Some(q) => { if not c or ib_named_values(decls, src, "c").hits != 0 { return false } }
    None => {}
  }
  if not c and lower_attrs::decl_is_variadic(d, src, a) { return false }
  if not lower_layout::type_span_resolves_alike(decls, src, d.ret_ts, d.ret_tl, d.mod_start, d.mod_len, 4) { return false }
  mut pp := d.params_head
  loop {
    match pp {
      Some(pq) => {
        pm := deref(param_p(pq))
        rest := lower_attrs::type_is_variadic_rest(src, pm.ts, pm.tl)
        if not rest and not lower_layout::type_span_resolves_alike(decls, src, pm.ts, pm.tl, d.mod_start, d.mod_len, 4) { return false }
        pp = pm.next
      }
      None => { break }
    }
  }
  true
}
