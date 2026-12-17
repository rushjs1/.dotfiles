return {
  "nvim-tree/nvim-tree.lua",
  dependencies = "nvim-tree/nvim-web-devicons",
  config = function()
    local nvimtree = require("nvim-tree")
    local keymap = vim.keymap

    vim.g.loaded_netrw = 1
    vim.g.loaded_netrwPlugin = 1

    vim.cmd([[ highlight NvimTreeIndentMarker guifg=#3FC5FF]])

    nvimtree.setup({
      on_attach = function(bufnr)
        local api = require("nvim-tree.api")
        api.map.on_attach.default(bufnr)

        local function open_external()
          local node = api.tree.get_node_under_cursor()
          if not node then
            return
          end

          if vim.fn.executable("code") == 0 then
            local _, err = vim.ui.open(vim.uri_from_fname(node.absolute_path))
            if err then
              vim.notify(err, vim.log.levels.ERROR)
            end
            return
          end

          vim.system({ "code", node.absolute_path }, { detach = true }, vim.schedule_wrap(function(result)
            if result.code ~= 0 then
              vim.notify("VS Code exited with code " .. result.code, vim.log.levels.ERROR)
            end
          end))
        end

        local opts = { buffer = bufnr, desc = "Open in VS Code or default app" }
        keymap.set("n", "<S-CR>", open_external, opts)
        keymap.set("n", "<leader><CR>", open_external, opts)
      end,
      renderer = {
        icons = {
          glyphs = {
            folder = {
              --[[ arrow_closed = "",
              arrow_open = "", ]]
            },
          },
        },
      },
      view = {
        width = 30,
      },
      actions = {
        open_file = {
          resize_window = false,
          window_picker = {
            enable = false,
          },
        },
      },
      filters = {
        custom = { ".DS_Store" }
      },
      git = {
       -- ignore = false
      }
    })

    keymap.set("n", "<leader>e", "<cmd>NvimTreeToggle<CR>", { desc = "Toggle file explorer" })
  end
}

