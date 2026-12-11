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
same idea). On macOS the plugin serves the MLX Q8 build (~800 MB) with `mlx_lm.server`; on
Linux and Windows it serves the Q8_0 GGUF from
[zellison2000/Qwen3.5-0.8B-SHGuard-GGUF](https://huggingface.co/zellison2000/Qwen3.5-0.8B-SHGuard-GGUF)
(same scores on the check below) with llama.cpp's `llama-server`.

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

## Install

1. Install a server once:
   - **macOS (Apple Silicon):** `uv tool install mlx-lm`
   - **Linux / Windows:** [llama.cpp](https://github.com/ggml-org/llama.cpp) with `llama-server`
     on `PATH` (a release build, `brew install llama.cpp`, or your distro's package)
2. In `~/.config/maki/init.lua` (`%APPDATA%\maki\init.lua` on Windows; see `examples/init.lua`):

```lua
maki.setup({
  always_yolo = false, -- YOLO skips this plugin
  net = { allowed_private_hosts = { "127.0.0.1" } },
})

maki.pack.add({ "https://github.com/ZacharyEllison/maki-smart-permissions" })
```

3. Start maki. It shows the install prompt, then a permission prompt for what
   `plugin.toml` asks: `run` (wrap the bash prompt, start the scorer),
   `session_read` and `session_write` (wrap the prompt) and `net`, limited to
   `127.0.0.1:47318`.

That's it. On load, if nothing answers on port 47318, the plugin starts the scorer
detached (it keeps running after maki exits and is shared by every session):

| OS | Server | Model | Started by |
|---|---|---|---|
| macOS with `mlx_lm.server` | MLX | `~/models/mlx/Qwen3.5-0.8B-SHGuard-MLX-Q8` if it exists, else `cwrn/Qwen3.5-0.8B-SHGuard-MLX-Q8` | bash |
| Linux, macOS without MLX | `llama-server -hf` | `zellison2000/Qwen3.5-0.8B-SHGuard-GGUF:Q8_0` | bash |
| Windows with Git Bash | `llama-server -hf` | same GGUF | Git Bash |
| Windows without bash | `llama-server -hf` | same GGUF | `cmd /c start` (untested) |

The **first start downloads ~800 MB** into the MLX or llama.cpp cache. Bash calls ask
as usual until the model has loaded. Server output goes to
`$TMPDIR/smart-permissions.log` (not on the `cmd` path); decisions go to `maki.log` as
`smart-permissions score …`.

Port 47318 sits off the usual dev-server ports and below macOS's ephemeral range
(49152+).

### Options

Declare the package with `load = false` and call `setup` yourself:

```lua
maki.pack.add({ "https://github.com/ZacharyEllison/maki-smart-permissions" }, {
  load = function()
    require("smart_permissions").setup({
      allow_at_or_below = 0.1,  -- stricter
      autostart = false,        -- run the scorer yourself (e.g. launchd, below)
      backend = "llama",        -- "auto" (default), "mlx" or "llama"
      llama_server = "/opt/llama.cpp/llama-server", -- if it is not on PATH
      model_dir = "$HOME/models/mlx/Qwen3.5-0.8B-SHGuard-MLX-Q8",
    })
  end,
})
```

A different `port` also needs a matching `net_hosts` entry, so fork the package
or install it by hand and edit `plugin.toml`.

Any OpenAI-compatible server on that port works. The request sends
`chat_template_kwargs.enable_thinking = false`; without it the score lands in the
reasoning field and the plugin falls back to prompting.

### Run the scorer with launchd instead

With `autostart = false`, replace `YOU` in `examples/com.maki.smart-permissions.plist`, then:

```bash
cp examples/com.maki.smart-permissions.plist ~/Library/LaunchAgents/
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.maki.smart-permissions.plist
```

## Notes

- YOLO mode skips this plugin: with no permission prompt, there is nothing for it to answer.
- A call another plugin escalated with `ask` never reaches the slot.
- To stop the auto-started scorer: `pkill -f 'mlx_lm.server.*47318'` or `pkill -f 'llama-server -hf zellison2000'`.
- Tested with maki 0.7.4 on macOS (MLX and llama-server paths). Not yet run on Linux or Windows.
- On Windows, `bash` on PATH may be WSL's `bash.exe` rather than Git Bash; then the scorer starts inside WSL. Put Git Bash first on PATH, or start `llama-server` yourself with `autostart = false`.

## License

MIT
