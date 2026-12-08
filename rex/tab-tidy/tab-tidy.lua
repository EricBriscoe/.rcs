-- tab-tidy.lua: keep every Rex session's tabs named and grouped.
--
-- Run with: rex do tab-tidy.lua --all dir=/path/to/rex/tab-tidy
--
-- Listens for tabs opening and closing and terminals changing folder or
-- program, waits for things to settle, then runs tidy.sh, which hands the
-- session to Haiku. A timer re-tidies sessions that changed in the meantime,
-- and another keeps each tab's PR status emoji current.
-- Tabs the person renames themselves are pinned and left alone until their
-- folder changes or a different program starts in them.

local DIR = rex.args.dir or error("pass dir=/path/to/rex/tab-tidy", 0)
local TIDY = DIR .. "/tidy.sh"
local BADGES = DIR .. "/badges.sh"

-- Timings in seconds; each can be overridden with a script argument (quiet=5).
local QUIET = tonumber(rex.args.quiet) or 45      -- quiet after a change before a pass
local MIN_GAP = tonumber(rex.args.min_gap) or 180 -- fewest seconds between passes of one session
local TICK = tonumber(rex.args.tick) or 600       -- timer: re-tidy sessions that changed
local PR_TICK = tonumber(rex.args.pr_tick) or 300 -- timer: refresh PR status emoji
local ECHO_WINDOW = 3   -- label changes this soon after a pass are the pass's own
local PASS_TIMEOUT = 240

local SHELLS = { zsh = true, ["-zsh"] = true, bash = true, ["-bash"] = true,
  fish = true, sh = true, login = true }

local state_dir = (os.getenv("XDG_STATE_HOME") or (os.getenv("HOME") .. "/.local/state"))
  .. "/rcs/tab-tidy"
local pins_file = state_dir .. "/pins.json"

local sessions = {}  -- session_id -> { dirty, last_pass, pass_end, pending, labels }
local pins = {}      -- window_id -> { cwd = ..., program = ... }

local function S(sid)
  local s = sessions[sid]
  if not s then
    s = { dirty = true, last_pass = 0, pass_end = 0, labels = {} }
    sessions[sid] = s
  end
  return s
end

local function load_pins()
  local f = io.open(pins_file, "r")
  if not f then return end
  local data = rex.json.decode(f:read("*a") or "")
  f:close()
  if type(data) == "table" then pins = data end
end

local function save_pins()
  local f = io.open(pins_file, "w")
  if not f then return end
  f:write(rex.json.encode(pins) or "{}")
  f:close()
end

