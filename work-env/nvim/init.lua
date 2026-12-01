vim.g.mapleader = " "

local opt = vim.opt
opt.number = true
opt.relativenumber = true
opt.signcolumn = "yes"
opt.wrap = false
opt.ignorecase = true
opt.smartcase = true
opt.splitright = true
opt.splitbelow = true
opt.scrolloff = 8
opt.tabstop = 2
opt.shiftwidth = 2
opt.expandtab = true
opt.completeopt = { "menuone", "noselect", "popup" }

local map = vim.keymap.set
map("i", "jk", "<Esc>", { desc = "Exit insert mode" })
map("n", "<leader>cc", "<Cmd>nohlsearch<CR>", { desc = "Clear search highlights" })
map("n", "<leader>w", "<Cmd>write<CR>", { desc = "Save file" })
map("n", "<leader>sv", "<C-w>v", { desc = "Split vertically" })
map("n", "<leader>sh", "<C-w>s", { desc = "Split horizontally" })
map("n", "<leader>se", "<C-w>=", { desc = "Resize splits evenly" })
map("n", "<leader>sx", "<Cmd>close<CR>", { desc = "Close split" })
map("n", "<leader>to", "<Cmd>tabnew<CR>", { desc = "Open tab" })
map("n", "<leader>tq", "<Cmd>tabclose<CR>", { desc = "Close tab" })
map("n", "<leader>tn", "<Cmd>tabnext<CR>", { desc = "Next tab" })
map("n", "<leader>tp", "<Cmd>tabprevious<CR>", { desc = "Previous tab" })

vim.api.nvim_create_autocmd("LspAttach", {
  callback = function(event)
    local client = vim.lsp.get_client_by_id(event.data.client_id)
    if client and client:supports_method("textDocument/completion", event.buf) then
      vim.lsp.completion.enable(true, client.id, event.buf, { autotrigger = true })
    end
  end,
})

if pcall(require, "plenary") and pcall(require, "telescope") then
  map("n", "<leader>p", "<Cmd>Telescope find_files<CR>", { desc = "Find files" })
  map("n", "<leader>ff", "<Cmd>Telescope live_grep<CR>", { desc = "Search project text" })
  map("n", "<leader>fc", "<Cmd>Telescope grep_string<CR>", { desc = "Search for word under cursor" })
  map("n", "<leader>fb", "<Cmd>Telescope buffers<CR>", { desc = "Find open buffers" })
end

local has_gitsigns, gitsigns = pcall(require, "gitsigns")
if has_gitsigns then
  gitsigns.setup({
    on_attach = function(bufnr)
      map("n", "]h", "<Cmd>Gitsigns nav_hunk next<CR>", { buffer = bufnr, desc = "Next Git hunk" })
      map("n", "[h", "<Cmd>Gitsigns nav_hunk prev<CR>", { buffer = bufnr, desc = "Previous Git hunk" })
      map("n", "<leader>hp", "<Cmd>Gitsigns preview_hunk<CR>", { buffer = bufnr, desc = "Preview Git hunk" })
      map("n", "<leader>hs", "<Cmd>Gitsigns stage_hunk<CR>", { buffer = bufnr, desc = "Stage Git hunk" })
      map("n", "<leader>hb", "<Cmd>Gitsigns blame_line<CR>", { buffer = bufnr, desc = "Blame current line" })
    end,
  })
end
