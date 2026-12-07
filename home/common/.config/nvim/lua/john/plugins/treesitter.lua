return {
  "nvim-treesitter/nvim-treesitter",
  branch = "main",
  lazy = false,
  opts_extend = { "parsers", "filetypes" },
  opts = {
    parsers = {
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
    },
    filetypes = {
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
    },
  },
  build = function(plugin)
    if vim.fn.executable("tree-sitter") ~= 1 then
      error("nvim-treesitter requires the tree-sitter CLI. On macOS, run `brew install tree-sitter-cli`.")
    end

    local opts = require("lazy.core.plugin").values(plugin, "opts", false)
    require("nvim-treesitter").install(opts.parsers):wait(300000)
  end,
  dependencies = {
    "windwp/nvim-ts-autotag",
  },
  config = function(_, opts)
    require("nvim-treesitter").setup()
    require("nvim-ts-autotag").setup()

    vim.api.nvim_create_autocmd("FileType", {
      pattern = opts.filetypes,
      callback = function(args)
        local started = pcall(vim.treesitter.start, args.buf)

        if started then
          vim.bo[args.buf].indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
        end
      end,
    })
  end,
}
