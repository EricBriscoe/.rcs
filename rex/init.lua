-- Rex config, linked to ~/.config/rex/init.lua by setup.sh.

-- This file's real folder in the checkout (the config path is a symlink).
local config = debug.getinfo(1, "S").source:gsub("^@", "")
local here = rex.exec({ "/bin/sh", "-c", 'cd "$(dirname "$(readlink "$1" || echo "$1")")" && pwd -P', "sh", config })
  .stdout:gsub("%s+$", "")

-- Open the pull requests of the focused tab's branches.
rex.action{
  name  = "open_tab_pr",
  title = "Open Tab's Pull Requests",
  run   = function(ctx)
    local r, err = rex.exec({ here .. "/tab-tidy/open-prs.sh", ctx.block_id, ctx.client_id }, { timeout = 20 })
    if r == nil then error(err, 0) end
    if not r.ok then error(r.stderr, 0) end
  end,
}
rex.bind("shift+cmd+o", "open_tab_pr")
