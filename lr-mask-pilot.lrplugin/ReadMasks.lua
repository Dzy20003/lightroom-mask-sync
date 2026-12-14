-- ReadMasks.lua : top-level script executed by LR when the menu item is clicked. Read-only.
local LrApplication = import 'LrApplication'
local LrDialogs = import 'LrDialogs'
local LrPathUtils = import 'LrPathUtils'
local LrTasks = import 'LrTasks'

local LOG = 'C:\\Users\\28013\\AppData\\Local\\Temp\\lrmask.log'

local function log(s)
  local f = io.open(LOG, 'ab')
  if f then f:write(tostring(s) .. '\n') f:close() end
end

local function ser(v, ind)
  ind = ind or ''
  if type(v) == 'table' then
    local parts = {}
    for k, val in pairs(v) do
      parts[#parts + 1] = ind .. '  ' .. tostring(k) .. ' = ' .. ser(val, ind .. '  ')
    end
    return '{\n' .. table.concat(parts, '\n') .. '\n' .. ind .. '}'
  elseif type(v) == 'string' then
    return string.format('%q', v)
  end
  return tostring(v)
end

log('--- read invoked ' .. os.date('%Y-%m-%d %H:%M:%S'))

LrTasks.startAsyncTask(function()
  local ok, res = LrTasks.pcall(function()
    local catalog = LrApplication.activeCatalog()
    local photo = catalog:getTargetPhoto()
    if not photo then
      log('no target photo')
      return 'Select one photo in Library first.'
    end
    local name = photo:getFormattedMetadata('fileName')
    log('photo: ' .. tostring(name))

    local groups = photo:getDevelopSettings().MaskGroupBasedCorrections
    local lines, count = {}, 0
    for i, corr in ipairs(groups or {}) do
      for j, m in ipairs(corr.CorrectionMasks or {}) do
        count = count + 1
        lines[#lines + 1] = string.format('%d.%d  %s  SubType=%s  Ref=%s  Origin=%s  Gesture=%s',
          i, j, tostring(m.What), tostring(m.MaskSubType), tostring(m.ReferencePoint),
          tostring(m.Origin), m.Gesture and 'yes' or 'no')
      end
    end
    log('masks: ' .. count)

    local path = 'C:\\Users\\28013\\AppData\\Local\\Temp\\lrmask_dump.lua'
    local fh, werr = io.open(path, 'wb')
    if fh then fh:write(ser(groups or {})) fh:close() log('dump ok')
    else log('dump failed: ' .. tostring(werr)) end

    return string.format('%s\nmasks: %d\n\n%s\n\ndump: %s',
      tostring(name), count, table.concat(lines, '\n'), path)
  end)

  if ok then
    LrDialogs.message('MaskHint Pilot', res, 'info')
  else
    log('ERROR ' .. tostring(res))
    LrDialogs.message('MaskHint Pilot', 'ERROR:\n' .. tostring(res), 'critical')
  end
end)
