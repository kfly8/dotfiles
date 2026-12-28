-- Print the colors of the person's Neovim as JSON, for files in the way Neovim
-- itself highlights them:
--
--   env EDITED_FILES='...' nvim --headless --cmd 'set eventignore=all' -c 'luafile colors.lua' -c 'qa!'
--
--   EDITED_FILES  { root, files: [{ name, commit, lines }] }, where lines are the ones
--                 to highlight, like "1-20,45-60". Without a commit it is the file as it
--                 is now. Without this only the color scheme is printed.
--
--   { scheme: { fg, bg, dim, added, removed, addedText, removedText, syntax: { keyword, ... } },
--     styles: [{ fg, bold, italic }],
--     files: [{ <line>: [length, style, length, style, ...] }] }
--
-- Lengths are of JavaScript strings, with a tab as 4 spaces, and style 0 is plain.
--
-- Events are ignored, as plugins may do more than coloring when a file is opened,
-- like recording the time spent on it. So the text goes to a buffer without a name.

local TAB = 4
local MAX_COLUMN = 2000
local DEADLINE = vim.uv.hrtime() + 5e9

local function hex(n)
  return n and ('#%06x'):format(n) or nil
end

local function group(name)
  return vim.api.nvim_get_hl(0, { name = name, link = false })
end

local function first(attribute, ...)
  for _, name in ipairs({ ... }) do
    local value = group(name)[attribute]
    if value then return hex(value) end
  end
end

local function scheme()
  return {
    fg = first('fg', 'Normal'),
    bg = first('bg', 'Normal'),
    dim = first('fg', 'LineNr', 'NonText', 'Comment'),
    added = first('bg', 'DiffAdd'),
    removed = first('bg', 'DiffDelete'),
    addedText = first('fg', 'GitSignsAdd', 'diffAdded', 'Added'),
    removedText = first('fg', 'GitSignsDelete', 'diffRemoved', 'Removed'),
    syntax = {
      keyword = first('fg', '@keyword', 'Keyword', 'Statement'),
      string = first('fg', '@string', 'String'),
      ['string.escape'] = first('fg', '@string.escape', 'SpecialChar'),
      comment = first('fg', '@comment', 'Comment'),
      ['function'] = first('fg', '@function', 'Function'),
      type = first('fg', '@type', 'Type'),
      number = first('fg', '@number', 'Number'),
      constant = first('fg', '@constant', 'Constant'),
      boolean = first('fg', '@boolean', 'Boolean'),
      variable = first('fg', '@variable', 'Normal'),
      operator = first('fg', '@operator', 'Operator'),
      punctuation = first('fg', '@punctuation.bracket', 'Delimiter'),
      heading = first('fg', '@markup.heading', 'Title'),
      code = first('fg', '@markup.raw', 'String'),
      link = first('fg', '@markup.link', 'Underlined'),
      quote = first('fg', '@markup.quote', 'Comment'),
      list = first('fg', '@markup.list', 'Operator'),
    },
  }
end

local styles, known = {}, {}

