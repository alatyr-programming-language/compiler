pub H := struct { b : u64, c : u64 }
pub first := fn(h : ptr(H)) -> u64 { deref(h).b * 10 + deref(h).c }
