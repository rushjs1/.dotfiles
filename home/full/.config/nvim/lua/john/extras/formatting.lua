return {
  "stevearc/conform.nvim",
  opts = {
    formatters_by_ft = {
      vue = { "prettier" },
      go = { "gofmt" },
      php = { "pint", "php_cs_fixer" },
      blade = { "blade-formatter" },
      cs = {},
    },
    -- Skip Java: jdtls would reformat whole files with Eclipse defaults.
    format_on_save = function(bufnr)
      if vim.bo[bufnr].filetype == "java" then
        return
      end
      return {
        lsp_format = "fallback",
        async = false,
        timeout_ms = 1000,
      }
    end,
  },
}
