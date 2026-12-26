- A `comptime if` over `compiles(…)` or `resolves(…)` is built in the shared IR (Comptime §6.1), when the
  operand's names and argument types are ones the query's evaluator decides (#1992).
