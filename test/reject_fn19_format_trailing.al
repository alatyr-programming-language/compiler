## e2e / issue #1980 — a short call to a variadic callee with an allocator parameter, trailing
## arguments written out.
##
## Functions §5.5 (FN-19), spec 1.15.0: when a callee has one allocator parameter `a` and a trailing
## variadic parameter (§7), and a positional argument reaches `a`'s position, the written reading binds
## `a` and the elided reading gives the variadic one more argument — the call is ambiguous and
## ill-formed, a located Semantic diagnostic naming `a` and the variadic. `alloc::fmt::format` is such a
## callee (`fmt : str, a : ptr(mut Arena), args : ...`); `format("{}", 5)` inside `alloc::with` is the
## shape (the driver splices the ambient at `a`, the §5.5 explicit reading FN-19 also makes ill-formed).
##
## Parent `eb61d8cf` (x86_64, omen): `check` rc 0, then build failed at link (`undefined reference to
## 'alloc__fmt__format'`) rather than at a located refusal.
main := fn() -> u64 {
  match std::os::arena(65536) {
    Result::Ok(m) => {
      mut ar := m.region()
      alloc::with(ar) {
        sb := alloc::fmt::format("{}", 5)
        g := sb.strbuf_free()
      }
      fm := std::os::free(m)
      return 42
    }
    Result::Err(e) => { return 101 }
  }
}
## expect: reject "and the trailing variadic parameter" "at line 18"
