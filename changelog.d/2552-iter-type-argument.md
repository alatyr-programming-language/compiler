- **`v.iter()` reads the right elements** on x86_64 when `v` is a `ptr(Vec(T))`, and over a `Vec(char)`: the
  type argument left out is the one the receiver's type gives, not the receiver's name (Types §4.5,
  Functions §2.4, #2552).
