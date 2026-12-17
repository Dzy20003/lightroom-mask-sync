-- core.lua : shared implementation for the three menu commands.
-- Returns a module table; menu files load it with dofile.
local LrFileUtils = import 'LrFileUtils'
local LrPathUtils = import 'LrPathUtils'
local LrTasks = import 'LrTasks'

local M = {}

-- Progress scope, created by OneClick.lua. No-op when absent.
M.PROGRESS = nil
local function _progress(v)
  local p = M.PROGRESS
  if p then pcall(function() p:setPortionComplete(v) end) end
end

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

-- ------------------------------------------------------------ crop geometry
-- Lightroom stores mask coordinates normalized to the ORIGINAL (uncropped)
-- image, while the exported frames the tracker sees are the CROPPED view.
-- Crop fields follow the model validated in Auto-Align against 93 LR crops:
--   X=(R-L)/2*W, Y=(B-T)/2*H, p=X c+Y s, q=-X s+Y c
-- The displayed crop is 2p x 2q centred at ((L+R)/2*W,(T+B)/2*H) and a point
-- on the display maps to source pixels as centre + R(angle)*(point - (p,q)).

local function _dimsOf(photo)
  local d = photo and photo.getRawMetadata and photo:getRawMetadata('dimensions') or nil
  if type(d) == 'table' then
    local w, h = tonumber(d.width), tonumber(d.height)
    if not (w and h) then w, h = tonumber(d[1]), tonumber(d[2]) end
    if w and h and w > 0 and h > 0 then return w, h end
  elseif type(d) == 'string' then
    local w, h = d:match('(%d+)%s*[xX]%s*(%d+)')
    if w then return tonumber(w), tonumber(h) end
  end
  return nil
end

local function _cropGeom(ds, W, H)
  if type(ds) ~= 'table' or not W or not H then return nil end
  local L, T = tonumber(ds.CropLeft), tonumber(ds.CropTop)
  local R, B = tonumber(ds.CropRight), tonumber(ds.CropBottom)
  if not (L and T and R and B) then return nil end
  if not (R > L and B > T) then return nil end
  local A = tonumber(ds.CropAngle or 0) or 0
  if math.abs(L) < 1e-9 and math.abs(T) < 1e-9
     and math.abs(R - 1) < 1e-9 and math.abs(B - 1) < 1e-9
     and math.abs(A) < 1e-9 then
    return nil  -- full frame: not cropped
  end
  local th = math.rad(A)
  local c, s = math.cos(th), math.sin(th)
  local X = (R - L) / 2 * W
  local Y = (B - T) / 2 * H
  local p = X * c + Y * s
  local q = -X * s + Y * c
  if not (p > 0 and q > 0) then return nil end
  return { W = W, H = H, cx = (L + R) / 2 * W, cy = (T + B) / 2 * H,
           p = p, q = q, c = c, s = s }
end

local function _cropOf(photo)
  -- LrTasks.pcall, NOT the Lua pcall: inside Lightroom's plug-in sandbox a bare
  -- pcall around photo:getDevelopSettings() fails, which silently returned nil
  -- and skipped the crop conversion for every photo.
  local ok, ds = LrTasks.pcall(function() return photo:getDevelopSettings() end)
  if not ok or type(ds) ~= 'table' then return nil end
  local W, H = _dimsOf(photo)
  return _cropGeom(ds, W, H)
end

-- original-image normalized -> displayed (cropped) normalized
local function _toDisplay(g, x, y)
  if not g then return x, y end
  local px, py = x * g.W - g.cx, y * g.H - g.cy
  local dx = px * g.c + py * g.s
  local dy = -px * g.s + py * g.c
  return (dx + g.p) / (2 * g.p), (dy + g.q) / (2 * g.q)
end

-- displayed (cropped) normalized -> original-image normalized
local function _fromDisplay(g, u, v)
  if not g then return u, v end
  local dx = u * 2 * g.p - g.p
  local dy = v * 2 * g.q - g.q
  local px = g.cx + dx * g.c - dy * g.s
  local py = g.cy + dx * g.s + dy * g.c
  return px / g.W, py / g.H
end

