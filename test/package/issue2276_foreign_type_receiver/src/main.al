f := fn(h : geo::H) -> u64 { h.first() }
g := fn(h : body::H) -> u64 { h.second() }
main := fn() -> u64 { f(geo::H(b = 2, c = 1)) + g(body::H(c = 1, b = 2)) }
