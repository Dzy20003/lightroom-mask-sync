-- ExportFrames.lua : menu wrapper. Renders the selection to 1600px JPEGs and
-- records the reference photo's object-mask hint point.
local LrApplication = import 'LrApplication'
local LrDialogs = import 'LrDialogs'
local LrPathUtils = import 'LrPathUtils'
local LrTasks = import 'LrTasks'
local core = dofile(LrPathUtils.child(_PLUGIN.path, 'core.lua'))

LrTasks.startAsyncTask(function()
  local ok, res = LrTasks.pcall(function()
    local catalog = LrApplication.activeCatalog()
    local photos = catalog:getTargetPhotos()
    if #photos == 0 then return 'Select photos first.' end
    if #photos > 200 then return 'Too many photos selected.' end
    local done, want, skipped, refNote = core.exportFrames(catalog, photos)
    local msg = ('exported %d of %d frames\n%s\n\n%s'):format(done, want, core.FRAMES, refNote)
    if #skipped > 0 then msg = msg .. '\n\nskipped:\n' .. table.concat(skipped, '\n') end
    return msg
  end)
  if ok then
    LrDialogs.message('MaskHint Pilot', res, 'info')
  else
    core.log('ERROR ' .. tostring(res))
    LrDialogs.message('MaskHint Pilot', 'ERROR:\n' .. tostring(res), 'critical')
  end
end, 'MaskHint export')
