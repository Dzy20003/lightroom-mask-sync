-- WriteHint.lua : menu wrapper. Uses the existing hints.txt (e.g. edited by hand).
local LrApplication = import 'LrApplication'
local LrDialogs = import 'LrDialogs'
local LrPathUtils = import 'LrPathUtils'
local LrTasks = import 'LrTasks'
local core = dofile(LrPathUtils.child(_PLUGIN.path, 'core.lua'))

LrTasks.startAsyncTask(function()
  local ok, res = LrTasks.pcall(function()
    local catalog = LrApplication.activeCatalog()
    local ref = catalog:getTargetPhoto()
    local photos = catalog:getTargetPhotos()
    if not ref then return 'Select photos first.' end
    if #photos < 2 then return 'Select the reference frame plus at least one target.' end
    if #photos > 20 then return 'At most 20 photos per run.' end
    return core.writeHints(catalog, ref, photos)
  end)
  if ok then
    LrDialogs.message('MaskHint Pilot', res, 'info')
  else
    core.log('ERROR ' .. tostring(res))
    LrDialogs.message('MaskHint Pilot', 'ERROR:\n' .. tostring(res), 'critical')
  end
end, 'MaskHint write')
