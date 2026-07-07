# claude-top

A small visual tracker for all the Claude Code sessions running on your Mac.

Three views over the same data:

- **`claude-top`** — terminal TUI: one row per live agent + two sparklines (5h, 7d).
- **`claude-top-bar`** — macOS menu bar app: `● N` (or `○ N`) icon, dropdown with headline numbers, sparklines, and per-session detail.
- **`claude-usage-scan`** — background scanner: reads only new bytes from every session transcript under `~/.claude/projects/`, maintains a bucketed token cache, and fires a macOS notification on a velocity spike.

All three read the local files Claude Code writes under `~/.claude/`. No API, no network, no accounts.

## Install

```sh
git clone https://github.com/peterbartsch/claude-top.git
cd claude-top
./install.sh
```

The installer:

1. Symlinks `bin/claude-top` and `bin/claude-usage-scan` into `~/.local/bin/`.
2. Compiles `src/claude-top-bar.swift` with `swiftc` and drops the binary next to them.
3. Materializes the two LaunchAgent plists from the templates in `launchagents/` (substituting `$USER` and `$HOME`), writes them into `~/Library/LaunchAgents/`, and bootstraps them.

Requires Node.js and Xcode Command Line Tools (`xcode-select --install`).

## What each shows

### Menu bar dropdown

- `Now  X/min` — average tokens/min over the last 4 completed minutes. Turns orange with a ⚠︎ marker when the 5-minute rate is ≥ 1.8× the preceding hour's rate (velocity spike).
- `5h   X% or X tok` — total in the last 5 hours. If you've set a quota in `~/.claude/claude-top-quota.json`, it's shown as a percentage of the limit.
- `Week X% or X tok` — total in the last 7 days, similarly.
- Sparkline `5h` — one bar per 1-minute bucket, downsampled to 24 chars.
- Sparkline `7d` — one bar per 1-hour bucket, downsampled to 24 chars.
- One block per live agent, colored by recent burn (last 5 minutes):
  - orange ≥ 30k tok/min
  - yellow ≥ 5k tok/min
  - label ≥ 500 tok/min
  - green > 0
  - grey silent

Click an agent row to open its `cwd` in Finder.

### Terminal `claude-top`

Same headline sparklines and same session table, updated every 1 second. Runs until you Ctrl-C.

## Optional quota config

Copy the example and edit:

```sh
cp examples/claude-top-quota.example.json ~/.claude/claude-top-quota.json
```

Then set `fiveHourLimit` and `weekLimit` to your plan's token limits. When either is set, the corresponding headline becomes `X%` colored by threshold (green < 50, neutral 50–75, yellow 75–90, orange ≥ 90).

## Velocity alert

`claude-usage-scan` runs every 30 seconds via LaunchAgent. On each run it computes:

- **current rate** — sum of the last 4 completed minutes ÷ 4 (tokens/min)
- **baseline rate** — sum of the preceding 54 minutes ÷ 54

If `current ≥ 1.8 × baseline` **and** `baseline ≥ 5000 tok/min` (so it doesn't fire on a trivial jump from near-zero), a macOS notification fires once. It won't re-arm until the ratio dips below 1.2× — so you get one ping on the rising edge, not a stream while the burn is sustained.

## Metric

Token count = `input_tokens + output_tokens + cache_creation_input_tokens` from every `type:assistant` record. `cache_read_input_tokens` is deliberately excluded because it's the cheap-lookup side.

## Uninstall

```sh
./uninstall.sh
```

## License

MIT — see [LICENSE](LICENSE).
