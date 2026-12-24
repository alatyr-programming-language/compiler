pub H := struct { c : u64, b : u64 }
pub second := fn(h : ptr(H)) -> u64 { deref(h).b * 10 + deref(h).c }
