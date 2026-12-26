- **On x86_64 the parts of a module global that holds structs, enums, arrays or a `str` can be read and written**
  (#1992, Memory §1.6): `G.a.b`, `G.xs[i]`, `TABLE[i].f = v`, `G.name = s`, and the whole of `G.a`. Many of these
  forms were refused. `xs[i].f.g = v` now evaluates the index before the value.
