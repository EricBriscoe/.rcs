-- tab-tidy.lua: keep Rex's sessions and tabs organized and named.
--
-- Run with: rex do tab-tidy.lua --all dir=/path/to/rex/tab-tidy
--
-- Listens for sessions and tabs opening and closing and terminals changing
-- folder, title or program, waits for things to settle, then runs tidy.sh, which hands every
-- session to Haiku in one pass. A timer runs a pass when something changed in
-- the meantime, and another keeps each tab's PR status emoji current. Each
-- label starts with an emoji for what the agent in the tab is doing.
-- Tabs the person renames themselves are pinned and left alone until their
-- folder changes or a different program starts in them.

local DIR = rex.args.dir or error("pass dir=/path/to/rex/tab-tidy", 0)
local TERMINAL = "com.superlogical.terminal"
local TIDY = DIR .. "/tidy.sh"
local BADGES = DIR .. "/badges.sh"
local LEDGER = DIR .. "/ledger.sh"

-- Timings in seconds; each can be overridden with a script argument (quiet=5).
local QUIET = tonumber(rex.args.quiet) or 45      -- quiet after a change before a pass
local MIN_GAP = tonumber(rex.args.min_gap) or 180 -- fewest seconds between passes
local TICK = tonumber(rex.args.tick) or 600       -- timer: run a pass if anything changed
local PR_TICK = tonumber(rex.args.pr_tick) or 300 -- timer: refresh PR status emoji
local LEDGER_TICK = 30  -- timer: look for changes to the orchestrator's ledger
local ECHO_WINDOW = 3   -- events this soon after a pass are the pass's own
local PASS_TIMEOUT = 480

