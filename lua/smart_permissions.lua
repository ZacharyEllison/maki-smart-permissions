-- smart-permissions: a small local model auto-allows low-risk bash. Everything else
-- (higher scores, secrets, other tools, scorer down) goes to the normal prompt.
local M = {}

local cfg = {
  -- cwrn/Qwen3.5-0.8B-SHGuard (agent-sash's bash risk scorer) on mlx_lm.server.
  -- 47318: off the common dev ports and below macOS's ephemeral range (49152+).
  port = 47318,
  allow_at_or_below = 0.2, -- its scores: date/ls/git status 0.0, npm install 0.2, rm -rf ~/models 0.3 (!)
  -- Start the scorer when nothing answers on the port. It is detached, so it
  -- outlives maki and is shared by every session.
  autostart = true,
  -- A local dir wins; otherwise the HF repo id, which mlx_lm downloads (~800 MB) on first start.
  model_dir = "$HOME/models/mlx/Qwen3.5-0.8B-SHGuard-MLX-Q8",
  model_repo = "cwrn/Qwen3.5-0.8B-SHGuard-MLX-Q8",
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

-- Shell for bash -c. perl's setsid puts the server in its own session so maki
-- never reaps it with the job; perl ships with macOS (no setsid binary there).
function M.start_command()
  return ([[
export PATH="$HOME/.local/bin:/opt/homebrew/bin:$PATH"
command -v mlx_lm.server >/dev/null || { echo "smart-permissions: mlx_lm.server not found (uv tool install mlx-lm)" >&2; exit 127; }
model="%s"; [ -d "$model" ] || model="%s"
log="${TMPDIR:-/tmp}/smart-permissions.log"
nohup perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' mlx_lm.server --model "$model" --host 127.0.0.1 --port %d >>"$log" 2>&1 </dev/null &
]]):format(cfg.model_dir, cfg.model_repo, cfg.port)
end

local last_start = -math.huge
-- Starts the scorer at most once a minute, so a broken install does not respawn it per command.
local function ensure_scorer()
  if not cfg.autostart or os.time() - last_start < 60 or healthy() then return end
  last_start = os.time()
  local id, err = maki.fn.jobstart(M.start_command(), {
    scope = "plugin", -- the default "task" scope kills the starter before it detaches the server
    on_stderr = function(_, line) maki.log.warn(line) end,
    on_exit = function(_, code)
      if code ~= 0 then maki.log.warn("smart-permissions: scorer start exited " .. code) end
    end,
  })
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
