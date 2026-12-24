- **A literal inside a variant pattern is now tested** (#2051, Grammar §3.5, Control Flow §5.2, §5.4).
  `Some(1) => …` took every `Some`; it now takes only a payload equal to `1`. Integer, `char`, `bool`
  and string literals work, and so do ranges and OR-patterns. An arm that an earlier arm of its variant
  makes dead is refused (§5.3). Refused for now, each at its place: payload values no arm is seen to take,
  an aggregate value (`str`, struct) that the function uses instead of returning, a literal in a variant of
  several components when one is not a scalar (`Q(1, "ab")`), arms of one variant that name a payload
  component differently, and a shared arm body that holds a lambda.
