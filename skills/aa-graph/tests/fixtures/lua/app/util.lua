--- String helpers.
local M = {}

M.SEPARATOR = ","

--- Trim spaces at both ends.
function M.trim(s)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

function M.split(s)
  local out = {}
  for part in string.gmatch(M.trim(s), "[^,]+") do out[#out + 1] = part end
  return out
end

return M
