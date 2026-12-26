-- Drives the rex-orchestrator skill's tabs.lua in watch mode against a fake
-- `rex` table and checks what it prints. Run by test_orchestrator.py with:
--   rex do orchestrator_tabs.lua script=/path/to/tabs.lua

local handlers, timers, out = {}, {}, {}
local record

local fake = {
  args = { watch = true },
  on = function(name, fn) handlers[name] = fn end,
  after = function(_, fn)
    local t = { fn = fn }
    function t:cancel() self.fn = nil end
    timers[#timers + 1] = t
    return t
  end,
  stop = function() end,
  call = function() return { sessions = { { session_id = "s1", label = "web" } } } end,
  block = { call = function(_, method)
    if method == "process" then return { foreground = { cwd = "/src/web" } } end
    return { records = { record, { id = "t", state = "working", title = "load test" } } }
  end },
  session = { view = function()
    return { windows = { { label = "ci: speed", layers = { { blocks = {
      { block_id = "b1", flavor = "com.superlogical.terminal.shell" } } } } } } }
  end },
}

local env = setmetatable({
  rex = fake,
  os = setmetatable({ getenv = function(n) return n == "REX_BLOCK" and "me" or "/home" end }, { __index = os }),
  print = function(line) out[#out + 1] = line end,
}, { __index = _G })
local run = setfenv(assert(loadstring(assert(io.open(rex.args.script)):read("*a"), "tabs.lua")), env)
run()

local function report(block, state, id)
  local r = { id = id, state = state, msg = "Ship it?" }
  if not id then record = r end
  handlers["terminal.program_status_changed"]({ block_id = block }, { record = r })
end

local function printed()
  for _, t in ipairs(timers) do if t.fn then t.fn() end end
  local text = table.concat(out, "\n")
  timers, out = {}, {}
  return text
end

local function check(got, want, what)
  if got ~= want then error(("%s: got %q, want %q"):format(what, got, want), 0) end
end

report("b1", "done")
check(printed(), "done   web / ci: speed  /src/web  b1\n    Ship it?\n    background: load test", "a stopped agent")
report("b1", "done")
report("b1", "working")
check(printed(), "", "an agent that went straight back to work")
report("me", "done")
report("b1", "done", "t")
check(printed(), "", "the orchestrator's own tab and an agent's tasks")

fake.args = { times = true }
for msg, want in pairs{ ["Running tests"] = "working", ["1 shell still running"] = "stopped" } do
  record = { state = "working", msg = msg, updated_at = "2026-12-25T14:09:06.44-06:00" }
  run()
  check(printed(), "b1 " .. want .. " 1798229346", "the time of: " .. msg)
end
