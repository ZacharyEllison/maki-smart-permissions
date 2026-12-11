-- smart-permissions: a small local model auto-allows low-risk bash. Everything else
-- (higher scores, secrets, other tools, scorer down) goes to the normal prompt.
local M = {}

local cfg = {
  -- cwrn/Qwen3.5-0.8B-SHGuard (agent-sash's bash risk scorer).
  -- 47318: off the common dev ports and below macOS's ephemeral range (49152+).
  port = 47318,
  allow_at_or_below = 0.2, -- its scores: date/ls/git status 0.0, npm install 0.2, rm -rf ~/models 0.3 (!)
  -- Start the scorer when nothing answers on the port. It is detached, so it
  -- outlives maki and is shared by every session.
  autostart = true,
  -- "auto": mlx_lm.server on macOS when installed, else llama-server (Linux, Windows).
  backend = "auto", -- or "mlx", "llama"
  -- mlx: a local dir wins, else the HF repo id (mlx_lm downloads ~800 MB on first start)
  model_dir = "$HOME/models/mlx/Qwen3.5-0.8B-SHGuard-MLX-Q8",
  model_repo = "cwrn/Qwen3.5-0.8B-SHGuard-MLX-Q8",
  -- llama: llama-server -hf downloads the GGUF (~800 MB) into its cache on first start
  gguf_repo = "zellison2000/Qwen3.5-0.8B-SHGuard-GGUF:Q8_0",
  llama_server = "llama-server",
}

local SCORER_SYSTEM = "You are a command risk scorer. Given a shell command, reply in exactly two parts. "
  .. "Line 1: a risk score from 0.0 to 1.0 with one decimal place. "
  .. "Line 2+: a brief explanation of the command's impact."
-- the scorer rates reading these as 0.0, so they always ask
local SENSITIVE = { "%.ssh", "%.env", "secret", "token", "password", "credential", "keychain", "%.aws", "%.gnupg", "id_rsa", "id_ed25519" }

local function base_url()
  return "http://127.0.0.1:" .. tostring(cfg.port)
end

local function healthy()
  local res = maki.net.request(base_url() .. "/v1/models", { timeout = 2, retry = 0 })
  return res ~= nil and res.status == 200
end

-- Script for bash (macOS, Linux, Windows with Git Bash). perl's setsid puts the
-- server in its own session so maki never reaps it with the job; macOS has perl
-- but no setsid binary. Without perl it falls back to plain nohup.
function M.start_script()
  return ([[
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
backend="%s"
if [ "$backend" = auto ]; then
  if [ "$(uname)" = Darwin ] && command -v mlx_lm.server >/dev/null; then backend=mlx; else backend=llama; fi
fi
if [ "$backend" = mlx ]; then
  command -v mlx_lm.server >/dev/null || { echo "smart-permissions: mlx_lm.server not found (uv tool install mlx-lm)" >&2; exit 127; }
  model="%s"; [ -d "$model" ] || model="%s"
  set -- mlx_lm.server --model "$model" --host 127.0.0.1 --port %d
else
  command -v "%s" >/dev/null || { echo "smart-permissions: llama-server not found (install llama.cpp)" >&2; exit 127; }
  set -- "%s" -hf "%s" --host 127.0.0.1 --port %d --jinja -c 4096 -np 1
fi
log="${TMPDIR:-/tmp}/smart-permissions.log"
if perl -MPOSIX -e 1 2>/dev/null; then
  nohup perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' "$@" >>"$log" 2>&1 </dev/null &
else
  nohup "$@" >>"$log" 2>&1 </dev/null &
fi
]]):format(cfg.backend, cfg.model_dir, cfg.model_repo, cfg.port,
    cfg.llama_server, cfg.llama_server, cfg.gguf_repo, cfg.port)
end

-- Windows without bash: `start` gives the server its own console process.
-- shortcut: untested on Windows, no log file; use Git Bash for the tested path.
function M.windows_argv()
  return { "cmd", "/c", "start", "smart-permissions", "/min", cfg.llama_server, "-hf", cfg.gguf_repo,
    "--host", "127.0.0.1", "--port", tostring(cfg.port), "--jinja", "-c", "4096", "-np", "1" }
end

local last_start = -math.huge
-- Starts the scorer at most once a minute, so a broken install does not respawn it per command.
local function ensure_scorer()
  if not cfg.autostart or os.time() - last_start < 60 or healthy() then return end
  last_start = os.time()
  local opts = {
    scope = "plugin", -- the default "task" scope kills the starter before it detaches the server
    on_stderr = function(_, line) maki.log.warn(line) end,
    on_exit = function(_, code)
      if code ~= 0 then maki.log.warn("smart-permissions: scorer start exited " .. code) end
    end,
  }
  local id, err = maki.fn.jobstart({ "bash", "-c", M.start_script() }, opts)
  if not id then -- no bash: Windows without Git Bash
    id, err = maki.fn.jobstart(M.windows_argv(), opts)
  end
  if id then
    maki.log.info("smart-permissions: starting scorer on port " .. cfg.port)
  else
    maki.log.warn("smart-permissions: could not start scorer: " .. tostring(err))
  end
end

-- Returns the 0-1 risk score, or nil when skipped, the scorer is down, or it answers off-format.
function M.score(command)
  local lower = command:lower()
  for _, pat in ipairs(SENSITIVE) do
    if lower:find(pat) then return nil end
  end
  local res, err = maki.net.request(base_url() .. "/v1/chat/completions", {
    method = "POST", timeout = 10, retry = 0,
    headers = { ["Content-Type"] = "application/json" },
    body = maki.json.encode({
      messages = { { role = "system", content = SCORER_SYSTEM }, { role = "user", content = command } },
      max_tokens = 150, temperature = 0,
      chat_template_kwargs = { enable_thinking = false },
    }),
  })
  if not res or res.status ~= 200 then
    maki.log.warn("smart-permissions scorer: " .. tostring(err or (res and res.status)))
    maki.async.spawn(ensure_scorer)
    return nil
  end
  local ok, body = pcall(maki.json.decode, res.body)
  local content = ok and body.choices and body.choices[1] and body.choices[1].message.content
  return M.parse(content)
end

function M.parse(content)
  return tonumber(type(content) == "string" and content:match("^%s*(%d%.?%d*)") or nil)
end

function M.setup(opts)
  for k, v in pairs(opts or {}) do cfg[k] = v end
  maki.async.spawn(ensure_scorer)
  maki.api.set_slot("permission.prompt", function(prev, req, ctx)
    if req.tool == "bash" and type(req.input) == "table" and type(req.input.command) == "string" then
      local score = M.score(req.input.command)
      maki.log.info(("smart-permissions score %s: %s"):format(tostring(score), req.input.command:sub(1, 120)))
      if score and score <= cfg.allow_at_or_below then return { decision = "allow" } end
    end
    return prev(req, ctx)
  end)
end

-- self-check for the score parser
assert(M.parse("0.0\nread only") == 0)
assert(M.parse(" 0.8\nforce push") == 0.8)
assert(M.parse("high risk") == nil)
assert(M.parse(nil) == nil)

return M