local function _convertStrokes(strokes, g)
  if not g or type(strokes) ~= 'table' then return strokes end
  for _, s in ipairs(strokes) do
    for i, d in ipairs(s.dabs or {}) do
      local x, y = tostring(d):match('^d%s+([%d%.%-]+)%s+([%d%.%-]+)')
      if x then
        local nx, ny = _fromDisplay(g, tonumber(x), tonumber(y))
        s.dabs[i] = string.format('d %.6f %.6f', nx, ny)
      end
    end
  end
  return strokes
end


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
    local refDS = ref:getDevelopSettings()
    local groups = refDS.MaskGroupBasedCorrections
    local refGeo = _cropGeom(refDS, _dimsOf(ref))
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
          if maxx > 0 then
            local bx1, by1 = _toDisplay(refGeo, minx, miny)
            local bx2, by2 = _toDisplay(refGeo, maxx, maxy)
            bbox = string.format('%.4f,%.4f,%.4f,%.4f',
              math.min(bx1, bx2), math.min(by1, by2), math.max(bx1, bx2), math.max(by1, by2))
          end
          local ptx, pty = _toDisplay(refGeo, tonumber(a) or 0.5, tonumber(b) or 0.5)
          out[#out + 1] = string.format('%.6f %.6f %s', ptx, pty, bbox)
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
              local bx1, by1 = _toDisplay(refGeo, minx, miny)
              local bx2, by2 = _toDisplay(refGeo, maxx, maxy)
              local bbox = string.format('%.4f,%.4f,%.4f,%.4f',
                math.min(bx1, bx2), math.min(by1, by2), math.max(bx1, bx2), math.max(by1, by2))
              local ptx, pty = _toDisplay(refGeo, sx / cnt, sy / cnt)
              out[#out + 1] = string.format('%.6f %.6f %s', ptx, pty, bbox)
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
          local ptx, pty = _toDisplay(refGeo, rx, ry)
          out[#out + 1] = string.format('%.6f %.6f ', ptx, pty)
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
    if perObj and photo ~= ref then
      local g = _cropOf(photo)
      if g then
        for _, h in pairs(perObj) do
          if h[1] and h[2] then h[1], h[2] = _fromDisplay(g, h[1], h[2]) end
        end
      end
    end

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
    _progress(0.75)
    local aok, aerr = LrTasks.pcall(function()
      catalog:withWriteAccessDo('MaskHint update AI', function()
        catalog:updateAISettings()
      end, { timeout = 900 })
    end)
    _progress(1)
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
    if perObj and photo ~= ref then
      local g = _cropOf(photo)
      if g then for _, strokes in pairs(perObj) do _convertStrokes(strokes, g) end end
    end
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
    _progress(0.75)
    local aok, aerr = LrTasks.pcall(function()
      catalog:withWriteAccessDo('MaskHint paint refresh', function()
        catalog:updateAISettings()
      end, { timeout = 900 })
    end)
    _progress(1)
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

-- --------------------------------------------------- object seed mode (v0.7.0)
-- The SAM selection is stored where Lightroom keeps the seed of its own object
-- mask: the Gesture brush of the Mask/Image component. The component stays
-- Mask/Image (MaskSubType 0) so LR re-runs object recognition on it and the user
-- can keep editing it as an object mask; only the seed shape comes from SAM.

local function _photoDims(photo)
  local d = photo and photo.getRawMetadata and photo:getRawMetadata('dimensions') or nil
  if type(d) == 'table' then
    local w, h = tonumber(d.width), tonumber(d.height)
    if not (w and h) then w, h = tonumber(d[1]), tonumber(d[2]) end
    if w and h and w > 0 and h > 0 then return w, h end
  elseif type(d) == 'string' then
    local w, h = d:match('(%d+)%s*[xX]%s*(%d+)')
    if w then return tonumber(w), tonumber(h) end
  end
  return nil
end

local function _seedGesture(strokes, base)
  local dabs = {}
  for _, s in ipairs(strokes) do
    dabs[#dabs + 1] = string.format('r %.6f', s.r)
    for _, d in ipairs(s.dabs) do dabs[#dabs + 1] = d end
  end
  local g = {
    What = 'Mask/Paint',
    BrushGestureInterpretation = 0,
    CenterWeight = 0,
    Flow = 1,
    MaskActive = true,
    MaskBlendMode = 0,
    MaskInverted = false,
    MaskValue = 1,
    Radius = 0,
    MaskID = _newMaskId(),
    MaskSyncID = _newSyncId(),
    Dabs = dabs,
  }
  if type(base) == 'table' then
    g.MaskID = base.MaskID or g.MaskID
    g.MaskSyncID = base.MaskSyncID or g.MaskSyncID
    if base.CenterWeight ~= nil then g.CenterWeight = base.CenterWeight end
    if base.BrushGestureInterpretation ~= nil then
      g.BrushGestureInterpretation = base.BrushGestureInterpretation
    end
  end
  return g
end

local function _seedPoint(strokes)
  for _, s in ipairs(strokes) do
    for _, d in ipairs(s.dabs) do
      local x, y = tostring(d):match('^d%s+([%d%.%-]+)%s+([%d%.%-]+)')
      if x then return tonumber(x), tonumber(y) end
    end
  end
end

-- Write the SAM shape as the seed gesture of LR's object masks, then let LR
-- recompute them. Falls back to nil when there is no paint data (caller keeps
-- the brush mode / point mode paths).
function M.writeSeeds(catalog, ref, photos)
  local paint = M.readPaint()
  if not paint or paint.entries == 0 then return nil end
  local hints = parseHints()
  local refGroups = ref:getDevelopSettings().MaskGroupBasedCorrections
  if not refGroups then return 'Reference frame has no mask.' end

  -- Subject order must match paint.txt (see exportFrames): the object components
  -- of a correction, or the correction's aggregate when it has no object component.
  local refObjs, tmpl = {}, nil
  for ci, corr in ipairs(refGroups) do
    local anyObj, anyAgg = false, false
    for mi, m in ipairs(corr.CorrectionMasks or {}) do
      if m.What == 'Mask/Image' and tonumber(m.MaskSubType) == 0 then
        refObjs[#refObjs + 1] = { k = #refObjs + 1, ci = ci, mi = mi }
        anyObj = true
        if not tmpl then tmpl = m end
      elseif m.What == 'Mask/Aggregate' then
        anyAgg = true
      end
    end
    if not anyObj then
      if anyAgg then
        refObjs[#refObjs + 1] = { k = #refObjs + 1, ci = ci }
      elseif tonumber(corr.CorrectionReferenceX) then
        refObjs[#refObjs + 1] = { k = #refObjs + 1, ci = ci }
      end
    end
  end

  local lines, applied, missing, total = {}, 0, 0, 0
  for _, photo in ipairs(photos) do
    local leaf = LrPathUtils.leafName(photo:getRawMetadata('path'))
    local base = LrPathUtils.removeExtension(leaf)
    local perObj = paint.byLeaf[leaf] or paint.byBase[base]
    local geo = _cropOf(photo)
    if perObj and geo then for _, strokes in pairs(perObj) do _convertStrokes(strokes, geo) end end
    local hObj = hints and (hints.byLeaf[leaf] or hints.byBase[base]) or nil
    if hObj and geo then
      for _, h in pairs(hObj) do
        if h[1] and h[2] then h[1], h[2] = _fromDisplay(geo, h[1], h[2]) end
      end
    end
    if photo ~= ref then total = total + 1 end
    if not perObj then
      missing = missing + 1
      lines[#lines + 1] = ('%s  skipped: no paint data'):format(leaf)
    else
      local W, H = _photoDims(photo)
      local groups = deepcopy(refGroups)
      local done, nDabs = 0, 0
      for ci, corr in ipairs(groups) do
        local subs = {}
        for _, o in ipairs(refObjs) do
          if o.ci == ci and perObj[o.k] and #perObj[o.k] > 0 then
            subs[#subs + 1] = { o = o, strokes = perObj[o.k] }
          end
        end
        if #subs > 0 then
          local anyObj = false
          for _, m in ipairs(corr.CorrectionMasks or {}) do
            if m.What == 'Mask/Image' and tonumber(m.MaskSubType) == 0 then anyObj = true end
          end
          if anyObj then
            -- replace the seed of every object component we have a shape for
            for _, sub in ipairs(subs) do
              local m = corr.CorrectionMasks[sub.o.mi]
              if m then
                m.Gesture = { _seedGesture(sub.strokes, m.Gesture and m.Gesture[1]) }
                local x, y = nil, nil
                local h = hObj and hObj[sub.o.k]
                if h and h[1] then x, y = h[1], h[2] end
                if not x then x, y = _seedPoint(sub.strokes) end
                if x then m.ReferencePoint = string.format('%.6f %.6f', x, y) end
                m.Origin = nil
                m.MaskDigest, m.InputDigest, m.LocalInputDigest = nil, nil, nil
                m.MaskActive = true
                done = done + 1
                for _, s in ipairs(sub.strokes) do nDabs = nDabs + #s.dabs end
              end
            end
          else
            -- brush-only correction: synthesize object components (one per subject)
            local newMasks = {}
            for _, sub in ipairs(subs) do
              local x, y = nil, nil
              local h = hObj and hObj[sub.o.k]
              if h and h[1] then x, y = h[1], h[2] end
              if not x then x, y = _seedPoint(sub.strokes) end
              local m = {
                What = 'Mask/Image',
                MaskActive = true,
                MaskBlendMode = 0,
                MaskInverted = false,
                MaskName = ('对象 %d'):format(sub.o.k),
                MaskSubType = 0,
                MaskValue = 1,
                MaskVersion = 1,
                ModelVersion = 234881976,
                MaskID = _newMaskId(),
                MaskSyncID = _newSyncId(),
                Gesture = { _seedGesture(sub.strokes) },
                ReferencePoint = string.format('%.6f %.6f', x or 0.5, y or 0.5),
              }
              if tmpl and tmpl.FullMaskSize then m.FullMaskSize = tmpl.FullMaskSize end
              if tmpl and tmpl.WholeImageArea then m.WholeImageArea = tmpl.WholeImageArea end
              if not m.FullMaskSize and W and H then
                m.FullMaskSize = ('%d,%d'):format(W, H)
                m.WholeImageArea = ('0/1,0/1,%d/1,%d/1'):format(H, W)
              end
              newMasks[#newMasks + 1] = m
              done = done + 1
              for _, s in ipairs(sub.strokes) do nDabs = nDabs + #s.dabs end
            end
            corr.CorrectionMasks = newMasks
          end
          corr.InputDigest, corr.LocalInputDigest = nil, nil
          local x, y = _seedPoint(subs[1].strokes)
          if x then corr.CorrectionReferenceX, corr.CorrectionReferenceY = x, y end
        end
      end

      if done == 0 then
        missing = missing + 1
        lines[#lines + 1] = ('%s  skipped: no object subject'):format(leaf)
      else
        local wok, werr = LrTasks.pcall(function()
          catalog:withWriteAccessDo('MaskHint seed', function()
            photo:applyDevelopSettings({ MaskGroupBasedCorrections = groups }, 'MaskHint seed', true)
          end, { timeout = 300 })
        end)
        if wok then
          applied = applied + 1
          lines[#lines + 1] = ('%s  -> %d object seed(s), %d dabs'):format(leaf, done, nDabs)
          M.log(('wrote seed %s objects=%d dabs=%d'):format(leaf, done, nDabs))
        else
          lines[#lines + 1] = ('%s  FAILED: %s'):format(leaf, tostring(werr))
          M.log('FAILED seed ' .. tostring(werr))
        end
      end
    end
  end

  local aiNote = 'AI update: not run'
  if applied > 0 then
    local t0 = os.clock()
    _progress(0.75)
    local aok, aerr = LrTasks.pcall(function()
      catalog:withWriteAccessDo('MaskHint seed update AI', function()
        catalog:updateAISettings()
      end, { timeout = 900 })
    end)
    _progress(1)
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

  local head = ('object seed mode: applied %d of %d targets\n%s'):format(applied, total, aiNote)
  if missing > 0 then
    head = head .. ('\nMISSING SEEDS: %d photo(s)'):format(missing)
  end
  return head .. ('\n\n%s\n\nlog: %s'):format(txt, M.OUT)
end

-- ------------------------------------------------ multi-object sync (v0.8.0)
-- mode: 'auto'       mirror the reference's grouping exactly (only object masks)
--       'one_mask'   every subject inside ONE correction (one mask, N objects)
--       'multi_mask' one correction per subject
-- Only object-recognition components (Mask/Image, MaskSubType 0) are used.
-- A target photo's OTHER corrections (gradients, brushes, ...) are left as they
-- already are on that photo; they are never copied from the reference.

local function _seedFromSource(comp, subj, strokes, h)
  if strokes and #strokes > 0 then
    comp.Gesture = { _seedGesture(strokes, comp.Gesture and comp.Gesture[1]) }
    -- ReferencePoint must be an INTERIOR point (the tracker's distance-transform
    -- peak, hints.txt); a boundary dab makes LR's object detection latch onto a
    -- neighbouring branch / background patch instead of the subject.
    local x, y = nil, nil
    if h and h[1] and h[2] then x, y = h[1], h[2] end
    if not x then x, y = _seedPoint(strokes) end
    if x then comp.ReferencePoint = string.format('%.6f %.6f', x, y) end
    comp.Origin = nil
    comp.MaskActive = true
    comp.MaskDigest, comp.InputDigest, comp.LocalInputDigest = nil, nil, nil
    local nd = 0
    for _, s in ipairs(strokes) do nd = nd + #s.dabs end
    return 'seed', nd, x, y
  end
  if h and h[1] and h[2] then
    local x, y = h[1], h[2]
    if x > 0 and x < 1 and y > 0 and y < 1 then
      local dx, dy = x - subj.x, y - subj.y
      comp.ReferencePoint = string.format('%.6f %.6f', x, y)
      comp.Origin = nil
      shiftGesture(comp.Gesture, dx, dy)
      comp.MaskActive = true
      comp.MaskDigest, comp.InputDigest, comp.LocalInputDigest = nil, nil, nil
      return 'hint', 0, x, y
    end
  end
  return nil
end

function M.writeObjectSync(catalog, ref, photos, mode)
  local refGroups = ref:getDevelopSettings().MaskGroupBasedCorrections
  if not refGroups then return nil end

  -- Subjects: object-recognition components only.
  local subjs, objCis = {}, {}
  for ci, corr in ipairs(refGroups) do
    local has = false
    for mi, m in ipairs(corr.CorrectionMasks or {}) do
      if m.What == 'Mask/Image' and tonumber(m.MaskSubType) == 0 then
        has = true
        local a, b = tostring(m.ReferencePoint or ''):match('([%d%.%-]+)%s+([%d%.%-]+)')
        subjs[#subjs + 1] = {
          k = #subjs + 1, ci = ci, mi = mi, comp = m,
          x = tonumber(a) or 0.5, y = tonumber(b) or 0.5,
        }
      end
    end
    if has then objCis[#objCis + 1] = ci end
  end
  local n = #subjs
  if n == 0 then return nil end
  if mode == 'auto' and n == 1 then return nil end

  -- Plans: one plan = one output correction (template + member subjects).
  local plans = {}
  if mode == 'one_mask' then
    local members = {}
    for _, s in ipairs(subjs) do members[#members + 1] = s end
    plans[1] = { template = refGroups[objCis[1]], members = members }
  elseif mode == 'multi_mask' then
    for _, s in ipairs(subjs) do
      plans[#plans + 1] = { template = refGroups[s.ci], members = { s } }
    end
  else
    for _, ci in ipairs(objCis) do
      local members = {}
      for _, s in ipairs(subjs) do
        if s.ci == ci then members[#members + 1] = s end
      end
      plans[#plans + 1] = { template = refGroups[ci], members = members }
    end
  end
  for pi, plan in ipairs(plans) do
    plan.corrId = _newMaskId()
    plan.syncId = _newSyncId()
    plan.index = pi
  end

  local paint = M.readPaint()
  local hints = parseHints()
  local lines, applied, missing, total = {}, 0, 0, 0

  for _, photo in ipairs(photos) do
    if photo ~= ref then
      total = total + 1
      local leaf = LrPathUtils.leafName(photo:getRawMetadata('path'))
      local base = LrPathUtils.removeExtension(leaf)
      local perObj = paint and (paint.byLeaf[leaf] or paint.byBase[base]) or nil
      local hObj = hints and (hints.byLeaf[leaf] or hints.byBase[base]) or nil
      local geo = _cropOf(photo)
      if geo then
        if perObj then for _, strokes in pairs(perObj) do _convertStrokes(strokes, geo) end end
        if hObj then
          for _, h in pairs(hObj) do
            if h[1] and h[2] then h[1], h[2] = _fromDisplay(geo, h[1], h[2]) end
          end
        end
      end

      -- Keep the target's own non-object corrections untouched.
      local cur = photo:getDevelopSettings().MaskGroupBasedCorrections or {}
      local out = {}
      for _, corr in ipairs(cur) do
        local hasObj = false
        for _, m in ipairs(corr.CorrectionMasks or {}) do
          if m.What == 'Mask/Image' and tonumber(m.MaskSubType) == 0 then hasObj = true end
        end
        if not hasObj then out[#out + 1] = deepcopy(corr) end
      end

      local built, nObj, nDabs, nMissing = 0, 0, 0, 0
      for _, plan in ipairs(plans) do
        local corr = deepcopy(plan.template)
        local masks = {}
        local firstX, firstY = nil, nil
        for _, subj in ipairs(plan.members) do
          local m = deepcopy(subj.comp)
          local how, nd, x, y = _seedFromSource(m, subj, perObj and perObj[subj.k], hObj and hObj[subj.k])
          if how then
            masks[#masks + 1] = m
            nObj = nObj + 1
            nDabs = nDabs + (nd or 0)
            if not firstX and x then firstX, firstY = x, y end
          else
            nMissing = nMissing + 1
          end
        end
        if #masks > 0 then
          corr.CorrectionMasks = masks
          corr.InputDigest, corr.LocalInputDigest = nil, nil
          if firstX then
            corr.CorrectionReferenceX = firstX
            corr.CorrectionReferenceY = firstY
          end
          if mode == 'multi_mask' then
            corr.CorrectionID = plan.corrId
            corr.CorrectionSyncID = plan.syncId
            corr.CorrectionName = ('蒙版 %d'):format(#out + 1)
          end
          out[#out + 1] = corr
          built = built + 1
        end
      end

      if built == 0 then
        missing = missing + 1
        lines[#lines + 1] = ('%s  skipped: no usable subject data'):format(leaf)
      else
        local wok, werr = LrTasks.pcall(function()
          catalog:withWriteAccessDo('MaskHint objmulti', function()
            photo:applyDevelopSettings({ MaskGroupBasedCorrections = out }, 'MaskHint objmulti', true)
          end, { timeout = 300 })
        end)
        if wok then
          applied = applied + 1
          lines[#lines + 1] = ('%s  -> %d mask(s), %d object(s), %d dabs%s'):format(
            leaf, built, nObj, nDabs, nMissing > 0 and (' (' .. nMissing .. ' missing)') or '')
          M.log(('wrote objsync %s mode=%s masks=%d objects=%d dabs=%d'):format(
            leaf, mode, built, nObj, nDabs))
        else
          lines[#lines + 1] = ('%s  FAILED: %s'):format(leaf, tostring(werr))
          M.log('FAILED objsync ' .. tostring(werr))
        end
      end
    end
  end

  local aiNote = 'AI update: not run'
  if applied > 0 then
    local t0 = os.clock()
    _progress(0.75)
    local aok, aerr = LrTasks.pcall(function()
      catalog:withWriteAccessDo('MaskHint objmulti update AI', function()
        catalog:updateAISettings()
      end, { timeout = 900 })
    end)
    _progress(1)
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

  local head = ('object sync (%s): %d subjects, applied %d of %d targets\n%s'):format(
    mode, n, applied, total, aiNote)
  if missing > 0 then
    head = head .. ('\nMISSING: %d photo(s)'):format(missing)
  end
  return head .. ('\n\n%s\n\nlog: %s'):format(txt, M.OUT)
end

-- exposed for the offline crop-geometry tests
M._cropGeom = _cropGeom
M._toDisplay = _toDisplay
M._fromDisplay = _fromDisplay

return M
