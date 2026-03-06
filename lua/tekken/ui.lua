local M = {}

local ns = vim.api.nvim_create_namespace("tekken")
local tekken_menu_id = 0

local state = {
  list_win = nil,
  list_buf = nil,
  preview_win = nil,
  preview_buf = nil,

  items = {},
  source_items = {},
  idx = 1,

  target_bufnr = nil,
  on_select = nil,
  config = nil,

  height = 12,
  closing = false,
  rendering = false,
}

local function clamp(n, lo, hi)
  if n < lo then
    return lo
  end
  if n > hi then
    return hi
  end
  return n
end

local function win_valid(win)
  return win and vim.api.nvim_win_is_valid(win)
end

local function buf_valid(buf)
  return buf and vim.api.nvim_buf_is_valid(buf)
end

local function deepcopy(x)
  return vim.deepcopy(x)
end

local function any_tekken_window_open()
  return win_valid(state.list_win) or win_valid(state.preview_win)
end

local function get_tekken_menu_name()
  tekken_menu_id = tekken_menu_id + 1
  return "__tekken-menu__" .. tekken_menu_id
end

local function safe_close_win(win)
  if win_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
end

local function safe_wipe_buf(buf)
  if buf_valid(buf) then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end
end

local function close()
  if state.closing then
    return
  end

  state.closing = true

  safe_close_win(state.list_win)
  safe_close_win(state.preview_win)
  safe_wipe_buf(state.list_buf)
  safe_wipe_buf(state.preview_buf)

  state.list_win = nil
  state.list_buf = nil
  state.preview_win = nil
  state.preview_buf = nil

  state.items = {}
  state.source_items = {}
  state.idx = 1

  state.target_bufnr = nil
  state.on_select = nil
  state.config = nil

  state.height = 12
  state.closing = false
  state.rendering = false
end

function M.is_open()
  return win_valid(state.list_win)
end

function M.close()
  close()
end

local function make_list_lines(items)
  if #items == 0 then
    return { "" }
  end

  local lines = {}
  for _, it in ipairs(items) do
    table.insert(lines, string.format("%s  %4d:%-3d  %s", it.name, it.lnum, it.col, it.text))
  end
  return lines
end

local function source_map()
  local map = {}
  for _, it in ipairs(state.source_items) do
    map[it.name] = deepcopy(it)
  end
  return map
end

local function parse_items_from_buffer()
  if not buf_valid(state.list_buf) then
    return {}
  end

  local lines = vim.api.nvim_buf_get_lines(state.list_buf, 0, -1, false)
  local map = source_map()
  local seen = {}
  local items = {}

  for _, line in ipairs(lines) do
    local name = line:match("^%s*([a-z])%s+%d+:%d+")
      or line:match("^%s*([a-z])%s")

    if name and map[name] and not seen[name] then
      seen[name] = true
      table.insert(items, deepcopy(map[name]))
    end
  end

  return items
end

local function write_list_lines()
  if not buf_valid(state.list_buf) then
    return
  end

  state.rendering = true
  vim.bo[state.list_buf].modifiable = true
  vim.api.nvim_buf_set_lines(state.list_buf, 0, -1, false, make_list_lines(state.items))
  vim.bo[state.list_buf].modifiable = true
  state.rendering = false
end

