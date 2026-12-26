-- tabs.lua: what every Rex tab is doing, for the rex-orchestrator skill.
--
--   rex do --all tabs.lua              list every tab, most urgent first
--   rex do --all tabs.lua watch=true   print a tab whenever its agent stops
--   rex do --all tabs.lua times=true   block, working or stopped, and the time it last said so, for the panel
--
-- State and message come from the program status an agent reports (Claude Code
-- sets both). The tab this runs in is left out.

local TERMINAL = "com.superlogical.terminal"
local ME = os.getenv("REX_BLOCK")
local SETTLE = tonumber(rex.args.settle) or 10  -- seconds a state must hold before it is printed
local ORDER = { "blocked", "error", "done", "idle", "working", "shell" }
local STOPPED = { blocked = true, error = true, done = true }

local rank = {}
for i, state in ipairs(ORDER) do rank[state] = i end

local function call(sid, bid, method)
  return rex.block.call(TERMINAL, method, { session_id = sid, block_id = bid }) or {}
end

local function utc_offset()
  local now = os.time()
  local utc = os.date("!*t", now)
  utc.isdst = os.date("*t", now).isdst
  return os.difftime(now, os.time(utc))
end

-- "2026-12-25T14:09:06.44-06:00" -> seconds since 1970
local function seconds(stamp)
  local y, mo, d, h, mi, sec, zone = (stamp or ""):match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)[%.%d]*(.*)$")
  if not y then return end
  local at = os.time{ year = y, month = mo, day = d, hour = h, min = mi, sec = sec, isdst = os.date("*t").isdst }
  local sign, zh, zm = zone:match("([+-])(%d+):(%d+)")
  local offset = sign and (zh * 3600 + zm * 60) * (sign == "-" and -1 or 1) or 0
  return at - offset + utc_offset()
end

local function age(at)
  if not at then return "" end
  local s = os.time() - at
  if s < 3600 then return math.max(0, math.floor(s / 60)) .. "m" end
  if s < 86400 then return math.floor(s / 3600) .. "h" end
  return math.floor(s / 86400) .. "d"
end

-- Every terminal but this one, as a table of what to print.
local function tabs()
  local list = {}
  for _, info in ipairs((rex.call("session.list") or {}).sessions or {}) do
    local view = rex.session.view{ session_id = info.session_id } or {}
    for _, w in ipairs(view.windows or {}) do
      for _, layer in ipairs(w.layers or {}) do
        for _, b in ipairs(layer.blocks or {}) do
          if b.flavor == TERMINAL .. ".shell" and b.block_id ~= ME then
            local tab = { block = b.block_id, name = info.label .. " / " .. w.label, state = "shell", tasks = {} }
            for _, r in ipairs(call(info.session_id, b.block_id, "program_status").records or {}) do
              if not r.id then
                tab.state, tab.msg, tab.at = r.state, r.msg, seconds(r.updated_at)
              elseif r.state == "working" then
                tab.tasks[#tab.tasks + 1] = r.title or r.msg
              end
            end
            local fg = call(info.session_id, b.block_id, "process").foreground or {}
            tab.cwd = (fg.cwd or "?"):gsub("^" .. os.getenv("HOME"):gsub("%p", "%%%0"), "~")
            list[#list + 1] = tab
          end
        end
      end
    end
  end
  return list
end

local function show(tab)
  print(("%s %s  %s  %s  %s"):format(tab.state, age(tab.at), tab.name, tab.cwd, tab.block))
  if tab.msg then print("    " .. tab.msg) end
  for _, task in ipairs(tab.tasks) do print("    background: " .. task) end
end

-- Claude Code still says "working" after a turn that left a shell running.
local function show_time(tab)
  if not tab.at then return end
  local working = tab.state == "working" and not (tab.msg or ""):match("^%d+ .* still running$")
  print(("%s %s %d"):format(tab.block, working and "working" or "stopped", tab.at))
end

-- Rex attaches a script to every session once it is listening for events, so
-- even a listing runs from a timer.
if not rex.args.watch then
  rex.on("session_created", function() end)
  rex.after(0, function()
    local list = tabs()
    table.sort(list, function(a, b)
      local x, y = rank[a.state] or 0, rank[b.state] or 0
      if x ~= y then return x < y end
      return a.name < b.name
    end)
    for _, tab in ipairs(list) do (rex.args.times and show_time or show)(tab) end
    rex.stop(0)
  end)
  return
end

local waiting = {}  -- block_id -> timer for a state that has yet to settle

rex.on("terminal.program_status_changed", function(ctx, ev)
  local id = ctx.block_id
  if id == ME or ev.record.id then return end
  if waiting[id] then waiting[id]:cancel() end
  waiting[id] = STOPPED[ev.record.state] and rex.after(SETTLE, function()
    waiting[id] = nil
    for _, tab in ipairs(tabs()) do
      if tab.block == id then show(tab) end
    end
  end) or nil
end)

rex.on("block_closed", function(_, ev)
  if waiting[ev.block_id] then waiting[ev.block_id]:cancel() end
  waiting[ev.block_id] = nil
end)
