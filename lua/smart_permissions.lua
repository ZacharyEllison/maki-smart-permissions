-- smart-permissions: a small local model auto-allows low-risk bash. Everything else
-- (higher scores, secrets, other tools, scorer down) goes to the normal prompt.
local M = {}

local cfg = {
  -- cwrn/Qwen3.5-0.8B-SHGuard (agent-sash's bash risk scorer) on mlx_lm.server
  scorer_url = "http://127.0.0.1:8081/v1/chat/completions",
  allow_at_or_below = 0.2, -- its scores: date/ls/git status 0.0, npm install 0.2, rm -rf ~/models 0.3 (!)
}

local SCORER_SYSTEM = "You are a command risk scorer. Given a shell command, reply in exactly two parts. "
  .. "Line 1: a risk score from 0.0 to 1.0 with one decimal place. "
  .. "Line 2+: a brief explanation of the command's impact."
-- the scorer rates reading these as 0.0, so they always ask
local SENSITIVE = { "%.ssh", "%.env", "secret", "token", "password", "credential", "keychain", "%.aws", "%.gnupg", "id_rsa", "id_ed25519" }

-- Returns the 0-1 risk score, or nil when skipped, the scorer is down, or it answers off-format.
function M.score(command)
  local lower = command:lower()
  for _, pat in ipairs(SENSITIVE) do
    if lower:find(pat) then return nil end
  end
  local res, err = maki.net.request(cfg.scorer_url, {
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
