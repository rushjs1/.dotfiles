local profile = require("john.profile")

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

if profile.full then
  eslint_filetypes.vue = true
end

-- Older projects, such as create-react-app ones, keep their ESLint settings in package.json.
local is_eslint_config = function(name, path)
  if vim.tbl_contains(eslint_config_files, name) then
    return true
  end

  if name ~= "package.json" then
    return false
  end

  -- An upward search passes the folder being searched; a downward one passes the item itself.
  local file = vim.fs.basename(path) == name and path or vim.fs.joinpath(path, name)
  local read_ok, lines = pcall(vim.fn.readfile, file)
  local ok, manifest = pcall(vim.json.decode, read_ok and table.concat(lines, "\n") or "")
  return ok and type(manifest) == "table" and manifest.eslintConfig ~= nil
end

local find_eslint_config = function(bufnr)
  local filename = vim.api.nvim_buf_get_name(bufnr)
  local start_dir = filename ~= "" and vim.fs.dirname(filename) or vim.fn.getcwd()

  return vim.fs.find(is_eslint_config, {
    path = start_dir,
    upward = true,
  })[1]
end

-- Flat-config ESLint resolves the config's imports from the working directory, so it runs from the
-- config's folder. Older configs read .eslintignore from the working directory, so they run from the
-- nearest folder with one, up to the folder that installs ESLint. Without one, they run from that
-- install folder, where the project's own lint command runs.
local legacy_eslint_root = function(bufnr)
  local ignore_dir
  for dir in vim.fs.parents(vim.api.nvim_buf_get_name(bufnr)) do
    if not ignore_dir and vim.uv.fs_stat(vim.fs.joinpath(dir, ".eslintignore")) then
      ignore_dir = dir
    end
    if vim.uv.fs_stat(vim.fs.joinpath(dir, "node_modules", "eslint")) then
      return ignore_dir or dir
    end
  end
end

local lint_from_config_dir = function(lint, bufnr, config)
  local cwd = config and vim.fs.dirname(config)

  if config and not vim.fs.basename(config):match("^eslint%.config%.") then
    cwd = legacy_eslint_root(bufnr) or cwd
  end

  lint.try_lint(nil, { cwd = cwd })
end

local tryLint = function(lint, lint_augroup)
  vim.api.nvim_create_autocmd({ "BufEnter", "BufWritePost", "InsertLeave" }, {
    group = lint_augroup,
    callback = function(args)
      local filetype = vim.bo[args.buf].filetype
      local config = eslint_filetypes[filetype] and find_eslint_config(args.buf) or nil

      if eslint_filetypes[filetype] and not config then
        return
      end

      lint_from_config_dir(lint, args.buf, config)
    end,
  })
end

return {
  "mfussenegger/nvim-lint",
  event = { "BufReadPre", "BufNewFile" },
  config = function()
    local lint = require("lint")

    local linters_by_ft = {
      javascript = { "eslint_d" },
      typescript = { "eslint_d" },
      javascriptreact = { "eslint_d" },
      typescriptreact = { "eslint_d" },
      svelte = { "eslint_d" },
    }

    if profile.full then
      linters_by_ft.vue = { "eslint_d" }
      linters_by_ft.php = { "phpcs" }
    end

    lint.linters_by_ft = linters_by_ft

    local lint_augroup = vim.api.nvim_create_augroup("lint", { clear = true })

    tryLint(lint, lint_augroup)

    vim.keymap.set("n", "<leader>l", function()
      lint_from_config_dir(lint, 0, find_eslint_config(0))
    end, { desc = "Trigger linting for current file" })
  end,
}
