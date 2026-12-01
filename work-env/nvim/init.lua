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
map("n", "x", '"_x', { desc = "Delete character without copying" })
map("n", "J", "<C-d>zz", { desc = "Half page down and center" })
map("n", "K", "<C-u>zz", { desc = "Half page up and center" })
map("n", "G", "Gzz", { desc = "Jump to end of file and center" })
map("v", "J", ":m '>+1<CR>gv=gv", { desc = "Move selection down" })
map("v", "K", ":m '<-2<CR>gv=gv", { desc = "Move selection up" })
map("n", "<leader>+", "<C-a>", { desc = "Increment number" })
map("n", "<leader>-", "<C-x>", { desc = "Decrement number" })
map("v", "m", "<Esc>", { desc = "Exit visual mode" })
map("n", "r", "<C-r>", { desc = "Redo" })
map("n", "E", "ea", { desc = "Append at end of word" })
map("n", "<leader>tt", "<C-w>s<Cmd>terminal<CR><Cmd>resize 10<CR>A", { desc = "Open terminal below" })
map("n", "<leader>vt", "<C-w>v<Cmd>terminal<CR><Cmd>vertical resize 50<CR>A", { desc = "Open terminal to the right" })

local has_telescope = pcall(require, "plenary") and pcall(require, "telescope")

vim.api.nvim_create_autocmd("LspAttach", {
  callback = function(event)
    local client = vim.lsp.get_client_by_id(event.data.client_id)
    if client and client:supports_method("textDocument/completion", event.buf) then
      vim.lsp.completion.enable(true, client.id, event.buf, { autotrigger = true })
    end
    map("n", "gr", vim.lsp.buf.references, { buffer = event.buf, desc = "List references" })
    map("n", "gD", vim.lsp.buf.declaration, { buffer = event.buf, desc = "Go to declaration" })
    map("n", "gd", vim.lsp.buf.definition, { buffer = event.buf, desc = "Go to definition" })
    map("n", "gi", vim.lsp.buf.implementation, { buffer = event.buf, desc = "Go to implementation" })
    map({ "n", "v" }, "<leader>ca", vim.lsp.buf.code_action, { buffer = event.buf, desc = "Code actions" })
    map("n", "<leader>rn", vim.lsp.buf.rename, { buffer = event.buf, desc = "Rename symbol" })
    map("n", "<leader>d", vim.diagnostic.open_float, { buffer = event.buf, desc = "Show line diagnostics" })
    map("n", "hd", vim.lsp.buf.hover, { buffer = event.buf, desc = "Show documentation" })
    if has_telescope then
      map("n", "gtr", "<Cmd>Telescope lsp_references<CR>", { buffer = event.buf, desc = "Find references" })
      map("n", "gti", "<Cmd>Telescope lsp_implementations<CR>", { buffer = event.buf, desc = "Find implementations" })
      map("n", "gtd", "<Cmd>Telescope lsp_type_definitions<CR>", { buffer = event.buf, desc = "Find type definitions" })
      map("n", "<leader>td", "<Cmd>Telescope diagnostics bufnr=0<CR>", { buffer = event.buf, desc = "Show buffer diagnostics" })
    end
    if vim.fn.has("nvim-0.12") == 1 then
      map("n", "<leader>rs", "<Cmd>lsp restart<CR>", { buffer = event.buf, desc = "Restart LSP" })
    end
  end,
})

if has_telescope then
  map("n", "<leader>p", "<Cmd>Telescope find_files<CR>", { desc = "Find files" })
  map("n", "<leader>ff", "<Cmd>Telescope live_grep<CR>", { desc = "Search project text" })
  map("n", "<leader>fc", "<Cmd>Telescope grep_string<CR>", { desc = "Search for word under cursor" })
  map("n", "<leader>fb", "<Cmd>Telescope buffers<CR>", { desc = "Find open buffers" })
  map("n", "<leader>ht", "<Cmd>Telescope help_tags<CR>", { desc = "Find help tags" })
  map("n", "<leader>fr", "<Cmd>Telescope oldfiles<CR>", { desc = "Find recent files" })
  map("n", "<leader>td", "<Cmd>Telescope diagnostics<CR>", { desc = "Show diagnostics" })
  map("n", "<leader>r", "<Cmd>Telescope lsp_references<CR>", { desc = "Find references" })
  map("n", "<leader>/", "<Cmd>Telescope current_buffer_fuzzy_find theme=dropdown previewer=false winblend=10<CR>", { desc = "Search current file" })
end

local has_gitsigns, gitsigns = pcall(require, "gitsigns")
if has_gitsigns then
  gitsigns.setup({
    on_attach = function(bufnr)
      map("n", "]h", "<Cmd>Gitsigns nav_hunk next<CR>", { buffer = bufnr, desc = "Next Git hunk" })
      map("n", "[h", "<Cmd>Gitsigns nav_hunk prev<CR>", { buffer = bufnr, desc = "Previous Git hunk" })
      map("n", "<leader>hp", "<Cmd>Gitsigns preview_hunk<CR>", { buffer = bufnr, desc = "Preview Git hunk" })
      map("n", "<leader>hs", "<Cmd>Gitsigns stage_hunk<CR>", { buffer = bufnr, desc = "Stage Git hunk" })
      map("n", "<leader>hr", "<Cmd>Gitsigns reset_hunk<CR>", { buffer = bufnr, desc = "Reset Git hunk" })
      map("v", "<leader>hs", function()
        gitsigns.stage_hunk({ vim.fn.line("."), vim.fn.line("v") })
      end, { buffer = bufnr, desc = "Stage selected lines" })
      map("v", "<leader>hr", function()
        gitsigns.reset_hunk({ vim.fn.line("."), vim.fn.line("v") })
      end, { buffer = bufnr, desc = "Reset selected lines" })
      map("n", "<leader>hS", "<Cmd>Gitsigns stage_buffer<CR>", { buffer = bufnr, desc = "Stage file" })
      map("n", "<leader>hR", "<Cmd>Gitsigns reset_buffer<CR>", { buffer = bufnr, desc = "Reset file" })
      map("n", "<leader>hb", function()
        gitsigns.blame_line({ full = true })
      end, { buffer = bufnr, desc = "Blame current line" })
      map("n", "<leader>hB", "<Cmd>Gitsigns toggle_current_line_blame<CR>", { buffer = bufnr, desc = "Toggle inline blame" })
      map("n", "<leader>dt", "<Cmd>Gitsigns diffthis<CR>", { buffer = bufnr, desc = "Diff against index" })
      map("n", "<leader>hD", function()
        gitsigns.diffthis("~")
      end, { buffer = bufnr, desc = "Diff against previous commit" })
      map({ "o", "x" }, "ih", ":<C-U>Gitsigns select_hunk<CR>", { buffer = bufnr, desc = "Select Git hunk" })
    end,
  })
end
