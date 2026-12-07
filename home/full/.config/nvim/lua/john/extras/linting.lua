return {
  "mfussenegger/nvim-lint",
  opts = function(_, opts)
    opts.linters_by_ft.vue = { "eslint_d" }
    opts.linters_by_ft.php = { "phpcs" }
  end,
}
