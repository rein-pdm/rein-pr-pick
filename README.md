# pr-pick

A [Rein](https://github.com/tupe12334/rein) program. It picks the next open pull request to work on, of the owners and repositories you name.

It returns the pick: the link of the pull request, the pass number, whether it is a retry, and whether none is left.

## Install

```sh
rein install -g github:rein-pdm/rein-pr-pick#v0.1.4
```

It needs the peer program `pr-handling`: the picker reads its `pr-state.sh`.

It also needs two Rust tools on `PATH`, which the program calls:

```sh
cargo install --git https://github.com/rein-pdm/pr-pick-rs --locked
# mark-pr-as-locally-selected-for-work 0.1.0, at commit fdb16844c93d30befd02a89a7f574d34c84c3baa
# pick.sh passes --run to this tool. This README does not check that the pinned rev accepts it: check that before you change the rev.
cargo install --git https://github.com/rein-pdm/mark-pr-as-locally-selected-for-work --rev fdb16844c93d30befd02a89a7f574d34c84c3baa --locked
```

`pr-pick-rs` needs `gh` and `bash`.

## Use

Import the entry as `main` and await it with a typed result:

```text
import { main as prPick } from "pr-pick";

/** The next pull request to work on. */
const pick: Pick = await prPick(targets=targets, run=run);
```

`targets` is a space-separated list of owners (`tupe12334`) and repositories (`owner/repo`).

`run` is the id of the calling run. The caller passes it in; the program does not create it.

## Pick order

1. A pull request that `pr-handling` reports as ready to merge, and that was reviewed and is still open.
2. A new pull request, one that no pass has handled yet.
3. A reviewed pull request that changed since its last pass.
4. A stuck pull request, picked once as a retry.
5. A reviewed pull request that did not change.

A stacked pull request sorts after its parent. A pull request that waits on an open parent is skipped until the parent is gone.

## State

The scripts keep one state file per UTC day in `~/.config/rein/project-cleanup/`, the folder that `rein-project-cleanup` uses. Set `REIN_PROJECT_CLEANUP_STATE` to use another folder. A run that picks and records through this program shares that state with `rein-project-cleanup`.

Its scripts:

- `scripts/pick.sh <input-file>` prints one JSON object: `ok`, `pick`, `command`, `error_text` and `run_code`. The input file holds the run id and the targets, one per line.
- `scripts/record.sh <url> <outcome>` records a pull request as handled today.
- `scripts/check-pr.sh <url> <pass>` records the outcome of a pass from the pull request's real state.

## License

[PolyForm Shield 1.0.0](LICENSE).
