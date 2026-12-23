## One candidate: a 16-byte enum (tag + one payload word).
E := enum { Hit(u64), Miss }
## expect: reject
