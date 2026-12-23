## `geo`'s OWN items. None is `pub`: §3 down-tree privacy is exactly what makes them reachable from
## `geo::child` and `geo::deep::leaf` without exposing them upward.
mut COUNT : u64 = 0
mut TAB : [u64; 4] = [1, 2, 3, 4]
mut MSG : str = "hi!"
LIMIT : u64 = 2
VALUES : [u64; 4] = [0, 1, 2, 3]

mut QCOUNT : u64 = 0
mut QTAB : [u64; 4] = [5, 6, 7, 8]
## expect: reject
