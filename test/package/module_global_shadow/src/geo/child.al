## Shadows the ancestor's `G`. The bare name is this module's; the ancestor's needs the path.
mut G : u64 = 41

pub run := fn() -> u64 {
  return G + geo::G
}
## expect: reject
