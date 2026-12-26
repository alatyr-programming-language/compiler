- **A module value of a floating-point type is built by the shared IR on x86_64, and holds its value (#1992, #2207).**
  A `mut` global initialized by an integer literal (`mut G : f64 = 3`), a negated literal or a brand constructor
  over a float now holds that value; its cell held a wrong word. An `f32` one is rounded to `f32`.
