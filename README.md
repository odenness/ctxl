# ctxl

A context-window meter for the [Claude Code status line](https://code.claude.com/docs/en/statusline).

```
ctx [████░░░░░░] 42% 84k/200k                   £0.95  ◔ 32% ↻2h14m
```

**Context window (left).** The bar shows the latest prompt as a share of the full window,
including cache reads and writes. For example, 360k tokens on a 1M window shows `36% 360k/1M`.
The bar turns yellow at 60% and red with `⚠` at 80%. Claude Code can
[auto-compact earlier](https://code.claude.com/docs/en/statusline#context-window-fields).
At startup and after automatic or manual compaction, `ctx: --` means CTXL is waiting for fresh
usage data. The next response updates the bar automatically.

**5-hour session usage (right).** The circle fills ○ ◔ ◑ ◕ ● as you use
your claude.ai session limit, with the time until it resets. Cyan, then yellow from 60%, red from 80%.
Only shown on Pro / Max / Ultra plans, after the first response (Claude Code doesn't send the data otherwise).

**Session cost in £ (optional).** Turn it on or off with `ctxl cost`. It's Claude Code's estimate
at API list prices (`cost.total_cost_usd`), converted at the day's ECB rate. That rate is cached and
refreshed in the background once a day. On a Pro/Max plan this isn't what you pay, but it's a useful
measure of how heavy a session is. It resets when `/clear` starts a new session.

```
ctxl cost          # toggle (or: ctxl cost on / ctxl cost off)
ctxl rate          # fetch today's USD→GBP rate now
ctxl rate 0.78     # or pin your own
ctxl status
```

## Install

Requires `jq` (and `curl` for the £ rate).

```sh
cp statusline.sh ~/.claude/statusline.sh && chmod +x ~/.claude/statusline.sh
ln -sf "$PWD/ctxl" ~/.local/bin/ctxl     # any directory on your PATH
```

Then in `~/.claude/settings.json`:

```json
"statusLine": {
  "type": "command",
  "command": "~/.claude/statusline.sh",
  "refreshInterval": 5
}
```

To update an existing installation, repeat the `cp` and `chmod` command above.

## If a 1M session shows 200k

Some Claude Code versions [report 200k in a 1M session](https://github.com/anthropics/claude-code/issues/73399).
CTXL recognises a 1M model label or a prompt over 200k and remembers a 1M window for the same
session and model across compactions. It saves only the model identifier in
`~/.claude/ctxl/window-<session_id>`. Setting `CLAUDE_CODE_DISABLE_1M_CONTEXT=1` disables this correction.

If Claude Code reports 200k with no other clues, you can pin the display to 1M by setting
`statusLine.command` to `"CTXL_WINDOW_SIZE=1000000 ~/.claude/statusline.sh"`.
This affects every session using that command. It leaves Claude Code's actual limits unchanged.

## Why not just `/context`?

`/context` gives a detailed breakdown on demand. This keeps the number in view all the time, so you
can compact or start fresh before quality drops, without having to remember to check.

## License & support

[MIT](LICENSE) — free to use, copy, modify and redistribute.

This is a personal tool shared as-is. **It isn't supported:** I don't take feature requests, bug
reports or pull requests, and it may change or stop working whenever Claude Code changes its status
line data. If you want it to work differently, fork it and make it yours.
