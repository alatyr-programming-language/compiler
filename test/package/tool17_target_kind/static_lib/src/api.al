pub probe := fn() -> u64 {
  mut x : u64 = 0
  comptime if target.kind == Kind.static_lib { x = 20 } else { x = 200 }
  comptime if target.kind != Kind.object { x = x + 22 } else { x = x + 200 }
  return x
}
## #1992: a library's API function keeps its own symbol though nothing in the package calls it, also when
## its signature holds a view of narrow elements (Modules §6.4).
pub sum8 := fn(xs : Slice(u8)) -> usize { xs.len }
## expect: reject
