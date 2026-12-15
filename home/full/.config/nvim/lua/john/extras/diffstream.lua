return {
  "rushjs1/diffstream.nvim",
  init = function()
    vim.keymap.set("n", "<leader><leader>d", ":DiffstreamOpen<cr>")
    vim.keymap.set("n", "<leader>dc", ":DiffstreamClose<cr>")
    vim.keymap.set("n", "<leader>ds", ":DiffstreamSelectBranch<cr>")
    vim.keymap.set("n", "<leader>dh", ":DiffstreamHideTests<cr>")
  end,
  config = function()
    require("diffstream").setup({})
  end,
}
