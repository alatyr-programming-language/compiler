h := lower::a::a_helper

pub run := fn() -> u64 {
  return h()
}
## expect: reject
