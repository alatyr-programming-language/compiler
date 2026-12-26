## Issue #642 — a name that only CONTAINS a trigger word pulls no prelude. The body asks for a base name
## that has no trigger of its own, so the refusal shows the prelude stayed out: were one of the bindings
## below taken for a trigger, this file would build.
minimum := 3
admin := 4
maxlen := 5
climax := 6
clamped := 7
asserted := 8
mut W : [u64; 3] = [3, 1, 2]
main := fn() -> u64 {
  sort(u64, W[0..3])
  W[2] + 39
}
## expect: reject "unbound name at line 12 in issue642_prefix_no_prelude"