local function style(name)
  if known[name] == nil then
    local hl = group(name)
    -- Without a color of its own a group does not change what is below it.
    known[name] = false
    if hl.fg then
      local key = ('%d %s %s'):format(hl.fg, hl.bold or false, hl.italic or false)
      if not known[key] then
        styles[#styles + 1] = { fg = hex(hl.fg), bold = hl.bold, italic = hl.italic }
        known[key] = #styles
      end
      known[name] = known[key]
    end
  end
  return known[name]
end

local function wanted(ranges, count)
  local lines = {}
  for from, to in (ranges or ''):gmatch('(%d+)-(%d+)') do
    for n = tonumber(from), math.min(tonumber(to), count) do lines[#lines + 1] = n end
  end
  return lines
end

-- line => byte => style
local function by_treesitter(buf, numbers, lines)
  local highlighter = vim.treesitter.highlighter.active[buf]
  if not highlighter then return end
  local painted = {}
  for _, n in ipairs(numbers) do painted[n] = {} end
  local captures = {}
  highlighter.tree:parse(true)
  highlighter.tree:for_each_tree(function(tree, language)
    local query = tree and highlighter:get_query(language:lang()):query()
    if not query then return end
    for id, node, metadata in query:iter_captures(tree:root(), buf, 0, -1) do
      local name = query.captures[id]
      local s = name:sub(1, 1) ~= '_' and style(('@%s.%s'):format(name, language:lang()))
      if s then
        local range = vim.treesitter.get_range(node, buf, metadata[id])
        local own = metadata[id] or {}
        captures[#captures + 1] = { range, s, tonumber(own.priority or metadata.priority) or 100, #captures }
      end
    end
  end)
  table.sort(captures, function(a, b)
    if a[3] ~= b[3] then return a[3] < b[3] end
    return a[4] < b[4]
  end)
  for _, capture in ipairs(captures) do
    local row, column, _, last_row, last_column = unpack(capture[1])
    for n = row + 1, last_row + 1 do
      if painted[n] then
        local from = n == row + 1 and column + 1 or 1
        local to = n == last_row + 1 and last_column or #lines[n]
        for i = from, math.min(to, MAX_COLUMN) do painted[n][i] = capture[2] end
      end
    end
  end
  return painted
end

local function by_syntax(numbers, lines)
  local painted = {}
  for _, n in ipairs(numbers) do
    if vim.uv.hrtime() > DEADLINE then break end
    painted[n] = {}
    for i = 1, math.min(#lines[n], MAX_COLUMN) do
      local id = vim.fn.synID(n, i, 1)
      painted[n][i] = id > 0 and style(vim.fn.synIDattr(id, 'name')) or nil
    end
  end
  return painted
end

local function runs(line, painted)
  local out = {}
  local ends = vim.str_utf_pos(line)
  for i, start in ipairs(ends) do
    local byte = line:byte(start)
    local width = byte == 9 and TAB or byte >= 0xf0 and 2 or 1
    local s = painted[start] or 0
    if out[#out] == s then out[#out - 1] = out[#out - 1] + width
    else
      out[#out + 1] = width
      out[#out + 1] = s
    end
    if i >= MAX_COLUMN then break end
  end
  return out
end

local function highlight(lines, ranges, file)
  local numbers = wanted(ranges, #lines)
  if #numbers == 0 then return vim.empty_dict() end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  local filetype = vim.filetype.match({ filename = file, buf = buf })
  if not filetype then return vim.empty_dict() end
  vim.o.eventignore = 'all,-FileType,-Syntax'
  vim.bo[buf].filetype = filetype
  vim.o.eventignore = 'all'
  -- Else the state at a line is guessed from a few lines above, and Pod taken for code.
  vim.cmd('syntax sync fromstart')
  local painted = by_treesitter(buf, numbers, lines) or by_syntax(numbers, lines)
  local out = vim.empty_dict()
  for n, line in pairs(painted) do out[tostring(n)] = runs(lines[n], line) end
  return out
end

local function split(text)
  return vim.split((text:gsub('\r\n', '\n'):gsub('\n$', ''):gsub('%z', ' ')), '\n', { plain = true })
end

local function content(root, file)
  if file.commit then
    local shown = vim.system({ 'git', '-C', root, 'show', file.commit .. ':' .. file.name }):wait()
    return shown.code == 0 and shown.stdout or nil
  end
  local handle = io.open(root .. '/' .. file.name, 'rb')
  local text = handle and handle:read('*a')
  if handle then handle:close() end
  return text
end

local result = { scheme = scheme() }
if vim.env.EDITED_FILES then
  local asked = vim.json.decode(vim.env.EDITED_FILES)
  result.files = {}
  for i, file in ipairs(asked.files) do
    local ok, lines = pcall(function()
      local text = file.lines ~= '' and vim.uv.hrtime() < DEADLINE and content(asked.root, file)
      return text and highlight(split(text), file.lines, file.name)
    end)
    result.files[i] = ok and lines or vim.empty_dict()
  end
  result.styles = styles
end
io.stdout:write(vim.json.encode(result), '\n')
