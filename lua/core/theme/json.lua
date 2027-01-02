local M = {}

function M.setup(colors)
  vim.api.nvim_set_hl(0, "@odp.braces.json", { fg = colors.fg })
  vim.api.nvim_set_hl(0, "jsonNull", { link = "@constant" })
end

return M
