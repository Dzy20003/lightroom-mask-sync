-- core.lua : shared implementation for the three menu commands.
-- Returns a module table; menu files load it with dofile.
local LrFileUtils = import 'LrFileUtils'
local LrPathUtils = import 'LrPathUtils'
local LrTasks = import 'LrTasks'

local M = {}

M.FRAMES = 'C:\\Users\\28013\\AppData\\Local\\Temp\\lrmask_frames'
M.LOG = 'C:\\Users\\28013\\AppData\\Local\\Temp\\lrmask.log'
M.OUT = 'C:\\Users\\28013\\AppData\\Local\\Temp\\lrmask_write.txt'
M.REPORT = 'C:\\Users\\28013\\AppData\\Local\\Temp\\lrmask_frames\\hints.report.json'

function M.log(s)
  local f = io.open(M.LOG, 'ab')
  if f then f:write(tostring(s) .. '\n') f:close() end
end

local function deepcopy(v)
  if type(v) ~= 'table' then return v end
  local r = {}
  for k, val in pairs(v) do r[k] = deepcopy(val) end
  return r
end

local function parseHints()
  local path = LrPathUtils.child(_PLUGIN.path, 'hints.txt')
  local hints = { byLeaf = {}, byBase = {}, offset = nil }
  local fh = io.open(path, 'r')
  if not fh then return nil end
  for line in fh:lines() do
    line = line:gsub('^%s+', ''):gsub('%s+$', '')
    if line ~= '' and line:sub(1, 1) ~= '#' then
      local parts = {}
      for tok in line:gmatch('%S+') do parts[#parts + 1] = tok end
      if #parts >= 3 then
        local x, y = tonumber(parts[2]), tonumber(parts[3])
        if x and y then
          if parts[1] == 'offset' then
            hints.offset = { x, y }
          else
            local v = { x, y }
            hints.byLeaf[parts[1]] = v
            hints.byBase[(parts[1]:gsub('%.[^%.]+$', ''))] = v
          end
        end
      end
    end
  end
  fh:close()
  return hints
end
M.parseHints = parseHints

-- Shift every "cmd x y" entry of a Dabs list. "r 0.021313" (radius) has one number.
local function shiftDabs(dabs, dx, dy)
  local n = 0
  for i, dab in ipairs(dabs) do
    local cmd, a, b = tostring(dab):match('^(%a+)%s*([%d%.%-]+)%s*([%d%.%-]+)$')
    if cmd and a and b then
      dabs[i] = string.format('%s %.6f %.6f', cmd, tonumber(a) + dx, tonumber(b) + dy)
      n = n + 1
    end
  end
  return n
end

local function shiftGesture(gesture, dx, dy)
  local n = 0
  if type(gesture) ~= 'table' then return n end
  for _, item in ipairs(gesture) do
    if type(item) == 'table' and type(item.Dabs) == 'table' then
      n = n + shiftDabs(item.Dabs, dx, dy)
    end
  end
  return n
end

-- Render the selection to 1600px JPEGs and record the reference hint point.
function M.exportFrames(catalog, photos)
  local frames = M.FRAMES
  if LrFileUtils.exists(frames) then LrFileUtils.delete(frames) end
  LrFileUtils.createAllDirectories(frames)

  local manifest = {}
  local done = 0

  -- Proper export, not photo:requestJpegThumbnail. The thumbnail API returned a
  -- blank white 5568x3712 JPEG for several photos in this catalog (mean 255,
  -- std 0), which silently poisoned the tracker downstream.
  local exportError = nil
  local okExport, errExport = LrTasks.pcall(function()
    local LrExportSession = import 'LrExportSession'
    local session = LrExportSession({
      photosToExport = photos,
      exportSettings = {
        LR_format = 'JPEG',
        LR_jpeg_quality = 0.92,
        LR_export_colorSpace = 'sRGB',
        LR_export_bitDepth = 8,
        LR_export_destinationType = 'specificFolder',
        LR_export_destinationPathPrefix = frames,
        LR_export_useSubfolder = false,
        LR_resizeType = 'longEdge',
        LR_size_longEdge = 1600,
        LR_collisionHandling = 'overwrite',
      },
    })
    session:doExportOnCurrentTask()
  end)
  if not okExport then
    exportError = tostring(errExport)
    M.log('export session failed: ' .. exportError)
  end

  -- The export names files after the photo, but do not assume the exact token
  -- expansion: match whatever actually landed on disk.
  -- NOTE: directoryEntries returns an ITERATOR, not a table.
  local onDisk = {}
  for entry in LrFileUtils.directoryEntries(frames) do
    local leaf = LrPathUtils.leafName(tostring(entry))
    if leaf:lower():match('%.jpe?g$') then onDisk[#onDisk + 1] = leaf end
  end

  local function findOnDisk(base)
    local pattern = base:lower():gsub('[%^%$%(%)%%%.%[%]%*%+%-%?]', '%%%0')
    for _, leaf in ipairs(onDisk) do
      if leaf:lower():match('^' .. pattern .. '%.') then return leaf end
    end
    return nil
  end

  local skipped = {}
  for i, photo in ipairs(photos) do
    local name = tostring(photo:getFormattedMetadata('fileName'))
    local base = name:gsub('%.[^%.]+$', '')
    local leaf = findOnDisk(base)
    local size = 0
    local target = leaf and LrPathUtils.child(frames, leaf) or nil
    if target then
      local fh = io.open(target, 'rb')
      if fh then
        fh:seek('end')
        size = fh:seek()
        fh:close()
      end
    end
    if size > 20000 then
      done = done + 1
      manifest[#manifest + 1] = string.format('%s\t%s', leaf, name)
    else
      local why = exportError or 'missing or blank export'
      skipped[#skipped + 1] = string.format('%s (%s)', name, why)
      manifest[#manifest + 1] = string.format('SKIP\t%s\t%s', name, why)
      M.log('export skip: ' .. name .. ' ' .. why)
    end
  end

  local mf = io.open(LrPathUtils.child(frames, 'manifest.txt'), 'wb')
  if mf then mf:write(table.concat(manifest, '\n') .. '\n') mf:close() end
  -- reference (primary) photo's object-mask hint
  local ref = catalog:getTargetPhoto()
  local refNote = 'refpoint.txt: target photo has no object mask'
  if ref then
    local pname = tostring(ref:getFormattedMetadata('fileName'))
    local groups = ref:getDevelopSettings().MaskGroupBasedCorrections
    for _, corr in ipairs(groups or {}) do
      for _, m in ipairs(corr.CorrectionMasks or {}) do
        if m.What == 'Mask/Image' and tonumber(m.MaskSubType) == 0 and m.ReferencePoint then
          local a, b = tostring(m.ReferencePoint):match('([%d%.%-]+)%s+([%d%.%-]+)')
          local minx, miny, maxx, maxy = 1, 1, 0, 0
          for _, item in ipairs(m.Gesture or {}) do
            for _, dab in ipairs(item.Dabs or {}) do
              local dx, dy = tostring(dab):match('^%a+%s*([%d%.%-]+)%s*([%d%.%-]+)$')
              if dx then
                dx, dy = tonumber(dx), tonumber(dy)
                -- only 0..1 fractions are real positions; anything else (radius,
                -- pressure, a stray token) would poison the bbox.
                if not (dx >= 0 and dx <= 1 and dy >= 0 and dy <= 1) then dx = nil end
              end
              if dx then
                if dx < minx then minx = dx end
                if dy < miny then miny = dy end
                if dx > maxx then maxx = dx end
                if dy > maxy then maxy = dy end
              end
            end
          end
          local bbox = ''
          if maxx > 0 then bbox = string.format('%.4f,%.4f,%.4f,%.4f', minx, miny, maxx, maxy) end
          local rf = io.open(LrPathUtils.child(frames, 'refpoint.txt'), 'wb')
          if rf then
            rf:write(string.format('%s\n%s %s\n%s\n', pname, a or '0.5', b or '0.5', bbox))
            rf:close()
          end
          refNote = ('refpoint.txt: %s  %s'):format(pname, tostring(m.ReferencePoint))
          break
        end
      end
    end
  end

  return done, #photos, skipped, refNote
end

-- Read hints.txt, rewrite every mask component per target photo, then let LR recompute.
function M.writeHints(catalog, ref, photos)
  local hints = parseHints()
  if not hints then return 'hints.txt not found in: ' .. tostring(_PLUGIN.path) end

  local refGroups = ref:getDevelopSettings().MaskGroupBasedCorrections
  if not refGroups then return 'Reference frame has no mask.' end

  local rx, ry = 0.5, 0.5
  for _, corr in ipairs(refGroups) do
    for _, m in ipairs(corr.CorrectionMasks or {}) do
      if m.What == 'Mask/Image' and tonumber(m.MaskSubType) == 0 and m.ReferencePoint then
        local a, b = tostring(m.ReferencePoint):match('([%d%.%-]+)%s+([%d%.%-]+)')
        if a then rx, ry = tonumber(a), tonumber(b) end
      end
    end
  end
  local refName = ref:getFormattedMetadata('fileName')

  local lines, applied, missing, total = {}, 0, 0, 0
  for _, photo in ipairs(photos) do
    local leaf = LrPathUtils.leafName(photo:getRawMetadata('path'))
    local base = LrPathUtils.removeExtension(leaf)
    local xy = hints.byLeaf[leaf] or hints.byBase[base]

    if photo ~= ref then total = total + 1 end
    if photo == ref then
      lines[#lines + 1] = ('%s  [reference frame, skipped]'):format(leaf)
    elseif not (xy or hints.offset) then
      missing = missing + 1
      lines[#lines + 1] = ('%s  skipped: no coordinates'):format(leaf)
    else
      local x, y
      if xy then x, y = xy[1], xy[2]
      else x, y = rx + hints.offset[1], ry + hints.offset[2] end

      if x <= 0 or x >= 1 or y <= 0 or y >= 1 then
        lines[#lines + 1] = ('%s  skipped: out of range (%.4f, %.4f)'):format(leaf, x, y)
      else
        local groups = deepcopy(refGroups)
        local touched, dabs = 0, 0
        for _, corr in ipairs(groups) do
          local comps = corr.CorrectionMasks or {}
          local dx, dy, hasObj = 0, 0, false
          for _, m in ipairs(comps) do
            if m.What == 'Mask/Image' and tonumber(m.MaskSubType) == 0 then
              local ox, oy = rx, ry
              if m.ReferencePoint then
                local a, b = tostring(m.ReferencePoint):match('([%d%.%-]+)%s+([%d%.%-]+)')
                if a then ox, oy = tonumber(a), tonumber(b) end
              end
              dx, dy = x - ox, y - oy
              hasObj = true
            end
          end
          if hasObj then
            for _, m in ipairs(comps) do
              if m.What == 'Mask/Image' and tonumber(m.MaskSubType) == 0 then
                m.ReferencePoint = string.format('%.6f %.6f', x, y)
                m.Origin = nil
                dabs = dabs + shiftGesture(m.Gesture, dx, dy)
              else
                dabs = dabs + shiftGesture(m.Gesture, dx, dy)
                if type(m.Dabs) == 'table' then dabs = dabs + shiftDabs(m.Dabs, dx, dy) end
                if type(m.Left) == 'number' then m.Left = m.Left + dx end
                if type(m.Right) == 'number' then m.Right = m.Right + dx end
                if type(m.Top) == 'number' then m.Top = m.Top + dy end
                if type(m.Bottom) == 'number' then m.Bottom = m.Bottom + dy end
                if type(m.X) == 'number' then m.X = m.X + dx end
                if type(m.Y) == 'number' then m.Y = m.Y + dy end
              end
              m.MaskDigest, m.InputDigest, m.LocalInputDigest = nil, nil, nil
              m.MaskActive = true
              touched = touched + 1
            end
            corr.CorrectionReferenceX = x
            corr.CorrectionReferenceY = y
          end
        end

        local wok, werr = LrTasks.pcall(function()
          catalog:withWriteAccessDo('MaskHint write', function()
            photo:applyDevelopSettings({ MaskGroupBasedCorrections = groups }, 'MaskHint write', true)
          end, { timeout = 300 })
        end)
        if wok then
          applied = applied + 1
          lines[#lines + 1] = ('%s  -> (%.4f, %.4f) components=%d dabs=%d'):format(leaf, x, y, touched, dabs)
          M.log(('wrote %s -> %.4f,%.4f components=%d dabs=%d'):format(leaf, x, y, touched, dabs))
        else
          lines[#lines + 1] = ('%s  FAILED: %s'):format(leaf, tostring(werr))
          M.log('FAILED ' .. tostring(werr))
        end
      end
    end
  end

  -- AI computation needs its OWN write gate, after the settings are committed.
  local aiNote = 'AI update: not run'
  if applied > 0 then
    local t0 = os.clock()
    local aok, aerr = LrTasks.pcall(function()
      catalog:withWriteAccessDo('MaskHint update AI', function()
        catalog:updateAISettings()
      end, { timeout = 900 })
    end)
    local secs = os.clock() - t0
    local computed, pending = 0, 0
    for _, photo in ipairs(photos) do
      local done, cnt = 0, 0
      for _, corr in ipairs(photo:getDevelopSettings().MaskGroupBasedCorrections or {}) do
        for _, m in ipairs(corr.CorrectionMasks or {}) do
          cnt = cnt + 1
          if m.MaskDigest then done = done + 1 end
        end
      end
      if cnt > 0 and done == cnt then computed = computed + 1 else pending = pending + 1 end
    end
    aiNote = ('AI update: %s in %.1fs | computed %d, pending %d'):format(
      aok and 'ok' or ('FAILED: ' .. tostring(aerr)), secs, computed, pending)
    M.log(aiNote)
  end

  local txt = table.concat(lines, '\n')
  local fh = io.open(M.OUT, 'wb')
  if fh then fh:write(txt .. '\n') fh:close() end

  local seed = nil
  local rp = io.open(LrPathUtils.child(M.FRAMES, 'refpoint.txt'), 'r')
  if rp then seed = rp:read('*l') rp:close() end

  local head = ('reference: %s\napplied: %d of %d targets\n%s'):format(refName, applied, total, aiNote)
  if seed and seed ~= refName then
    head = head .. ('\nNOTE: hints tracked from %s; every frame has its own coordinate.'):format(seed)
  end
  if missing > 0 then
    head = head .. ('\nMISSING COORDINATES: %d photo(s)'):format(missing)
  end
  return head .. ('\n\n%s\n\nlog: %s'):format(txt, M.OUT)
end

return M
