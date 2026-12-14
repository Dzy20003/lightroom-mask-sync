-- UpdateAI.lua : trigger Lightroom's AI mask computation for the selected photos,
-- in its own write gate (separate from the settings write), and report whether
-- each mask ended up with a computed digest.
local LrApplication = import 'LrApplication'
local LrDialogs = import 'LrDialogs'
local LrTasks = import 'LrTasks'

local LOG = 'C:\\Users\\28013\\AppData\\Local\\Temp\\lrmask_ai.log'
local function log(s)
  local f = io.open(LOG, 'ab')
  if f then f:write(tostring(s) .. '\n') f:close() end
end

local function maskState(photo)
  local groups = photo:getDevelopSettings().MaskGroupBasedCorrections
  local obj, done, total = 0, 0, 0
  for _, corr in ipairs(groups or {}) do
    for _, m in ipairs(corr.CorrectionMasks or {}) do
      total = total + 1
      if m.MaskDigest then done = done + 1 end
      if m.What == 'Mask/Image' and tonumber(m.MaskSubType) == 0 then
        obj = obj + 1
      end
    end
  end
  return obj, done, total
end

LrTasks.startAsyncTask(function()
  local ok, msg = LrTasks.pcall(function()
    local catalog = LrApplication.activeCatalog()
    local photos = catalog:getTargetPhotos()
    if #photos == 0 then return 'Select the photos first.' end

    local before = {}
    for i, p in ipairs(photos) do
      local obj, done, total = maskState(p)
      before[i] = (done == total and total > 0)
      log(('before %s: objects=%d computed=%d/%d'):format(
        tostring(p:getFormattedMetadata('fileName')), obj, done, total))
    end

    local t0 = os.clock()
    local wok, werr = LrTasks.pcall(function()
      catalog:withWriteAccessDo('MaskHint update AI', function()
        -- no argument = every target (selected) photo
        catalog:updateAISettings()
      end, { timeout = 900 })
    end)
    local elapsed = os.clock() - t0
    log(('catalog:updateAISettings() ok=%s err=%s %.1fs'):format(tostring(wok), tostring(werr), elapsed))

    local lines, fixed = {}, 0
    for i, p in ipairs(photos) do
      local obj, done, total = maskState(p)
      local now = (done == total and total > 0)
      if now and not before[i] then fixed = fixed + 1 end
      lines[#lines + 1] = ('%s  objects=%d computed=%d/%d %s'):format(
        tostring(p:getFormattedMetadata('fileName')), obj, done, total,
        now and 'OK' or 'still pending')
    end

    return ('updateAISettings: %s  (%.1fs)\nnewly computed: %d of %d\n\n%s')
      :format(wok and 'ok' or ('FAILED: ' .. tostring(werr)), elapsed, fixed, #photos,
               table.concat(lines, '\n'))
  end)

  if ok then
    LrDialogs.message('MaskHint Pilot', msg, 'info')
  else
    log('ERROR ' .. tostring(msg))
    LrDialogs.message('MaskHint Pilot', 'ERROR:\n' .. tostring(msg), 'critical')
  end
end, 'MaskHint update AI')
