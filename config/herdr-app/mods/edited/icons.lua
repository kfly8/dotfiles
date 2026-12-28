-- Print the file icons of the person's Neovim, those of nvim-web-devicons, as JSON:
--
--   nvim --headless --cmd 'set eventignore=all' -c 'luafile icons.lua' -c 'qa!'
--
--   { icons: { <file name or extension in lower case>: [glyph, color] },
--     file: [glyph, color] of any other file, folder: the color of a folder }
--
-- The glyphs are of the Nerd Fonts. Without the plugin it fails.

local devicons = require('nvim-web-devicons')

local function pair(icon)
  return { icon.icon, icon.color }
end

local icons = {}
for name, icon in pairs(devicons.get_icons()) do
  -- The default icon is in the list as well, as number 1.
  if type(name) == 'string' then icons[name] = pair(icon) end
end

local folder = vim.api.nvim_get_hl(0, { name = 'Directory', link = false }).fg
io.write(vim.json.encode({
  icons = icons,
  file = pair(devicons.get_default_icon()),
  folder = folder and ('#%06x'):format(folder) or nil,
}))
