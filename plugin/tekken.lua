vim.api.nvim_create_user_command("TekkenToggle", function()
  require("tekken").toggle()
end, {})

vim.api.nvim_create_user_command("TekkenNext", function()
  require("tekken").next()
end, {})

vim.api.nvim_create_user_command("TekkenPrev", function()
  require("tekken").prev()
end, {})

vim.api.nvim_create_user_command("TekkenSync", function()
  require("tekken").sync()
end, {})
