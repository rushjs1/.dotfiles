local profile = require("john.profile")

local parsers = {
  "json",
  "javascript",
  "typescript",
  "tsx",
  "yaml",
  "html",
  "css",
  "markdown",
  "markdown_inline",
  "bash",
  "lua",
  "vim",
  "dockerfile",
  "gitignore",
  "scss",
  "vimdoc",
}

local filetypes = {
  "json",
  "javascript",
  "javascriptreact",
  "typescript",
  "typescriptreact",
  "yaml",
  "html",
  "css",
  "markdown",
  "sh",
  "bash",
  "lua",
  "vim",
  "dockerfile",
  "gitignore",
  "scss",
}

if profile.full then
  vim.list_extend(parsers, {
    "java",
    "python",
    "go",
    "gomod",
    "gowork",
    "gosum",
    "xml",
    "properties",
    "prisma",
    "svelte",
    "graphql",
    "php",
    "vue",
    "blade",
    "c",
    "cpp",
    "c_sharp",
  })

  vim.list_extend(filetypes, {
    "java",
    "python",
    "go",
    "gomod",
    "gowork",
    "gosum",
    "xml",
    "jproperties",
    "prisma",
    "svelte",
    "graphql",
    "php",
    "vue",
    "blade",
    "c",
    "cpp",
    "cs",
  })
end

local function register_blade_parser()
  require("nvim-treesitter.parsers").blade = {
    install_info = {
      url = "https://github.com/EmranMR/tree-sitter-blade",
      files = { "src/parser.c" },
      branch = "main",
    },
  }
end

local spec = {
  "nvim-treesitter/nvim-treesitter",
  branch = "main",
  lazy = false,
  build = function()
    if vim.fn.executable("tree-sitter") ~= 1 then
      error("nvim-treesitter requires the tree-sitter CLI. On macOS, run `brew install tree-sitter-cli`.")
    end

    if profile.full then
      register_blade_parser()
    end
    require("nvim-treesitter").install(parsers):wait(300000)
  end,
  dependencies = {
    "windwp/nvim-ts-autotag",
  },
  config = function()
    if profile.full then
      register_blade_parser()
    end
    require("nvim-treesitter").setup()
    require("nvim-ts-autotag").setup()

    vim.api.nvim_create_autocmd("FileType", {
      pattern = filetypes,
      callback = function(args)
        local started = pcall(vim.treesitter.start, args.buf)

        if started then
          vim.bo[args.buf].indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
        end
      end,
    })
  end,
}

if profile.full then
  spec.init = function()
    vim.api.nvim_create_autocmd("User", {
      pattern = "TSUpdate",
      callback = function()
        register_blade_parser()
      end,
    })

    vim.filetype.add({
      pattern = {
        [".*%.blade%.php"] = "blade",
      },
    })
  end
end

return spec
