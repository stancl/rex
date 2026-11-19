-- Smart pane switching with awareness of vim splits.
-- If the focused pane runs (n)vim, the key is passed through and vim decides:
-- it moves between its own splits and calls `rex focus <dir>` at the edge
-- (see ~/.config/nvim/after/plugin/rex_navigator.lua).

local terminal = "com.superlogical.terminal"

local vim_names = { view = true, vi = true, vim = true, nvi = true, nvim = true }

local function basename(path)
  return (path or ""):match("[^/]*$"):lower()
end

-- Same as tmux's `(^|/)g?(view|n?vim?)(diff)?$`
local function is_vim_name(name)
  name = name:gsub("^g", ""):gsub("diff$", "")
  return vim_names[name] == true
end

local function is_vim(block_id)
  local p = rex.block.call(terminal, "process", { block_id = block_id })
  local fg = p and p.foreground
  if not fg then return false end
  return is_vim_name(basename(fg.name)) or is_vim_name(basename(fg.argv0))
end

for key, direction in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
  rex.bind("ctrl+" .. key, function(ctx, ev)
    if is_vim(ctx.block_id) then
      return false -- send the key on to vim
    end
    rex.session.focus_direction{ session_id = ctx.session_id, direction = direction }
    return true
  end)
end
