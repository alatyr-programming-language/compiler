- On x86_64 `deref(<pointer expression>)`, such as `deref(v.arena)` or `deref(next(q))`, is a place an
  `in out` argument or an aggregate field can name; `test/ir_deref_expr_place.al` crashed before (#2238;
  Memory §1.6). PATCH.
