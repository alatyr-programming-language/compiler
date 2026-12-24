- **A name bound by a listed projection and again in the same module is refused** (#1922, Modules §5,
  Declarations §6.2). `(f) := m` beside a declaration of `f`, or beside another projection of `f`, was
  accepted and one binding won silently. The refusal is `duplicate name`, located at the second binding.
  Two functions whose parameter signatures differ stay an overload set. An alias of
  a function counts as that function.
