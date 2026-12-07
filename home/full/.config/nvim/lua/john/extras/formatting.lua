return {
  "stevearc/conform.nvim",
  opts = function(_, opts)
    opts.formatters_by_ft.vue = { "prettier" }
    opts.formatters_by_ft.go = { "gofmt" }
    opts.formatters_by_ft.php = { "pint", "php_cs_fixer" }
    opts.formatters_by_ft.blade = { "blade-formatter" }
    opts.formatters_by_ft.cs = {}

    -- Skip Java: jdtls would reformat whole files with Eclipse defaults.
    opts.format_on_save = function(bufnr)
      if vim.bo[bufnr].filetype == "java" then
        return
      end
      return {
        lsp_format = "fallback",
        async = false,
        timeout_ms = 1000,
      }
    end
  end,
}
