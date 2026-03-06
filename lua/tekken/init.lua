---@class TekkenConfig
---@field marks string
---@field border string|table
---@field title string
---@field title_pos "left"|"center"|"right"
---@field max_height integer
---@field max_width integer
---@field order "added"|"position"
---@field prune_missing boolean
---@field auto_sync boolean
---@field sync_events string[]
---@field keymaps table
---@field list_ratio number
---@field gap integer
---@field preview_context integer

---@class TekkenMarkItem
---@field bufnr integer
---@field name string
---@field lnum integer
---@field col integer
---@field text string

local M = {}

local defaults = {
  marks = "abcdefghijklmnopqrstuvwxyz",
  border = "rounded",
  title = " Tekken ",
  title_pos = "center",

  max_height = 18,
  max_width = 140,

  list_ratio = 0.42,
  gap = 2,
  preview_context = 12,

  order = "added",
  prune_missing = true,

  auto_sync = false,
  sync_events = { "BufEnter", "InsertLeave", "CursorHold" },

  keymaps = {
    close = { "q", "<Esc>" },
    select = { "<CR>" },
    split = { "<C-x>" },
    vsplit = { "<C-v>" },
    tab = { "<C-t>" },
    down = { "<C-n>" },
    up = { "<C-p>" },
  },
}

---@type TekkenConfig
M.config = vim.deepcopy(defaults)

local function allowed_marks_set()
  local set = {}
  for c in M.config.marks:gmatch(".") do
    set[c] = true
  end
  return set
end

---@param bufnr integer
---@return TekkenMarkItem[]
local function get_local_marks(bufnr)
  local allowed = allowed_marks_set()
  local list = vim.fn.getmarklist(bufnr) or {}
  local items = {}

  for _, m in ipairs(list) do
    local mark = m.mark
    local ch = mark:sub(2, 2)
    if allowed[ch] then
      local pos = m.pos
      local mark_buf = pos[1]
      if not mark_buf or mark_buf == 0 then
        mark_buf = bufnr
      end

      local lnum, col = pos[2], pos[3]
      if lnum and lnum > 0 and vim.api.nvim_buf_is_valid(mark_buf) then
        local line = vim.api.nvim_buf_get_lines(mark_buf, lnum - 1, lnum, false)[1] or ""
        line = line:gsub("\t", "  ")
        table.insert(items, {
          bufnr = mark_buf,
          name = ch,
          lnum = lnum,
          col = col,
          text = line,
        })
      end
    end
  end

  table.sort(items, function(a, b)
    if a.lnum == b.lnum then
      return a.col < b.col
    end
    return a.lnum < b.lnum
  end)

  return items
end

---@param item TekkenMarkItem
---@param how string|nil
local function open_item(item, how)
  if not item then
    return
  end

  how = how or "current"

  if how == "split" then
    vim.cmd("split")
  elseif how == "vsplit" then
    vim.cmd("vsplit")
  elseif how == "tab" then
    vim.cmd("tabnew")
  end

  if item.bufnr and vim.api.nvim_buf_is_valid(item.bufnr) then
    if vim.api.nvim_get_current_buf() ~= item.bufnr then
      vim.api.nvim_set_current_buf(item.bufnr)
    end
  end

  vim.api.nvim_win_set_cursor(0, { item.lnum, math.max((item.col or 1) - 1, 0) })
end

---@param items TekkenMarkItem[]
local function sort_by_position(items)
  table.sort(items, function(a, b)
    if a.lnum == b.lnum then
      return a.col < b.col
    end
    return a.lnum < b.lnum
  end)
  return items
end

---@param bufnr integer|nil
---@return TekkenMarkItem[]
function M.sync(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()

  if vim.bo[bufnr].buftype ~= "" then
    return {}
  end

  local now = get_local_marks(bufnr)

  if M.config.order == "position" then
    return sort_by_position(now)
  end

  local list = vim.b[bufnr].tekken_list
  if type(list) ~= "table" then
    list = sort_by_position(now)
    vim.b[bufnr].tekken_list = list
    return list
  end

  local idx_by_name = {}
  for i, it in ipairs(list) do
    idx_by_name[it.name] = i
  end

  local present = {}
  for _, it in ipairs(now) do
    present[it.name] = true
    local i = idx_by_name[it.name]
    if i then
      list[i] = it
    else
      table.insert(list, it)
      idx_by_name[it.name] = #list
    end
  end

  if M.config.prune_missing then
    local pruned = {}
    for _, it in ipairs(list) do
      if present[it.name] then
        table.insert(pruned, it)
      end
    end
    list = pruned
    vim.b[bufnr].tekken_list = list
  end

  return list
end

---@param bufnr integer|nil
---@return TekkenMarkItem[]
function M.list(bufnr)
  return M.sync(bufnr)
end

---@param bufnr integer
---@param items TekkenMarkItem[]
---@param selected TekkenMarkItem
local function set_index_for_selected(bufnr, items, selected)
  if not selected then
    return
  end

  for i, it in ipairs(items) do
    if it.name == selected.name then
      vim.b[bufnr].tekken_index = i
      return
    end
  end
end

---@param delta integer
local function cycle(delta)
  local bufnr = vim.api.nvim_get_current_buf()
  local items = M.sync(bufnr)

  if #items == 0 then
    vim.notify("Tekken: no local marks (a-z) in this buffer", vim.log.levels.INFO)
    return
  end

  local idx = vim.b[bufnr].tekken_index or 1
  idx = ((idx - 1 + delta) % #items) + 1
  vim.b[bufnr].tekken_index = idx
  open_item(items[idx], "current")
end

function M.setup(opts)
  M.config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
  vim.api.nvim_set_hl(0, "TekkenSelection", { link = "Visual", default = true })
end

function M.toggle()
  local ui = require("tekken.ui")

  if ui.is_open() then
    ui.close()
    return
  end

  local bufnr = vim.api.nvim_get_current_buf()
  local items = M.list(bufnr)

  ui.open(items, M.config, bufnr, function(selected, how)
    if not selected then
      return
    end
    set_index_for_selected(bufnr, items, selected)
    open_item(selected, how)
  end)
end

function M.next()
  cycle(1)
end

function M.prev()
  cycle(-1)
end

return M
