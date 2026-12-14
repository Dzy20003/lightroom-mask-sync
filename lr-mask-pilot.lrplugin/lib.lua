local LrPathUtils = import 'LrPathUtils'
local LrFileUtils = import 'LrFileUtils'

local M = {}

function M.outDir()
  local dir = LrPathUtils.child(_PLUGIN.path, 'out')
  LrFileUtils.createAllDirectories(dir)
  return dir
end

function M.stamp()
  return os.date('%Y%m%d_%H%M%S')
end

function M.serialize(v, indent)
  indent = indent or ''
  local t = type(v)
  if t == 'table' then
    local isArray = true
    local n = 0
    for k in pairs(v) do
      n = n + 1
      if type(k) ~= 'number' then isArray = false end
    end
    if isArray and n > 0 then
      local parts = {}
      for _, item in ipairs(v) do parts[#parts + 1] = M.serialize(item, indent .. '  ') end
      return '{\n' .. table.concat(parts, ',\n') .. '\n' .. indent .. '}'
    end
    local parts = {}
    for k, val in pairs(v) do
      parts[#parts + 1] = indent .. '  ' .. tostring(k) .. ' = ' .. M.serialize(val, indent .. '  ')
    end
    return '{\n' .. table.concat(parts, ',\n') .. '\n' .. indent .. '}'
  elseif t == 'string' then
    return string.format('%q', v)
  else
    return tostring(v)
  end
end

function M.deepcopy(v)
  if type(v) ~= 'table' then return v end
  local r = {}
  for k, val in pairs(v) do r[k] = M.deepcopy(val) end
  return r
end

function M.writeFile(path, text)
  local f, err = io.open(path, 'wb')
  if not f then return false, err end
  f:write(text)
  f:close()
  return true
end

return M
