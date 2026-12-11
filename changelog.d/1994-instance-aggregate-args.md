- On x86_64, a generic call whose result is a later type parameter at a multi-word struct or enum
  (`pick(u64, S2, 1, s)` for `pick := fn(A : type, B : type, a : A, b : B) -> B`) now delivers the whole
  value when the instance and its caller are built by the shared IR: before, only the first word came
  back (#1585). A caller the IR does not build yet still reads the first word only. PATCH.
