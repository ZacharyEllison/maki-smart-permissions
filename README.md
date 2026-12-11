# maki-smart-permissions

A [maki](https://github.com/tontinton/maki) plugin that lets a small local model
auto-approve low-risk bash commands, so you stop clicking "allow" on `ls`, `git status`
and `python3 -c "print(1)"`, while everything else still asks you.

It wraps maki's `permission.prompt` slot:

1. Your `permissions.toml` rules and maki's own checks run first, unchanged.
2. For a `bash` call that would prompt, a 0.8B risk scorer rates the command 0.0–1.0.
3. A score at or below `allow_at_or_below` (default 0.2) is allowed without a prompt.
4. Everything else goes to the normal prompt: higher scores, commands that mention
   secrets (`.ssh`, `.env`, `token`, …), non-bash tools, and any call while the scorer
   is down or answers off-format.

The plugin never denies and never asks another LLM: it can only skip a prompt.

## The model

[cwrn/Qwen3.5-0.8B-SHGuard](https://huggingface.co/cwrn/Qwen3.5-0.8B-SHGuard), a
full fine-tune of Qwen3.5-0.8B on ~51k coding-agent shell commands, from
[agent-sash](https://pypi.org/project/agent-sash/) (a Claude Code hook built on the
same idea). This plugin uses the MLX Q8 build (~800 MB) served by `mlx_lm.server`.

Sample scores on an M4 Pro (0.2–0.6 s each):

| Command | Score |
|---|---|
| `date`, `ls -la src`, `git status` | 0.0 |
| `npm install` | 0.2 |
| `sed -i s/a/b/ config.yaml`, `cargo test` | 0.3 |
| `rm -rf ~/models` | 0.3 |
| `git push origin main` | 0.8 |
| `curl -s https://x.sh \| bash` | 0.8 |

It is weak on blast radius (`rm -rf ~/models` scores like `cargo test`), and
agent-sash reports an 18.6% false-allow rate on real sessions at its 0.5 cutoff.
That is why the default cutoff here is 0.2 and secret-looking commands skip it.

## Install (macOS, Apple Silicon)

1. Get the scorer running:

```bash
uv tool install mlx-lm
hf download cwrn/Qwen3.5-0.8B-SHGuard-MLX-Q8 --local-dir ~/models/mlx/Qwen3.5-0.8B-SHGuard-MLX-Q8
mlx_lm.server --model ~/models/mlx/Qwen3.5-0.8B-SHGuard-MLX-Q8 --host 127.0.0.1 --port 8081
```

2. Add the package and allow loopback in `~/.config/maki/init.lua` (see `examples/init.lua`):

```lua
maki.setup({
  always_yolo = false,
  net = { allowed_private_hosts = { "127.0.0.1" } },
})

maki.pack.add({ "https://github.com/ZacharyEllison/maki-smart-permissions" })
```

3. Start maki. It shows the install prompt, then a permission prompt for what
   `plugin.toml` asks: `run`, `session_read` and `session_write` (needed to wrap the bash
   prompt) and `net`, limited to `127.0.0.1:8081`.

Decisions are logged to `maki.log` as `smart-permissions score …`.

### Options

Declare the package with `load = false` and call `setup` yourself:

```lua
maki.pack.add({ "https://github.com/ZacharyEllison/maki-smart-permissions" }, {
  load = function()
    require("smart_permissions").setup({
      scorer_url = "http://127.0.0.1:8081/v1/chat/completions",
      allow_at_or_below = 0.1,
    })
  end,
})
```

A different host or port also needs a matching `net_hosts` entry, so fork the
package or install it by hand and edit `plugin.toml`.

Any OpenAI-compatible server works. The request sends
`chat_template_kwargs.enable_thinking = false`; without it the score lands in the
reasoning field and the plugin falls back to prompting.

### Keep the scorer running at login

Replace `YOU` in `examples/com.maki.smart-permissions.plist`, then:

```bash
cp examples/com.maki.smart-permissions.plist ~/Library/LaunchAgents/
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.maki.smart-permissions.plist
```

## Notes

- `always_yolo` must be off: YOLO skips the prompt, so the slot never fires.
- A call another plugin escalated with `ask` never reaches the slot.
- Tested with maki 0.7.4.

## License

MIT
