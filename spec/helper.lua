-- Load an addon file the way the WoW client does: with (addonName, ns) as varargs.
local M = {}

function M.load(path, ns)
  ns = ns or {}
  -- Core/Outlook.lua loads near the top of the .toc, so every other file can count on ns.Outlook.
  if not ns.Outlook and path ~= "BetterAH/Core/Outlook.lua" then
    assert(loadfile("BetterAH/Core/Outlook.lua"))("BetterAH", ns)
  end
  -- Core/Slices.lua (#549) loads near the top too: the auction API reads full scans with it.
  if not ns.Slices and path ~= "BetterAH/Core/Slices.lua" then
    assert(loadfile("BetterAH/Core/Slices.lua"))("BetterAH", ns)
  end
  local chunk = assert(loadfile(path))
  chunk("BetterAH", ns)
  return ns
end

return M
