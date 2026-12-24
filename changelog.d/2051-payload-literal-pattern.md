- **A literal inside a variant pattern is now tested** (#2051, Grammar §3.5, Control Flow §5.2, §5.4).
  `Some(1) => …` took every `Some`; it now takes only a payload equal to `1`. Integer, `char`, `bool`
  and string literals work, and so do ranges and OR-patterns. A `match` whose literals leave payload
  values uncovered is a located refusal. Refused for now, each at its place: arms of one variant that
  name a payload component differently, and a shared arm body that holds a lambda.
