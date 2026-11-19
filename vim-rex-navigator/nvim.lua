-- Rex counterpart of vim-tmux-navigator: move between vim splits, and when
-- there is no split in that direction, ask Rex to move to the next pane.
-- Inside tmux, vim-tmux-navigator keeps handling these keys.
if vim.env.REX_SESSION == nil or vim.env.TMUX ~= nil then
  return
end

for key, direction in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
  vim.keymap.set("n", "<C-" .. key .. ">", function()
    local win = vim.api.nvim_get_current_win()
    vim.cmd("wincmd " .. key)
    if vim.api.nvim_get_current_win() == win then
      vim.system({ "rex", "focus", direction, "-s", vim.env.REX_SESSION })
    end
  end, { silent = true, desc = "Go to the vim split or Rex pane " .. direction })
end
