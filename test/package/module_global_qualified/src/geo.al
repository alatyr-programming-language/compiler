## `pub` — visible above `geo`, so a non-descendant may name these through the path (Modules §3).
pub mut G : u64 = 0
pub mut TAB : [u64; 4] = [1, 2, 3, 4]
pub mut MSG : str = "hi!"
pub LIMIT : u64 = 5
pub VALUES : [u64; 4] = [0, 15, 2, 3]
## expect: reject
