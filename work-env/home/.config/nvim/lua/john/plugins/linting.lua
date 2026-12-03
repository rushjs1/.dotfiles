local eslint_config_files = {
  "eslint.config.js",
  "eslint.config.mjs",
  "eslint.config.cjs",
  "eslint.config.ts",
  "eslint.config.mts",
  "eslint.config.cts",
  ".eslintrc",
  ".eslintrc.js",
  ".eslintrc.cjs",
  ".eslintrc.json",
  ".eslintrc.yaml",
  ".eslintrc.yml",
}

local eslint_filetypes = {
  javascript = true,
  javascriptreact = true,
  typescript = true,
  typescriptreact = true,
  svelte = true,
}

local find_eslint_config = function(bufnr)
  local filename = vim.api.nvim_buf_get_name(bufnr)
  local start_dir = filename ~= "" and vim.fs.dirname(filename) or vim.fn.getcwd()

  return vim.fs.find(eslint_config_files, {
    path = start_dir,
    upward = true,
  })[1]
end

-- ESLint resolves its config's imports from the working directory, so run it from the config's folder.
local lint_from_config_dir = function(lint, bufnr)
  local config = find_eslint_config(bufnr)
  lint.try_lint(nil, { cwd = config and vim.fs.dirname(config) })
end

local tryLint = function(lint, lint_augroup)
  vim.api.nvim_create_autocmd({ "BufEnter", "BufWritePost", "InsertLeave" }, {
    group = lint_augroup,
    callback = function(args)
      local filetype = vim.bo[args.buf].filetype

      if eslint_filetypes[filetype] and not find_eslint_config(args.buf) then
        return
      end

      lint_from_config_dir(lint, args.buf)
    end,
  })
end

return {
  "mfussenegger/nvim-lint",
  event = { "BufReadPre", "BufNewFile" },
  config = function()
    local lint = require("lint")

    lint.linters_by_ft = {
      javascript = { "eslint_d" },
      typescript = { "eslint_d" },
      javascriptreact = { "eslint_d" },
      typescriptreact = { "eslint_d" },
      svelte = { "eslint_d" },
    }

    local lint_augroup = vim.api.nvim_create_augroup("lint", { clear = true })

    tryLint(lint, lint_augroup)

    vim.keymap.set("n", "<leader>l", function()
      lint_from_config_dir(lint, 0)
    end, { desc = "Trigger linting for current file" })
  end,
}
