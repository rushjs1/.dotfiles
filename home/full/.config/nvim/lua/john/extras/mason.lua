return {
  "mason-org/mason-lspconfig.nvim",
  opts = function(_, opts)
    vim.list_extend(opts.ensure_installed, { "pyright", "gopls" })
  end,
}