-- What the program in a tab reports it is doing (Rex's program status), most
-- urgent first: a tab with several panes shows the first of these it has.
local STATES = { "blocked", "error", "done", "working", "idle" }
local STATE_EMOJI = { blocked = "✋", error = "💥", done = "🏁", working = "🏃", idle = "💤" }
local PR_EMOJI = { "🟣", "⚫", "📝", "⚠️", "❌", "⏳", "🔁", "✅", "⬇️", "❔", "👀" }  -- as badges.sh

local SHELLS = { zsh = true, ["-zsh"] = true, bash = true, ["-bash"] = true,
  fish = true, sh = true, login = true }

local state_dir = (os.getenv("XDG_STATE_HOME") or (os.getenv("HOME") .. "/.local/state"))
  .. "/rcs/tab-tidy"
local pins_file = state_dir .. "/pins.json"

-- A pass covers every session, so there is one state for the whole server.
local s = { dirty = true, last_pass = 0, pass_end = 0, labels = {}, ledger = "" }
local pins = {}      -- window_id -> { label = ..., program = ... }
local seen = {}      -- block_id -> { cwd = its shell's folder, title = ... }

-- launchd's log file has no times of its own.
local function log(level, msg)
  if not msg then level, msg = "info", level end
  rex.log(level, os.date("%m-%d %H:%M:%S ") .. msg)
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

local function session_ids()
  local list = rex.call("session.list")
  local ids = {}
  for _, info in ipairs((list and list.sessions) or {}) do
    ids[#ids + 1] = info.session_id
  end
  return ids
end

local function window_labels()
  local labels = {}
  for _, sid in ipairs(session_ids()) do
    local view = rex.session.view{ session_id = sid }
    for _, w in ipairs((view and view.windows) or {}) do
      labels[w.window_id] = w.label
    end
  end
  return labels
end

-- Pinned tabs that still exist. Pins are dropped here, not when a tab
-- closes, because moving a tab to another session closes and reopens it.
local function pinned()
  local labels, list, dropped = window_labels(), {}, false
  for wid in pairs(pins) do
    if labels[wid] then
      list[#list + 1] = wid
    else
      pins[wid] = nil
      dropped = true
    end
  end
  if dropped then save_pins() end
  return table.concat(list, ",")
end

-- Split a label into its PR emoji and its name, dropping any state emoji.
local function split_label(label)
  local badges, name, found = "", label, true
  while found do
    found = false
    for _, e in ipairs(PR_EMOJI) do
      if name:sub(1, #e) == e then badges, name, found = badges .. e, name:sub(#e + 1), true end
    end
    for _, e in pairs(STATE_EMOJI) do
      if name:sub(1, #e) == e then name, found = name:sub(#e + 1), true end
    end
  end
  if name ~= label then name = name:gsub("^ ", "") end
  return badges, name
end

-- Start every tab's label with the state its programs report, and put back a
-- pinned tab's name if a pass changed it. The renames are recorded in s.labels
-- so they aren't taken for the person's.
local function restate()
  s.restating = nil
  for _, sid in ipairs(session_ids()) do
    local view = rex.session.view{ session_id = sid }
    for _, w in ipairs((view and view.windows) or {}) do
      local has = {}
      for _, layer in ipairs(w.layers or {}) do
        for _, b in ipairs(layer.blocks or {}) do
          local r = b.flavor == TERMINAL .. ".shell" and rex.block.call(TERMINAL, "program_status",
            { session_id = sid, block_id = b.block_id })
          for _, record in ipairs((r and r.records) or {}) do
            -- The record without an id is the program itself; the others are its tasks.
            if not record.id then has[record.state] = true end
          end
        end
      end
      local badges, name = split_label(w.label)
      local pin = pins[w.window_id]
      if pin then name = select(2, split_label(pin.label)) end
      local state = ""
      for i = #STATES, 1, -1 do
        if has[STATES[i]] then state = STATE_EMOJI[STATES[i]] end
      end
      local prefix = state .. badges
      local label = (prefix ~= "" and prefix .. " " or "") .. name
      if label ~= w.label then
        s.labels[w.window_id] = label
        rex.session.set_window_label{ session_id = sid, window_id = w.window_id, label = label }
      end
    end
  end
end

local function pass()
  s.pending = nil
  local wait = MIN_GAP - (os.time() - s.last_pass)
  if wait > 0 then
    s.pending = rex.after(wait, pass)
    return
  end
  if s.running then return end
  s.dirty = false
  s.last_pass = os.time()
  -- Other handlers keep running while the pass waits, so events from the
  -- pass's own renames and moves arrive while s.running is set.
  s.running = true
  -- Don't wrap this in pcall: inside pcall, rex.exec returns before the
  -- command finishes, and the pass's renames then look like the person's.
  local r, err = rex.exec({ TIDY }, {
    timeout = PASS_TIMEOUT,
    env = { TAB_TIDY_PINNED = pinned(), REX_BLOCK = false, REX_SESSION = false },
  })
  restate()
  s.labels = window_labels()
  s.pass_end = os.time()
  s.running = false
  if not (r and r.ok) then s.dirty = true end  -- the timer tries again
  if not r then
    log("error", tostring(err))
  elseif not r.ok then
    log("warn", "tidy exited " .. tostring(r.code) .. " " .. (r.stderr or ""))
  else
    local summary = r.stdout:gsub("%s+$", "")
    log(summary ~= "" and summary or "pass finished")
  end
end

-- The pass's own moves between sessions open and close tabs too; those must
-- not start another pass. Some are delivered just after it ends.
local function schedule()
  if s.running or os.time() - s.pass_end <= ECHO_WINDOW then return end
  s.dirty = true
  if s.pending then s.pending:cancel() end
  s.pending = rex.after(QUIET, pass)
  return true
end

local function window_of(block_id)
  local d = rex.session.describe_block{ block_id = block_id }
  return d and (d.window_id or (d.block and d.block.window_id))
end

local function unpin(wid, why)
  if not wid or not pins[wid] then return end
  pins[wid] = nil
  save_pins()
  log("unpinned " .. wid .. " (" .. why .. ")")
end

-- A pinned tab is released when its terminal moves to another folder or
-- starts a different (non-shell) program than the first one it ran while pinned.
local function maybe_unpin(block_id, program)
  if next(pins) == nil then return end
  local wid = window_of(block_id)
  local pin = wid and pins[wid]
  if not pin then return end
  if pin.program == nil then
    pin.program = program
    save_pins()
  elseif pin.program ~= program then
    unpin(wid, "program changed")
  end
end

local function B(block_id)
  seen[block_id] = seen[block_id] or {}
  return seen[block_id]
end

-- A pass puts the states back itself when it ends.
local function schedule_restate()
  if s.running or s.restating then return end
  s.restating = rex.after(1, restate)
end

-- A session's first tab is created before its events can be heard.
rex.on("session_created", schedule)

rex.on("window_created", schedule)

rex.on("window_closed", schedule)

rex.on("window_label_changed", function(ctx, ev)
  if s.running then return end                               -- the pass's own rename
  if os.time() - s.pass_end <= ECHO_WINDOW then return end  -- delivered just after it
  if s.labels[ev.window_id] == ev.label then return end      -- the pass's own label
  pins[ev.window_id] = { label = ev.label }
  save_pins()
  schedule_restate()
  log("pinned " .. ev.window_id .. " as " .. tostring(ev.label))
end)

-- A shell's folder is read from here rather than terminal.pwd_changed, which
-- only fires for shells that report their folder to the terminal. Every shell
-- command changes the foreground program, so other changes only mark that
-- something changed for the next timer pass.
rex.on("terminal.process_changed", function(ctx, ev)
  local fg = ev.foreground or {}
  local program = fg.argv0 or fg.name
  s.dirty = true
  if not program or not ctx.block_id then return end
  if not SHELLS[program] then
    maybe_unpin(ctx.block_id, program)
  elseif fg.cwd then
    local b = B(ctx.block_id)
    local old = b.cwd
    b.cwd = fg.cwd
    if old and old ~= fg.cwd then
      unpin(window_of(ctx.block_id), "folder changed")
      schedule()
    end
  end
end)

-- An agent's title is the topic of its conversation, so a new title means the
-- tab's work has changed. Shells set the same title again at every prompt.
rex.on("terminal.title_changed", function(ctx, ev)
  local b = B(ctx.block_id)
  local old = b.title
  b.title = ev.title
  if old and old ~= ev.title then schedule() end
end)

rex.on("block_closed", function(_, ev) seen[ev.block_id] = nil end)

rex.on("terminal.program_status_changed", schedule_restate)
rex.on("terminal.program_status_removed", schedule_restate)

-- PR status changes on GitHub without anything happening in Rex, so a cheap
-- non-agent step refreshes the emoji on a timer. Its renames are marked as the
-- pass's own the same way.
rex.every(PR_TICK, function()
  if s.running then return end
  s.running = true
  for _, sid in ipairs(session_ids()) do
    local r, err = rex.exec({ BADGES, sid }, { timeout = PASS_TIMEOUT, env = { REX_BLOCK = false } })
    if not r or not r.ok then
      log("warn", sid .. ": badges " .. tostring(err or (r.stderr or "")))
    end
  end
  restate()
  s.labels = window_labels()
  s.pass_end = os.time()
  s.running = false
end)

rex.every(TICK, function()
  if s.dirty and not s.pending and not s.running then pass() end
end)

-- The orchestrator records which tabs serve which outcome in its ledger, so a
-- change there means tabs may need moving or naming.
rex.every(LEDGER_TICK, function()
  local r = rex.exec({ LEDGER })
  if r and r.ok and r.stdout ~= s.ledger and schedule() then s.ledger = r.stdout end
end)

load_pins()
schedule_restate()
log("tab-tidy: watching every session (" .. TIDY .. ")")
