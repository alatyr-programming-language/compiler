## #2397 — a type with no member list has no member count: a located refusal, never a silent 0.
main := fn() -> u64 { u64(typeinfo(u32).fields.len) + 42 }
## expect: reject "this type has no member list to count" "at line 2"
