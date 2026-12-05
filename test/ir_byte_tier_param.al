## #2000: a BYTE-tier struct (`lower_layout::layout_kind` = byte: a direct `[u8; N]` field, as `S`, or
## scalar fields only with one narrower than a word, as `K`) passed BY VALUE. The x86_64 caller passes
## the address of its §6.1 image (Types §6.1); the shared IR receives it by copying that image into a
## local of the struct's size, so x86_64 selects `get` and `gk` from the IR. The twins decline them
## (`ir::fn_byte_param`): their legacy callers do not always pass that image (#2018). The callers here
## stay legacy (a BYTE-tier argument is not passed by the builder yet): a local (`main`) and a parameter
## passed on (`fwd`), each image read at the §6.1 offsets. The call after `s.y = 9` reads the caller's
## new value.
S := struct { x : u8, buf : [u8; 3], y : u32, z : i16, w : i8 }
K := struct { kind : u8, start : usize, len : u32 }
get := fn(v : S) -> u64 {
  if v.x != 1 or v.buf[0] != 2 or v.buf[1] != 3 or v.buf[2] != 4 { return 1 }
  if v.z != -300 or v.w != -7 { return 2 }
  if v.y == 4000000000 { return 0 }
  if v.y == 9 { return 10 }
  3
}
gk := fn(k : K, d : u64) -> u64 {
  if k.kind != 200 or k.start != 123456789012 or k.len != 3000000000 { return 4 }
  d
}
fwd := fn(v : S) -> u64 { get(v) }
main := fn() -> u64 {
  mut s := S(x = 1, buf = [2, 3, 4], y = 4000000000, z = -300, w = -7)
  r := get(s)
  if r != 0 { return r }
  if fwd(s) != 0 { return 6 }
  s.y = 9
  if get(s) != 10 { return 8 }
  k := K(kind = 200, start = 123456789012, len = 3000000000)
  gk(k, 42)
}
## expect: run 42
