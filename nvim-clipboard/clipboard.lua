-- Normally you'd use
-- vim.opt.clipboard = 'unnamedplus' -- Use system clipboard
--
-- Out of the box you can use osc52 which
-- makes writes into your system clipboard work
-- but reads time out
-- vim.g.clipboard = 'osc52'
--
-- So we use something in between where pressing
-- 'y' writes both into a vim register and into
-- the host clipboard using osc52, while pressing
-- 'p' writes from the vim register. So when working
-- entirely within vim, y and p both work. y also
-- always works. And only when you need to paste
-- something from the host keyboard into vim you
-- need to actually use cmd+v.
local osc52 = require('vim.ui.clipboard.osc52')
local cache = {}

local function copy(reg)
  local send = osc52.copy(reg)
  return function(lines, regtype)
    cache[reg] = { lines, regtype }
    send(lines, regtype)
  end
end

local function paste(reg)
  return function() return cache[reg] or { {}, 'v' } end
end

vim.g.clipboard = {
  name = 'OSC 52 (copy only)',
  copy = { ['+'] = copy('+'), ['*'] = copy('*') },
  paste = { ['+'] = paste('+'), ['*'] = paste('*') },
}
vim.opt.clipboard = 'unnamedplus'
