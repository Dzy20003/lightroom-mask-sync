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

-- hints.txt lines:   <filename>[#k] <x> <y>
-- k is the 1-based index of the object mask in the reference frame (the order the
-- masks appear in the Masking panel). Two subjects = two lines per photo.
local function addHint(store, key, k, x, y)
  local list = store[key]
  if not list then list = {} store[key] = list end
  list[k] = { x, y }
end

local function parseHints()
  local path = LrPathUtils.child(_PLUGIN.path, 'hints.txt')
  local hints = { byLeaf = {}, byBase = {}, offset = nil, objects = 0 }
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
            local name, k = parts[1]:match('^(.-)#(%d+)$')
            if not name then name, k = parts[1], 1 end
            k = tonumber(k) or 1
            addHint(hints.byLeaf, name, k, x, y)
            addHint(hints.byBase, (name:gsub('%.[^%.]+$', '')), k, x, y)
            if k > hints.objects then hints.objects = k end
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

  -- Every object mask of the reference (primary) photo, one line each, in panel order.
  local ref = catalog:getTargetPhoto()
  local refNote = 'refpoint.txt: target photo has no object mask'
  if ref then
    local pname = tostring(ref:getFormattedMetadata('fileName'))
    local groups = ref:getDevelopSettings().MaskGroupBasedCorrections
    local out = { pname }
    for _, corr in ipairs(groups or {}) do
      -- Object components first; a correction with no object component may still
      -- carry a painted brush group, whose dab centroid is a usable SAM seed.
      local emitted = false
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
          out[#out + 1] = string.format('%s %s %s', a or '0.5', b or '0.5', bbox)
          emitted = true
        end
      end
      if not emitted then
        for _, m in ipairs(corr.CorrectionMasks or {}) do
          if m.What == 'Mask/Aggregate' then
            local sx, sy, cnt, minx, miny, maxx, maxy = 0, 0, 0, 1, 1, 0, 0
            for _, child in ipairs(m.Masks or {}) do
              for _, dab in ipairs(child.Dabs or {}) do
                local dx, dy = tostring(dab):match('^d%s*([%d%.%-]+)%s*([%d%.%-]+)$')
                if dx then
                  dx, dy = tonumber(dx), tonumber(dy)
                  if dx >= 0 and dx <= 1 and dy >= 0 and dy <= 1 then
                    sx, sy, cnt = sx + dx, sy + dy, cnt + 1
                    if dx < minx then minx = dx end
                    if dy < miny then miny = dy end
                    if dx > maxx then maxx = dx end
                    if dy > maxy then maxy = dy end
                  end
                end
              end
            end
            if cnt > 0 then
              local bbox = string.format('%.4f,%.4f,%.4f,%.4f', minx, miny, maxx, maxy)
              out[#out + 1] = string.format('%.6f %.6f %s', sx / cnt, sy / cnt, bbox)
              emitted = true
            end
          end
        end
      end
      if not emitted then
        -- LR re-saves brush children as a BrushTable, so Masks can be absent.
        -- The correction's own reference point is still inside the mask.
        local hasAgg = false
        for _, m in ipairs(corr.CorrectionMasks or {}) do
          if m.What == 'Mask/Aggregate' then hasAgg = true end
        end
        local rx, ry = tonumber(corr.CorrectionReferenceX), tonumber(corr.CorrectionReferenceY)
        if hasAgg and rx and ry then
          out[#out + 1] = string.format('%.6f %.6f ', rx, ry)
          emitted = true
        end
      end
    end
    local rf = io.open(LrPathUtils.child(frames, 'refpoint.txt'), 'wb')
    if rf then rf:write(table.concat(out, '\n') .. '\n') rf:close() end
    local n = #out - 1
    if n > 0 then refNote = ('refpoint.txt: %s  %d object mask(s)'):format(pname, n) end
  end

  return done, #photos, skipped, refNote
end

-- Read hints.txt, rewrite every mask component per target photo, then let LR recompute.
function M.writeHints(catalog, ref, photos)
  local hints = parseHints()
  if not hints then return 'hints.txt not found in: ' .. tostring(_PLUGIN.path) end

  local refGroups = ref:getDevelopSettings().MaskGroupBasedCorrections
  if not refGroups then return 'Reference frame has no mask.' end

  -- One subject per OBJECT COMPONENT, not per correction: a single correction can
  -- hold several object components (蒙版 1 = 对象 1 + 对象 2, each with its own
  -- ReferencePoint). Indexing per correction would collapse them onto one point.
  -- Same iteration order as exportFrames, so k matches the refpoint.txt line.
  local refObjs, subjects = {}, 0
  for ci, corr in ipairs(refGroups) do
    for mi, m in ipairs(corr.CorrectionMasks or {}) do
      if m.What == 'Mask/Image' and tonumber(m.MaskSubType) == 0 then
        local a, b = tostring(m.ReferencePoint or ''):match('([%d%.%-]+)%s+([%d%.%-]+)')
        refObjs[#refObjs + 1] = {
          k = #refObjs + 1, ci = ci, mi = mi,
          x = tonumber(a) or 0.5, y = tonumber(b) or 0.5,
        }
      end
    end
  end
  subjects = #refObjs
  local refName = ref:getFormattedMetadata('fileName')

  local lines, applied, missing, total = {}, 0, 0, 0
  for _, photo in ipairs(photos) do
    local leaf = LrPathUtils.leafName(photo:getRawMetadata('path'))
    local base = LrPathUtils.removeExtension(leaf)
    local perObj = hints.byLeaf[leaf] or hints.byBase[base]

    if photo ~= ref then total = total + 1 end
    if photo == ref then
      lines[#lines + 1] = ('%s  [reference frame, skipped]'):format(leaf)
    elseif not perObj and not hints.offset then
      missing = missing + 1
      lines[#lines + 1] = ('%s  skipped: no coordinates'):format(leaf)
    else
      local groups = deepcopy(refGroups)

      -- One delta per object component of the reference frame. A component with
      -- no hint keeps its hint (its digest is still cleared so LR re-derives it).
      local deltas, corrDelta = {}, {}
      for _, o in ipairs(refObjs) do
        local h = nil
        if perObj then
          h = perObj[o.k]
          -- single-subject hints may be written without the #k suffix
          if not h and subjects == 1 then h = perObj[1] end
        end
        local x, y = nil, nil
        if h then
          x, y = h[1], h[2]
        elseif hints.offset then
          x, y = o.x + hints.offset[1], o.y + hints.offset[2]
        end
        if x and y and not (x <= 0 or x >= 1 or y <= 0 or y >= 1) then
          local d = { dx = x - o.x, dy = y - o.y, x = x, y = y }
          deltas[o.ci] = deltas[o.ci] or {}
          deltas[o.ci][o.mi] = d
          if not corrDelta[o.ci] then corrDelta[o.ci] = d end
        end
      end

      local touched, dabs, shifted = 0, 0, 0
      for ci, corr in ipairs(groups) do
        local cd = corrDelta[ci]
        if cd then
          local firstD = nil
          for mi, m in ipairs(corr.CorrectionMasks or {}) do
            local d = (deltas[ci] or {})[mi]
            -- brush / gradient components follow the first object of their own
            -- correction (they were drawn together with it)
            local u = d or cd
            if m.What == 'Mask/Image' and tonumber(m.MaskSubType) == 0 then
              if d then
                m.ReferencePoint = string.format('%.6f %.6f', d.x, d.y)
                m.Origin = nil
                dabs = dabs + shiftGesture(m.Gesture, d.dx, d.dy)
                shifted = shifted + 1
                if not firstD then firstD = d end
              end
            else
              dabs = dabs + shiftGesture(m.Gesture, u.dx, u.dy)
              if type(m.Dabs) == 'table' then dabs = dabs + shiftDabs(m.Dabs, u.dx, u.dy) end
              if type(m.Left) == 'number' then m.Left = m.Left + u.dx end
              if type(m.Right) == 'number' then m.Right = m.Right + u.dx end
              if type(m.Top) == 'number' then m.Top = m.Top + u.dy end
              if type(m.Bottom) == 'number' then m.Bottom = m.Bottom + u.dy end
              if type(m.X) == 'number' then m.X = m.X + u.dx end
              if type(m.Y) == 'number' then m.Y = m.Y + u.dy end
            end
            m.MaskDigest, m.InputDigest, m.LocalInputDigest = nil, nil, nil
            m.MaskActive = true
            touched = touched + 1
          end
          if firstD then
            corr.CorrectionReferenceX = firstD.x
            corr.CorrectionReferenceY = firstD.y
          end
        end
      end

      if shifted == 0 then
        missing = missing + 1
        lines[#lines + 1] = ('%s  skipped: no usable coordinates'):format(leaf)
      else
        local wok, werr = LrTasks.pcall(function()
          catalog:withWriteAccessDo('MaskHint write', function()
            photo:applyDevelopSettings({ MaskGroupBasedCorrections = groups }, 'MaskHint write', true)
          end, { timeout = 300 })
        end)
        if wok then
          applied = applied + 1
          lines[#lines + 1] = ('%s  -> %d/%d objects, components=%d dabs=%d'):format(leaf, shifted, subjects, touched, dabs)
          M.log(('wrote %s -> %d/%d objects components=%d dabs=%d'):format(leaf, shifted, subjects, touched, dabs))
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

-- ------------------------------------------------------------------ brush mode
-- paint.txt: <photo>#<k> then strokes as "r <radius>" + "d <x> <y>".
-- Written by masks_to_dabs.py from the SAM masks. A brush mask is pure geometry:
-- Lightroom renders it deterministically, no AI re-detection.
function M.readPaint()
  local path = LrPathUtils.child(_PLUGIN.path, 'paint.txt')
  local fh = io.open(path, 'r')
  if not fh then return nil end
  local byLeaf, byBase, entries = {}, {}, 0
  local cur = nil
  for line in fh:lines() do
    line = line:gsub('^%s+', ''):gsub('%s+$', '')
    if line ~= '' and line:sub(1, 1) ~= '#' then
      local name, k = line:match('^(%S+)#(%d+)')
      if name then
        k = tonumber(k)
        cur = {}
        byLeaf[name] = byLeaf[name] or {}
        byLeaf[name][k] = cur
        local base = name:gsub('%.[^%.]+$', '')
        byBase[base] = byBase[base] or {}
        byBase[base][k] = cur
        entries = entries + 1
      else
        local r = line:match('^r%s+([%d%.%-]+)')
        if r and cur then
          cur[#cur + 1] = { r = tonumber(r), dabs = {} }
        else
          local x, y = line:match('^d%s+([%d%.%-]+)%s+([%d%.%-]+)')
          local last = cur and cur[#cur]
          if x and last then
            last.dabs[#last.dabs + 1] = string.format('d %.6f %.6f', tonumber(x), tonumber(y))
          end
        end
      end
    end
  end
  fh:close()
  return { byLeaf = byLeaf, byBase = byBase, entries = entries }
end

local function _hex4() return string.format('%04x', math.random(0, 0xffff)) end
local function _newMaskId()
  return string.format('%s%s-%s-%s-%s-%s%s%s', _hex4(), _hex4(), _hex4(), _hex4(), _hex4(), _hex4(), _hex4(), _hex4())
end
local function _newSyncId()
  local t = {}
  for i = 1, 8 do t[i] = _hex4() end
  return table.concat(t):upper()
end

-- One Mask/Aggregate holding every stroke as a Mask/Paint child (Lightroom's own
-- layout: Aggregate -> Masks -> Paint -> Dabs).
local function _paintGroup(strokes, label)
  local items = {}
  for _, s in ipairs(strokes) do
    local dabs = {}
    for _, d in ipairs(s.dabs) do dabs[#dabs + 1] = d end
    items[#items + 1] = {
      What = 'Mask/Paint',
      MaskActive = true,
      MaskBlendMode = 0,
      MaskID = _newMaskId(),
      MaskInverted = false,
      MaskSyncID = _newSyncId(),
      MaskValue = 1,
      Radius = s.r,
      Flow = 1,
      CenterWeight = 0.9,
      Dabs = dabs,
    }
  end
  return {
    What = 'Mask/Aggregate',
    MaskActive = true,
    MaskName = label,
    MaskBlendMode = 0,
    MaskInverted = false,
    MaskSyncID = _newSyncId(),
    MaskValue = 1,
    MaskID = _newMaskId(),
    Masks = items,
  }
end

-- Replace each object-bearing correction's components with SAM-shaped brush
-- geometry. A correction that had N object components gets the strokes of all
-- N subjects merged into one Aggregate. Correction-level settings are untouched.
function M.writePaint(catalog, ref, photos)
  local paint = M.readPaint()
  if not paint then return nil end
  local refGroups = ref:getDevelopSettings().MaskGroupBasedCorrections
  if not refGroups then return 'Reference frame has no mask.' end

  local refObjs = {}
  for ci, corr in ipairs(refGroups) do
    local hasImage = false
    for _, m in ipairs(corr.CorrectionMasks or {}) do
      if m.What == 'Mask/Image' and tonumber(m.MaskSubType) == 0 then
        hasImage = true
        refObjs[#refObjs + 1] = { k = #refObjs + 1, ci = ci }
      end
    end
    if not hasImage then
      for _, m in ipairs(corr.CorrectionMasks or {}) do
        if m.What == 'Mask/Aggregate' then
          refObjs[#refObjs + 1] = { k = #refObjs + 1, ci = ci }
        end
      end
    end
  end

  local lines, applied, missing, total = {}, 0, 0, 0
  for _, photo in ipairs(photos) do
    local leaf = LrPathUtils.leafName(photo:getRawMetadata('path'))
    local base = LrPathUtils.removeExtension(leaf)
    local perObj = paint.byLeaf[leaf] or paint.byBase[base]
    if photo ~= ref then total = total + 1 end
    if photo == ref then
      lines[#lines + 1] = ('%s  [reference frame, kept]'):format(leaf)
    elseif not perObj then
      missing = missing + 1
      lines[#lines + 1] = ('%s  skipped: no paint data'):format(leaf)
    else
      local groups = deepcopy(refGroups)
      local done, nStrokes, nDabs = 0, 0, 0
      for ci, corr in ipairs(groups) do
        local strokes = {}
        for _, o in ipairs(refObjs) do
          if o.ci == ci and perObj[o.k] then
            for _, s in ipairs(perObj[o.k]) do strokes[#strokes + 1] = s end
          end
        end
        if #strokes > 0 then
          corr.CorrectionMasks = { _paintGroup(strokes, ('画笔 %d'):format(ci)) }
          corr.InputDigest = nil
          corr.LocalInputDigest = nil
          local d1 = strokes[1].dabs[1]
          if d1 then
            local ax, ay = d1:match('^d%s+([%d%.%-]+)%s+([%d%.%-]+)')
            if ax then
              corr.CorrectionReferenceX = tonumber(ax)
              corr.CorrectionReferenceY = tonumber(ay)
            end
          end
          done = done + 1
          for _, s in ipairs(strokes) do
            nStrokes = nStrokes + 1
            nDabs = nDabs + #s.dabs
          end
        end
      end

      if done == 0 then
        missing = missing + 1
        lines[#lines + 1] = ('%s  skipped: no strokes'):format(leaf)
      else
        local wok, werr = LrTasks.pcall(function()
          catalog:withWriteAccessDo('MaskHint paint', function()
            photo:applyDevelopSettings({ MaskGroupBasedCorrections = groups }, 'MaskHint paint', true)
          end, { timeout = 300 })
        end)
        if wok then
          applied = applied + 1
          lines[#lines + 1] = ('%s  -> %d groups, %d strokes, %d dabs'):format(leaf, done, nStrokes, nDabs)
          M.log(('wrote paint %s groups=%d strokes=%d dabs=%d'):format(leaf, done, nStrokes, nDabs))
        else
          lines[#lines + 1] = ('%s  FAILED: %s'):format(leaf, tostring(werr))
          M.log('FAILED paint ' .. tostring(werr))
        end
      end
    end
  end

  local aiNote = 'AI update: not run'
  if applied > 0 then
    local aok, aerr = LrTasks.pcall(function()
      catalog:withWriteAccessDo('MaskHint paint refresh', function()
        catalog:updateAISettings()
      end, { timeout = 900 })
    end)
    aiNote = 'paint refresh: ' .. (aok and 'ok' or ('FAILED: ' .. tostring(aerr)))
  end

  local txt = table.concat(lines, '\n')
  local fh = io.open(M.OUT, 'wb')
  if fh then fh:write(txt .. '\n') fh:close() end

  local head = ('brush mode: applied %d of %d targets\n%s'):format(applied, total, aiNote)
  if missing > 0 then
    head = head .. ('\nMISSING PAINT: %d photo(s)'):format(missing)
  end
  return head .. ('\n\n%s\n\nlog: %s'):format(txt, M.OUT)
end

return M
