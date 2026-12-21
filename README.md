# claude-statusline

A fast status line for [Claude Code](https://claude.com/claude-code): directory,
branch, model, context window and rate limits. One bash file, only needs `jq`,
renders in about 12 ms.

![Status line in a real session](docs/preview.png)

## States

Nothing is coloured until it needs attention.

**Calm.** 120K of a 1M context window used, five-hour limit at 22%, resetting
in 2h34m.

![Calm](docs/states/calm.png)

**Context filling up.** Amber from 25%, and the jar icon fills in.

![Context at 340K of 1M, in amber](docs/states/context-warning.png)

**Context critical.** Red from 50%.

![Context at 620K of 1M, in red](docs/states/context-critical.png)

**Five-hour limit running out.** The pie fills as the limit is used up: amber
from 50%, red from 80%.

![Five-hour limit at 87%, in red](docs/states/limit-high.png)

**Weekly limit.** Hidden until 90%, then shown with time until it resets.

![Weekly limit at 93%, resetting in 2 days 6 hours](docs/states/weekly.png)

**Limits not known yet.** A new session has no rate-limit data until its first
response. If an earlier session left one that is still valid, it is shown in
grey; otherwise `--%`.

![Five-hour limit shown as --%](docs/states/limits-unknown.png)

## Install

```sh
git clone https://github.com/fuadnafiz98/claude-statusline
cd claude-statusline
./install.sh
```

The installer symlinks `statusline.sh` into `~/.claude/`, points
`settings.json` at it, sets auto-compact at 500K tokens, and backs up anything
it replaces. To set it up by hand, add this to `~/.claude/settings.json`:

```json
{
  "statusLine": {
    "type": "command",
    "command": "bash /path/to/claude-statusline/statusline.sh"
  }
}
```

Requires bash 4+ (`brew install bash` on macOS), `jq`, and a
[Nerd Font](https://www.nerdfonts.com).

## What each part means

| Part | Shows |
| --- | --- |
| Directory | Name of the session's working directory |
| Branch | Current git branch; a dot after it means uncommitted changes |
| Model | Model and effort level |
| Context | Tokens in the context window / window size |
| Five-hour limit | Share of the five-hour rate limit used, and time until it resets |
| Weekly limit | Share of the weekly limit used, and time until it resets (only from 90%) |

## Configuration

| Variable | Effect |
| --- | --- |
| `CC_STATUSLINE_ICONS=0` | Text labels instead of Nerd Font icons |
| `CC_STATUSLINE_CTX=pct` | Context as a percentage instead of tokens |
| `CC_STATUSLINE_WEEK_AT` | Weekly limit appears from this percentage (default `90`) |
| `CC_STATUSLINE_WEEK_ICON` | Replace the weekly limit icon |

Colours and thresholds are named at the top of `statusline.sh`.

## Why it is fast

Claude Code cancels a status line script that is still running when the next
update arrives, so a slow script often never paints at all. This one makes a
single `jq` call, reads the branch straight from `.git/HEAD`, and caches the
uncommitted-changes check for a few seconds.

## License

MIT
