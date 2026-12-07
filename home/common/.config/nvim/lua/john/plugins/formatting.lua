return {
  "stevearc/conform.nvim",
  event = { "BufReadPre", "BufNewFile" },
  config = function()
    local conform = require("conform")
    local profile = require("john.profile")

    local formatters_by_ft = {
      javascript = { "prettier" },
      typescript = { "prettier" },
      javascriptreact = { "prettier" },
      typescriptreact = { "prettier" },
      svelte = { "prettier" },
      css = { "prettier" },
      html = { "prettier" },
      json = { "prettier" },
      yaml = { "prettier" },
      --markdown = { "prettier" },
      graphql = { "prettier" },
      liquid = { "prettier" },
      lua = { "stylua" },
    }

    if profile.full then
      formatters_by_ft.vue = { "prettier" }
      formatters_by_ft.go = { "gofmt" }
      formatters_by_ft.php = { "pint", "php_cs_fixer" }
      formatters_by_ft.blade = { "blade-formatter" }
      formatters_by_ft.cs = {}
    end

    conform.setup({
      formatters_by_ft = formatters_by_ft,
      -- Skip Java on full machines: jdtls would reformat whole files with Eclipse defaults.
      format_on_save = profile.full and function(bufnr)
        if vim.bo[bufnr].filetype == "java" then
          return
        end
        return {
          lsp_format = "fallback",
          async = false,
          timeout_ms = 1000,
        }
      end or {
        lsp_format = "fallback",
        async = false,
        timeout_ms = 1000,
      },
    })

    vim.keymap.set({ "n", "v" }, "<leader>fm", function()
      conform.format({
        lsp_format = "fallback",
        async = false,
        timeout_ms = 1000,
      })
    end, { desc = "Format file or range (in visual mode)" })
  end,
}
