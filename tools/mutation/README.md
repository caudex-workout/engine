# Mutation harness

`mutations.json` is an explicit, reviewable list of token-checked mutations in
engine decision code. The runner copies `src/` to a temporary directory,
requires exactly one match for the declared expression, checks the clean test root,
then runs that root against the mutant, records the result, and removes the
temporary directory. The working tree is never mutated and uncommitted changes are supported.

```sh
zig build mutation-smoke
zig build mutation-test
zig build mutation-test -- --id dp_success_threshold
```

See the [mutation testing guide](../../docs/development/mutation-testing.md)
for result categories, exit status and scoring. Record equivalent mutants
with a reason in `tests/mutation/equivalents.json`.
