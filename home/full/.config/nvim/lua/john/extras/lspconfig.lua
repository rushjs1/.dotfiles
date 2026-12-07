local vue_language_server_path = vim.fn.stdpath("data")
  .. "/mason/packages/vue-language-server/node_modules/@vue/language-server"

return {
  "neovim/nvim-lspconfig",
  opts = {
    servers = {
      ts_ls = {
        filetypes = {
          "javascript",
          "javascriptreact",
          "typescript",
          "typescriptreact",
          "vue",
        },
        init_options = {
          plugins = {
            {
              name = "@vue/typescript-plugin",
              location = vue_language_server_path,
              languages = { "javascript", "typescript", "vue" },
            },
          },
        },
      },
      emmet_ls = {
        filetypes = {
          "html",
          "typescriptreact",
          "javascriptreact",
          "css",
          "sass",
          "scss",
          "less",
          "svelte",
          "vue",
          "blade",
        },
      },
      vue_ls = {
        cmd = function(dispatchers, config)
          local project_root = config.root_dir or vim.fn.getcwd()
          local typescript_lib = vim.fs.find("node_modules/typescript/lib", {
            path = project_root,
            upward = true,
            type = "directory",
          })[1]

          if not typescript_lib then
            vim.notify(
              "vue_ls requires TypeScript in the project. Install it with your package manager (for example, `npm install --save-dev typescript`).",
              vim.log.levels.ERROR
            )
            return
          end

          return vim.lsp.rpc.start({ "vue-language-server", "--stdio", "--tsdk=" .. typescript_lib }, dispatchers)
        end,
      },
      tailwindcss = {
        filetypes = {
          "html",
          "typescriptreact",
          "javascriptreact",
          "vue",
        },
      },
      clangd = {
        filetypes = {
          "c",
          "cpp",
          "objc",
          "objcpp",
        },
      },
      pyright = {},
      gopls = {},
      jdtls = {},
      roslyn_ls = {},
    },
  },
}
