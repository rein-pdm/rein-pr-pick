# pr-pick

A [Rein](https://github.com/tupe12334/rein) program. It picks the next open pull request to work on, of the owners and repositories you name.

It returns the pick: the link of the pull request, the pass number, whether it is a retry, and whether none is left.

## Install

```sh
rein install -g github:tupe12334/rein-pr-pick#v0.1.1
```

It needs the peer program `pr-handling`: the picker reads its `pr-state.sh`.

## Use

Import the entry as `main` and await it with a typed result:

```text
import { main as prPick } from "pr-pick";

/** The next pull request to work on. */
const pick: Pick = await prPick(targets=targets);
```

`targets` is a space-separated list of owners (`tupe12334`) and repositories (`owner/repo`).

## Pick order

1. A pull request that `pr-handling` reports as ready to merge, and that was reviewed and is still open. This holds once per head commit: a pull request picked here that is still open at the same head (its merge was refused, or its gate cannot run) goes to the back, with the reviewed ones that did not change, until its head changes.
2. A new pull request, one that no pass has handled yet.
3. A reviewed pull request that changed since its last pass.
4. A stuck pull request, picked once as a retry.
5. A reviewed pull request that did not change.

A stacked pull request sorts after its parent. A pull request that waits on an open parent is skipped until the parent is gone.

## State

The scripts keep one state file per UTC day in `~/.config/rein/project-cleanup/`, the folder that `rein-project-cleanup` uses. Set `REIN_PROJECT_CLEANUP_STATE` to use another folder. A run that picks and records through this program shares that state with `rein-project-cleanup`.

Its scripts:

- `scripts/next-pr.sh <targets>` prints the pick as JSON.
- `scripts/pick-file.sh <targets>` prints the path of the pick file for those targets.
- `scripts/record.sh <url> <outcome>` records a pull request as handled today.
- `scripts/check-pr.sh <url> <pass>` records the outcome of a pass from the pull request's real state.

## License

[PolyForm Shield 1.0.0](LICENSE).
