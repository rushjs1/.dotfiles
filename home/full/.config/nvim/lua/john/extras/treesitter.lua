local function register_blade_parser()
  require("nvim-treesitter.parsers").blade = {
    install_info = {
      url = "https://github.com/EmranMR/tree-sitter-blade",
      files = { "src/parser.c" },
      branch = "main",
    },
  }
end

return {
  "nvim-treesitter/nvim-treesitter",
  init = function()
    vim.api.nvim_create_autocmd("User", {
      pattern = "TSUpdate",
      callback = register_blade_parser,
    })

    vim.filetype.add({
      pattern = {
        [".*%.blade%.php"] = "blade",
      },
    })
  end,
  opts = function(_, opts)
    -- lazy.nvim resolves opts right before both build and config, so this registers Blade before
    -- either one installs parsers or sets up nvim-treesitter.
    register_blade_parser()

    vim.list_extend(opts.parsers, {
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

    vim.list_extend(opts.filetypes, {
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
  end,
}
