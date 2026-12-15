- A landing's baselines follow (the xbackend line, the IR floors, the x86 legacy ceilings) now rides
  inside the next landing's merge commit in every common path, never as a `chore(gates): baselines
  follow` commit of its own: the queue carries it on a main that moved past the gated object (only the
  lines that still apply there), a solo landing's merge carries the pending follow
  (`ALATYR_LAND_CARRY_FOLLOW`) and records its own for the next merge (`ALATYR_LAND_DEFER_FOLLOW`), and
  a follow of floors and ceilings alone waits for the next merge however long. Each carrying merge
  names the gated object in its `Baselines-follow:` section and is checked by `land.sh`
  (`follow_merge_ok`) and by the queue, which refuse any figure off the quoted gate lines (#2074).
