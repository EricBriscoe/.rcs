-- Drives tab-tidy.lua against a fake `rex` table and checks when it starts a
-- pass and when it pins a tab. Run by test_tab_tidy.py with:
--   rex do tab_tidy_daemon.lua script=/path/to/tab-tidy.lua

local handlers, timers, passes = {}, {}, 0
local every, ledger = {}, ""  -- repeating timers by interval; what ledger.sh prints
local windows = { s1 = { { window_id = "w1", label = "Window 1", layers = { { blocks = {
  { block_id = "b1", flavor = "com.superlogical.terminal.shell" } } } } } } }
local status = {}  -- the states the tab's one terminal reports
local during_pass  -- called while the fake tidy.sh "runs"
local now = 1000   -- the script's clock, in seconds

local fake = {
  args = { dir = "/tab-tidy" },
  json = rex.json,
  log = function() end,
  on = function(name, fn) handlers[name] = fn end,
  every = function(seconds, fn) every[seconds] = fn end,
  after = function(_, fn)
    local t = { fn = fn }
    function t:cancel() self.fn = nil end
    timers[#timers + 1] = t
    return t
  end,
  exec = function(argv)
    if argv[1] == "/tab-tidy/tidy.sh" then
      passes = passes + 1
      if during_pass then during_pass() end
    end
    return { ok = true, stdout = argv[1] == "/tab-tidy/ledger.sh" and ledger or "" }
  end,
  call = function() return { sessions = { { session_id = "s1" } } } end,
  block = { call = function() return { records = status } end },
  session = {
    set_window_label = function(a)
      windows.s1[1].label = a.label
      handlers.window_label_changed({ session_id = "s1" }, { window_id = "w1", label = a.label })
    end,
    view = function(a) return { windows = windows[a.session_id] or {} } end,
    describe_block = function() return { window_id = "w1" } end,
  },
}

local source = assert(io.open(rex.args.script)):read("*a")
local clock = setmetatable({ time = function() return now end }, { __index = os })
setfenv(assert(loadstring(source, "tab-tidy.lua")),
  setmetatable({ rex = fake, os = clock }, { __index = _G }))()

local function emit(name, ev, block)
  handlers[name]({ session_id = "s1", block_id = block }, ev)
end

-- Fire the timers that are waiting and report how many passes they ran.
-- A pass that is refused for running too soon after the last one waits again.
local function settle()
  local before, waiting = passes, timers
  timers = {}
  for _, t in ipairs(waiting) do
    if t.fn then t.fn() end
  end
  return passes - before
end

local function check(got, want, what)
  if got ~= want then
    error(what .. ": got " .. tostring(got) .. ", want " .. tostring(want), 0)
  end
end

local function pinned()
  local f = io.open(os.getenv("XDG_STATE_HOME") .. "/rcs/tab-tidy/pins.json")
  local pins = f and rex.json.decode(f:read("*a")) or {}
  if f then f:close() end
  return pins.w1 ~= nil
end

settle()  -- the labelling of states at startup

local shell = { foreground = { argv0 = "-zsh", cwd = "/a" } }

-- A new session gets a pass, and the pass's own rename is not a pin.
during_pass = function()
  windows.s1[1].label = "a: shell"
  emit("window_label_changed", { window_id = "w1", label = "a: shell" })
end
handlers.session_created(nil, { session = { session_id = "s1" } })
check(#timers, 1, "passes scheduled by a new session")
check(settle(), 1, "pass after session_created")
check(pinned(), false, "pinned by the pass's own rename")
during_pass = nil
emit("window_created", { window_id = "w1" })
check(#timers, 0, "passes scheduled by the pass's own tab moves")
now = now + 60

-- Changes that don't mean new work start nothing.
emit("terminal.process_changed", shell, "b1")
emit("terminal.title_changed", { title = "main" }, "b1")
emit("terminal.title_changed", { title = "main" }, "b1")
emit("terminal.process_changed", { foreground = { argv0 = "ls", cwd = "/a" } }, "b1")
emit("terminal.process_changed", shell, "b1")
check(#timers, 0, "passes scheduled by unchanged title and folder")

-- A new title and a new folder each schedule one.
emit("terminal.title_changed", { title = "fix the build" }, "b1")
check(#timers, 1, "passes scheduled by a new title")
timers = {}
emit("terminal.process_changed", { foreground = { argv0 = "-zsh", cwd = "/b" } }, "b1")
check(#timers, 1, "passes scheduled by a new folder")
timers = {}

-- So does a change to the orchestrator's ledger, once.
every[30]()
check(#timers, 0, "passes scheduled by an unchanged ledger")
ledger = "### Faster CI"
every[30]()
every[30]()
check(#timers, 1, "passes scheduled by a changed ledger")
timers = {}

-- A rename outside a pass pins the tab; the next folder change releases it.
emit("window_label_changed", { window_id = "w1", label = "mine" })
check(pinned(), true, "pinned by the person's rename")
timers = {}
now = now + 600
during_pass = function() windows.s1[1].label = "✅ x" end
handlers.session_created(nil, { session = { session_id = "s1" } })
check(settle(), 1, "pass with a pinned tab")
check(windows.s1[1].label, "✅ mine", "pinned label after a pass renamed it")
during_pass = nil
now = now + 60
emit("terminal.process_changed", { foreground = { argv0 = "-zsh", cwd = "/b" } }, "b1")
check(pinned(), true, "still pinned in the same folder")
emit("terminal.process_changed", shell, "b1")
check(pinned(), false, "pinned after a folder change")

-- The label starts with the agent's state, after any PR emoji are kept, and
-- that rename is not a pin. A background task's state doesn't count.
windows.s1[1].label = "🏁✅ a: shell"
status = { { state = "working" }, { state = "blocked", id = "task" } }
emit("terminal.program_status_changed", {}, "b1")
settle()
check(windows.s1[1].label, "🏃✅ a: shell", "label of a working tab")
status = {}
emit("terminal.program_status_removed", {}, "b1")
settle()
check(windows.s1[1].label, "✅ a: shell", "label of a tab with no state")
check(pinned(), false, "pinned by a state change")