local function window_labels(sid)
  local view = rex.session.view{ session_id = sid }
  local labels, ids = {}, {}
  for _, w in ipairs((view and view.windows) or {}) do
    labels[w.window_id] = w.label
    ids[#ids + 1] = w.window_id
  end
  return labels, ids
end

local function pinned_in(sid)
  local _, ids = window_labels(sid)
  local list = {}
  for _, wid in ipairs(ids) do
    if pins[wid] then list[#list + 1] = wid end
  end
  return table.concat(list, ",")
end

local function pass(sid)
  local s = S(sid)
  s.pending = nil
  local wait = MIN_GAP - (os.time() - s.last_pass)
  if wait > 0 then
    s.pending = rex.after(wait, function() pass(sid) end)
    return
  end
  if s.running then return end
  s.dirty = false
  s.last_pass = os.time()
  -- Other handlers keep running while the pass waits, so window_label_changed
  -- events from the pass's own renames arrive while s.running is set.
  s.running = true
  -- Don't wrap this in pcall: inside pcall, rex.exec returns before the
  -- command finishes, and the pass's renames then look like the person's.
  local r, err = rex.exec({ TIDY, sid }, {
    timeout = PASS_TIMEOUT,
    env = { TAB_TIDY_PINNED = pinned_in(sid), REX_BLOCK = false },
  })
  s.labels = window_labels(sid)
  s.pass_end = os.time()
  s.running = false
  if not r then
    rex.log("error", sid .. ": " .. tostring(err))
  elseif not r.ok then
    rex.log("warn", sid .. ": tidy exited " .. tostring(r.code) .. " " .. (r.stderr or ""))
  else
    local summary = r.stdout:gsub("%s+$", "")
    rex.log(sid .. ": " .. (summary ~= "" and summary or "pass finished"))
  end
end

local function schedule(sid)
  local s = S(sid)
  s.dirty = true
  if s.pending then s.pending:cancel() end
  s.pending = rex.after(QUIET, function() pass(sid) end)
end

local function window_of(block_id)
  local d = rex.session.describe_block{ block_id = block_id }
  return d and (d.window_id or (d.block and d.block.window_id))
end

-- A pinned tab is released when its terminal moves to another folder or
-- starts a different (non-shell) program than the one it had when pinned.
local function maybe_unpin(block_id, key, value)
  if not block_id or value == nil or next(pins) == nil then return end
  local wid = window_of(block_id)
  local pin = wid and pins[wid]
  if not pin then return end
  if pin[key] == nil then
    pin[key] = value
    save_pins()
  elseif pin[key] ~= value then
    pins[wid] = nil
    save_pins()
    rex.log("unpinned " .. wid .. " (" .. key .. " changed)")
  end
end

rex.on("window_created", function(ctx) schedule(ctx.session_id) end)

rex.on("window_closed", function(ctx, ev)
  if pins[ev.window_id] then
    pins[ev.window_id] = nil
    save_pins()
  end
  schedule(ctx.session_id)
end)

rex.on("window_label_changed", function(ctx, ev)
  local s = S(ctx.session_id)
  if s.running then return end                               -- the pass's own rename
  if os.time() - s.pass_end <= ECHO_WINDOW then return end  -- delivered just after it
  if s.labels[ev.window_id] == ev.label then return end      -- the pass's own label
  pins[ev.window_id] = { label = ev.label }
  save_pins()
  rex.log("pinned " .. ev.window_id .. " as " .. tostring(ev.label))
end)

rex.on("terminal.pwd_changed", function(ctx, ev)
  maybe_unpin(ctx.block_id, "cwd", ev.pwd)
  schedule(ctx.session_id)
end)

rex.on("terminal.process_changed", function(ctx, ev)
  local fg = ev.foreground or {}
  local program = fg.argv0 or fg.name
  if program and not SHELLS[program] then
    maybe_unpin(ctx.block_id, "program", program)
  end
  S(ctx.session_id).dirty = true
end)

-- Every shell command changes the foreground program, and titles change
-- constantly while agents work, so these only mark the session for the next
-- timer pass instead of scheduling one.
rex.on("terminal.title_changed", function(ctx) S(ctx.session_id).dirty = true end)

rex.on("session_destroyed", function(ctx, ev)
  local sid = ev.session_id or ctx.session_id
  local s = sessions[sid]
  if s and s.pending then s.pending:cancel() end
  sessions[sid] = nil
end)

-- PR status changes on GitHub without anything happening in Rex, so a cheap
-- non-agent step refreshes the emoji on a timer. Its renames are marked as the
-- pass's own the same way.
rex.every(PR_TICK, function()
  local list = rex.call("session.list")
  for _, info in ipairs((list and list.sessions) or {}) do
    local sid = info.session_id
    local s = S(sid)
    if not s.running then
      s.running = true
      local r, err = rex.exec({ BADGES, sid }, { timeout = PASS_TIMEOUT, env = { REX_BLOCK = false } })
      s.labels = window_labels(sid)
      s.pass_end = os.time()
      s.running = false
      if not r or not r.ok then
        rex.log("warn", sid .. ": badges " .. tostring(err or (r.stderr or "")))
      end
    end
  end
end)

rex.every(TICK, function()
  local list = rex.call("session.list")
  for _, info in ipairs((list and list.sessions) or {}) do
    local s = S(info.session_id)
    if s.dirty and not s.pending and not s.running then
      pass(info.session_id)
    end
  end
end)

load_pins()
rex.log("tab-tidy: watching every session (" .. TIDY .. ")")