local function highlight_list_line()
  if not buf_valid(state.list_buf) then
    return
  end

  vim.api.nvim_buf_clear_namespace(state.list_buf, ns, 0, -1)

  if #state.items == 0 then
    return
  end

  local line = clamp(state.idx, 1, #state.items) - 1
  vim.api.nvim_buf_add_highlight(state.list_buf, ns, "TekkenSelection", line, 0, -1)
end

local function preview_title_for_buf(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return " Preview "
  end

  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" then
    return " Preview "
  end

  return (" %s "):format(vim.fn.fnamemodify(name, ":t"))
end

local function write_preview_lines(lines)
  if not buf_valid(state.preview_buf) then
    return
  end

  state.rendering = true
  vim.bo[state.preview_buf].modifiable = true
  vim.api.nvim_buf_set_lines(state.preview_buf, 0, -1, false, lines)
  vim.bo[state.preview_buf].modifiable = false
  state.rendering = false
end

local function render_preview()
  if not buf_valid(state.preview_buf) then
    return
  end

  local item = state.items[state.idx]
  if not item then
    write_preview_lines({ "" })
    return
  end

  local src_buf = item.bufnr or state.target_bufnr
  if not (src_buf and vim.api.nvim_buf_is_valid(src_buf)) then
    write_preview_lines({ "" })
    return
  end

  local ctx = (state.config and state.config.preview_context) or 8
  local total = vim.api.nvim_buf_line_count(src_buf)

  local center = clamp(item.lnum, 1, total)
  local start_lnum = clamp(center - ctx, 1, total)
  local end_lnum = clamp(center + ctx, 1, total)

  local raw = vim.api.nvim_buf_get_lines(src_buf, start_lnum - 1, end_lnum, false)
  local lines = {}

  for i, line in ipairs(raw) do
    local lnum = start_lnum + (i - 1)
    line = line:gsub("\t", "  ")
    table.insert(lines, string.format("%5d  %s", lnum, line))
  end

  write_preview_lines(lines)

  vim.api.nvim_buf_clear_namespace(state.preview_buf, ns, 0, -1)
  local hl_line = center - start_lnum
  if hl_line >= 0 and hl_line < #lines then
    vim.api.nvim_buf_add_highlight(state.preview_buf, ns, "TekkenSelection", hl_line, 0, -1)
  end

  if win_valid(state.preview_win) then
    local cur = clamp(hl_line + 1, 1, math.max(#lines, 1))
    pcall(vim.api.nvim_win_set_cursor, state.preview_win, { cur, 0 })

    local cfg = vim.api.nvim_win_get_config(state.preview_win)
    cfg.title = preview_title_for_buf(src_buf)
    cfg.title_pos = cfg.title_pos or "center"
    pcall(vim.api.nvim_win_set_config, state.preview_win, cfg)
  end
end

local function set_cursor(line)
  state.idx = clamp(line, 1, math.max(#state.items, 1))
  if win_valid(state.list_win) and #state.items > 0 then
    pcall(vim.api.nvim_win_set_cursor, state.list_win, { state.idx, 0 })
  end
end

local function sync_idx_from_cursor()
  if not win_valid(state.list_win) then
    return
  end

  if #state.items == 0 then
    state.idx = 1
    return
  end

  local row = vim.api.nvim_win_get_cursor(state.list_win)[1]
  state.idx = clamp(row, 1, #state.items)
end

local function refresh_preview_only()
  sync_idx_from_cursor()
  highlight_list_line()
  render_preview()
end

local function refresh_from_buffer_text()
  if state.rendering then
    return
  end

  state.items = parse_items_from_buffer()

  if #state.items == 0 then
    state.idx = 1
  else
    sync_idx_from_cursor()
  end

  highlight_list_line()
  render_preview()
end

local function delete_real_marks_not_in_items(saved_items)
  local keep = {}
  for _, it in ipairs(saved_items) do
    keep[it.name] = true
  end

  local touched = {}

  for _, it in ipairs(state.source_items) do
    if not keep[it.name] and it.bufnr and vim.api.nvim_buf_is_valid(it.bufnr) then
      touched[it.bufnr] = true
      vim.api.nvim_buf_call(it.bufnr, function()
        vim.cmd(("silent! delmarks %s"):format(it.name))
      end)
    end
  end

  return touched
end

local function save_edited_buffer()
  if not buf_valid(state.list_buf) then
    return
  end

  local saved_items = parse_items_from_buffer()
  local touched = delete_real_marks_not_in_items(saved_items)

  if state.target_bufnr and vim.api.nvim_buf_is_valid(state.target_bufnr) then
    vim.b[state.target_bufnr].tekken_list = deepcopy(saved_items)
    touched[state.target_bufnr] = true
  end

  local tekken = require("tekken")
  for bufnr, _ in pairs(touched) do
    tekken.sync(bufnr)
  end

  state.items = tekken.list(state.target_bufnr)
  state.source_items = deepcopy(state.items)

  write_list_lines()

  if #state.items == 0 then
    state.idx = 1
  else
    set_cursor(clamp(state.idx, 1, #state.items))
  end

  highlight_list_line()
  render_preview()

  vim.bo[state.list_buf].modified = false
end

---@param items table
---@param config table
---@param target_bufnr integer
---@param on_select fun(item: table|nil, action: string|nil)
function M.open(items, config, target_bufnr, on_select)
  state.items = deepcopy(items or {})
  state.source_items = deepcopy(items or {})
  state.idx = 1
  state.config = config or {}
  state.target_bufnr = target_bufnr
  state.on_select = on_select
  state.closing = false
  state.rendering = false

  state.list_buf = vim.api.nvim_create_buf(false, true)
  if vim.api.nvim_buf_get_name(state.list_buf) == "" then
    vim.api.nvim_buf_set_name(state.list_buf, get_tekken_menu_name())
  end

  vim.bo[state.list_buf].buftype = "acwrite"
  vim.bo[state.list_buf].bufhidden = "wipe"
  vim.bo[state.list_buf].swapfile = false
  vim.bo[state.list_buf].modifiable = true
  vim.bo[state.list_buf].filetype = "tekken"

  state.preview_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[state.preview_buf].buftype = "nofile"
  vim.bo[state.preview_buf].bufhidden = "wipe"
  vim.bo[state.preview_buf].swapfile = false
  vim.bo[state.preview_buf].modifiable = false

  local src = (state.items[1] and state.items[1].bufnr) or target_bufnr
  if src and vim.api.nvim_buf_is_valid(src) then
    vim.bo[state.preview_buf].filetype = vim.bo[src].filetype
  end

  local ui = vim.api.nvim_list_uis()[1]
  local editor_w, editor_h = ui.width, ui.height

  local gap = config.gap or 2
  state.height = clamp(config.max_height or 18, 8, editor_h - 4)
  local height = state.height

  local total_w = math.min(config.max_width or 140, editor_w - 4)
  local list_ratio = config.list_ratio or 0.42
  local list_w = clamp(math.floor(total_w * list_ratio), 24, math.floor(total_w * 0.7))
  local preview_w = clamp(total_w - list_w - gap, 24, total_w)

  local combined_w = list_w + gap + preview_w
  local row = clamp(math.floor((editor_h - height) / 2), 0, editor_h - height - 1)
  local col = clamp(math.floor((editor_w - combined_w) / 2), 0, editor_w - combined_w - 1)

  state.list_win = vim.api.nvim_open_win(state.list_buf, true, {
    relative = "editor",
    row = row,
    col = col,
    width = list_w,
    height = height,
    style = "minimal",
    border = config.border or "rounded",
    title = config.title or " Tekken ",
    title_pos = config.title_pos or "center",
  })

  state.preview_win = vim.api.nvim_open_win(state.preview_buf, false, {
    relative = "editor",
    row = row,
    col = col + list_w + gap,
    width = preview_w,
    height = height,
    style = "minimal",
    border = config.border or "rounded",
    title = preview_title_for_buf(src),
    title_pos = "center",
  })

  for _, win in ipairs({ state.list_win, state.preview_win }) do
    vim.wo[win].wrap = false
    vim.wo[win].cursorline = false
    vim.wo[win].signcolumn = "no"
    vim.wo[win].foldcolumn = "0"
    vim.wo[win].relativenumber = false
  end

  vim.api.nvim_set_hl(0, "TekkenLineNr", { link = "Comment", default = true })

  vim.wo[state.list_win].number = true
  vim.wo[state.list_win].numberwidth = 3
  vim.wo[state.list_win].winhl = "LineNr:TekkenLineNr,CursorLineNr:TekkenLineNr"

  vim.wo[state.preview_win].number = false

  write_list_lines()
  highlight_list_line()
  render_preview()
  vim.bo[state.list_buf].modified = false

  local aug = vim.api.nvim_create_augroup(("TekkenUI_%d"):format(state.list_buf), { clear = true })

  vim.api.nvim_create_autocmd("CursorMoved", {
    group = aug,
    buffer = state.list_buf,
    callback = function()
      if not M.is_open() then
        return
      end
      refresh_preview_only()
    end,
  })

  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    group = aug,
    buffer = state.list_buf,
    callback = function()
      if not M.is_open() then
        return
      end
      refresh_from_buffer_text()
    end,
  })

  vim.api.nvim_create_autocmd("BufWriteCmd", {
    group = aug,
    buffer = state.list_buf,
    callback = function()
      save_edited_buffer()
    end,
  })

  vim.api.nvim_create_autocmd("WinClosed", {
    group = aug,
    pattern = "*",
    callback = function(args)
      if state.closing then
        return
      end

      local closed = tonumber(args.match)
      if closed == state.list_win or closed == state.preview_win then
        vim.schedule(function()
          if any_tekken_window_open() then
            M.close()
          end
        end)
      end
    end,
  })

  local function perform(action)
    local item = nil
    if #state.items > 0 then
      sync_idx_from_cursor()
      item = state.items[state.idx]
    end

    local cb = state.on_select
    close()

    if cb then
      cb(item, action)
    end
  end

  local function map(mode, lhs, rhs, opts)
    opts = opts or {}
    opts.buffer = state.list_buf
    opts.silent = true
    vim.keymap.set(mode, lhs, rhs, opts)
  end

  for _, k in ipairs((config.keymaps and config.keymaps.close) or { "q", "<Esc>" }) do
    map("n", k, function()
      vim.cmd("quit")
    end)
  end

  for _, k in ipairs((config.keymaps and config.keymaps.select) or { "<CR>" }) do
    map("n", k, function()
      perform("current")
    end)
  end

  for _, k in ipairs((config.keymaps and config.keymaps.vsplit) or { "<C-v>" }) do
    map("n", k, function()
      perform("vsplit")
    end)
  end

  for _, k in ipairs((config.keymaps and config.keymaps.split) or { "<C-x>" }) do
    map("n", k, function()
      perform("split")
    end)
  end

  for _, k in ipairs((config.keymaps and config.keymaps.tab) or { "<C-t>" }) do
    map("n", k, function()
      perform("tab")
    end)
  end

  for _, k in ipairs((config.keymaps and config.keymaps.down) or { "<C-n>" }) do
    map("n", k, function()
      if not win_valid(state.list_win) then
        return
      end
      local cur = vim.api.nvim_win_get_cursor(state.list_win)
      vim.api.nvim_win_set_cursor(state.list_win, { cur[1] + 1, 0 })
    end)
  end

  for _, k in ipairs((config.keymaps and config.keymaps.up) or { "<C-p>" }) do
    map("n", k, function()
      if not win_valid(state.list_win) then
        return
      end
      local cur = vim.api.nvim_win_get_cursor(state.list_win)
      vim.api.nvim_win_set_cursor(state.list_win, { math.max(cur[1] - 1, 1), 0 })
    end)
  end
end

return M
