- **A closure keeps the value a captured variable had where the closure was built** (Memory §6.1, §6.4, #2598).
  A captured variable was read, by its name, at each call: a later assignment changed it, and an inner scope or
  the function the closure was handed to could put another variable in its place. A call of a capturing closure
  inside a `match` arm, a struct, enum or array literal, a value `loop`, a `bitcast` or the index of an
  assigned element passed no captures at all. A lambda that read an outer variable only inside a `loop`, `if` or
  `match` used as a value did not capture it. All of these gave a wrong value with no diagnostic.
- **A closure's name follows its scope** (Declarations §6.1, #2598). A `match` payload, a `for` variable or a local
  of another block with the closure's name is no longer taken for the closure and refused as "used as a VALUE".
  That refusal now shows the line of the use. Where such a variable is read and a further declaration of the same
  name may have taken its slot (#432), the program is refused at that declaration, on every target; this includes
  some programs main answers right. The same holds for a variable of the closure's body that has the name of a
  captured one.
- **A name inside a type argument is no capture, at any depth** (Memory §6.1, #2570, #2598), also where a named
  call writes it (`pick(T = u64, a = 2)`). A closure with `size(Slice(u8))` or `f([u64; 3], a)` in it was refused
  with "unbound name", or gave a wrong value.
- **Capturing a variable that has no value yet is refused where the closure is built** ("unbound name", Types
  §9.4, #2598), even when it is assigned before the first call: the capture reads it there.
- **A captured variable has a place of its own where another variable of the function takes its name** (#432, #2598).
  A variable's place is found by its name, so `s := S(...)`, captured, then `s : u64 = 3` in an inner block and `f(s)`
  gave a wrong value or trapped. A captured variable of a certain type that another one hides is now told apart from it.
  Four kinds are not, and there a further declaration of another layout is still refused where it is
  read ("declared again with another layout", or "may have another layout" where it cannot be told): a variable
  that gives an array type its length or that `dyn_over` puts in an environment, one a lambda with a call by that
  name reads, and one that an inner variable of the same struct, `str` or float type hides too. Some programs the
  wasm target answered right are refused for the last one: rename the inner variable.
- **A captured float is a float where its declaration shows it** (#2598): a literal, arithmetic, an item, a field, a
  value `if`, `match` or `loop` of such, `deref`, `?`, a conversion and a call, also a generic one. It was read as an
  integer. A float that comes from a `match` payload, a tuple, a field of a generic struct or a method call is still
  read as an integer, unless its type is written.
- **A variable captured for a named call has a type, or is refused** (#2598). Such a capture was once an unbound
  name. Where the declaration shows no type (`c := match o { Option::Some(v) => v; ... }`), or only a type parameter of
  the function, the program is refused at the capture: write the type. So is one captured for a named call of an
  overload set that has a generic member.
- **A captured parameter keeps its type** (#2598): an `f64` one, or an alias of it, was read as an integer, and an
  integer one was not passed on aarch64 and riscv64.
- **A captured variable that another one of its name hides keeps the type its own declaration shows** (#2598), where
  that type and its layout are certain: a number, `bool`, `char`, float, `str`, struct, enum, a slice of words, `str` or
  `u8`, and a local array or tuple whose elements are all of a whole word or `bool` and that the closure reads by its
  parts. A captured number has the type the program gives it, not the one the closure returns: in a closure that
  returns `u64`, `c := -3` is below zero.
- **Any other capture is passed as before, not copied** (#2598): an array or a tuple with narrower or wider elements,
  one that is a parameter or a copy of another variable, one read as a whole, and a variable whose type its
  declaration does not show. It has the type another variable of its name lends it, and is refused where it was. If it
  is written again behind the closure, the program is refused ("capturing a non-scalar local"). A by-value
  argument is no write, and neither is a call before the closure whose function keeps no address of the variable.
- **A closure that mixes a captured `i64` with a `u64` is refused** ("implicit signed/unsigned conversion", #2598), as
  the same mix is outside a closure: a captured parameter, and a hidden variable whose value is signed or a number that
  may be below zero, also through another variable (`mut a := 3`, `a = 0 - 5`, `c := a`), and a signed capture returned
  where a `u64` is due.
- **A closure given to a function whose name another module has too** (#2598) is checked and copied for against the
  function the call reaches, no longer against the first one of that name.
- **A closure whose only capture stands in a value `if` with statements can no longer be handed to a function**
  (#2598). The capture was not seen, so the closure passed as a non-capturing one.
