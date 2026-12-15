return {
  "nvim-treesitter/nvim-treesitter",
  init = function()
    -- nvim-treesitter reloads its parser table and fires TSUpdate before every install or update.
    vim.api.nvim_create_autocmd("User", {
      group = vim.api.nvim_create_augroup("JohnBladeParser", { clear = true }),
      pattern = "TSUpdate",
      callback = function()
        require("nvim-treesitter.parsers").blade = {
          install_info = {
            url = "https://github.com/EmranMR/tree-sitter-blade",
            files = { "src/parser.c" },
            branch = "main",
          },
        }
      end,
    })

    vim.filetype.add({
      pattern = {
        [".*%.blade%.php"] = "blade",
      },
    })
  end,
  opts = {
    parsers = {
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
    },
    filetypes = {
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
    },
  },
}
