-- OneClick.lua : export frames -> run the SAM 2.1 tracker -> write hints -> let LR
-- recompute. One menu item for the whole job.
local LrApplication = import 'LrApplication'
local LrDialogs = import 'LrDialogs'
local LrPathUtils = import 'LrPathUtils'
local LrTasks = import 'LrTasks'
local LrProgressScope = import 'LrProgressScope'
local BREAD = 'C:\\Users\\28013\\AppData\\Local\\Temp\\lrmask_oneclick.txt'
local function bread(s)
  local f = io.open(BREAD, 'ab')
  if f then f:write(os.date('%H:%M:%S') .. '  ' .. tostring(s) .. '\n') f:close() end
end
bread('menu file loaded')

local coreOk, coreOrErr = LrTasks.pcall(function()
  return dofile(LrPathUtils.child(_PLUGIN.path, 'core.lua'))
end)
bread('core.lua load: ' .. tostring(coreOk) .. ' ' .. tostring(coreOrErr))
local core = coreOk and coreOrErr or nil

-- Mode selected by the wrapper menu files: 'auto' (蒙版同步) | 'one_mask' | 'multi_mask'.
local SYNC_MODE = _G.LRMASK_SYNC_MODE or 'auto'
_G.LRMASK_SYNC_MODE = nil

local PY = 'C:\\lrmask\\.venv\\Scripts\\python.exe'
local TRACK = 'C:\\lrmask\\track_frames.py'
local WRAPPER = 'C:\\lrmask\\run_track.cmd'
local STATUS = 'C:\\Users\\28013\\AppData\\Local\\Temp\\lrmask_track_status.txt'
local CONSOLE = 'C:\\Users\\28013\\AppData\\Local\\Temp\\lrmask_track_console.txt'

local function readStatus()
  local f = io.open(STATUS, 'r')
  if not f then return nil end
  local s = f:read('*a')
  f:close()
  return s
end

LrTasks.startAsyncTask(function()
  if type(core) ~= 'table' then
    LrDialogs.message('MaskHint Pilot',
      'core.lua failed to load:\n' .. tostring(coreOrErr) .. '\n\nsaved by ML', 'critical')
    return
  end
  -- Lightroom's own top-left progress bar: a short bar right away so the user
  -- knows the plug-in is running; core bumps it to 3/4 before updateAISettings
  -- and to 1 when the AI update is done.
  local progress = nil
  if LrProgressScope then
    local okScope, scope = LrTasks.pcall(function()
      return LrProgressScope { title = '蒙版同步' }
    end)
    if okScope and scope then
      progress = scope
      LrTasks.pcall(function() progress:setPortionComplete(0.02) end)
    end
  end
  core.PROGRESS = progress

  local ok, res = LrTasks.pcall(function()
    local catalog = LrApplication.activeCatalog()
    local ref = catalog:getTargetPhoto()
    local photos = catalog:getTargetPhotos()
    if not ref then return 'Select photos first.' end
    if #photos < 2 then return 'Select the reference frame plus at least one target.' end
    if #photos > 60 then return 'At most 60 photos per run.' end

    core.log('=== one-click ' .. os.date('%H:%M:%S') .. ' photos=' .. #photos)
    if not LrPathUtils or not io.open(PY, 'r') then
      -- io.open on an exe works; if it fails the venv is missing
    end
    local py = io.open(PY, 'r')
    if not py then return 'python not found: ' .. PY .. '\nthe venv may be missing' end
    py:close()

    -- 1) render frames + reference point
    local done, want, skipped, refNote = core.exportFrames(catalog, photos)
    core.log(('export %d/%d'):format(done, want))
    if done < 2 then
      local detail = refNote
      if #skipped > 0 then detail = table.concat(skipped, '\n') end
      return ('Only %d of %d frames rendered; aborting.\n\n%s\n\nlog: %s')
        :format(done, want, detail, core.LOG)
    end

    -- 2) run the tracker through the .cmd wrapper: LrTasks.execute does not
    --    reliably parse a quoted two-path command line.
    local t0 = os.clock()
    local f = io.open(STATUS, 'wb')
    if f then f:close() end           -- drop the stale status first
    local code = LrTasks.execute(WRAPPER)
    local secs = os.clock() - t0
    local status = readStatus() or '(no status file written)'
    if code ~= 0 then
      local cf = io.open(CONSOLE, 'r')
      if cf then
        local tail = cf:read('*a') or ''
        cf:close()
        status = status .. '\n--- console ---\n' .. tail:sub(-1200)
      end
    end
    core.log(('track exit=%s %.1fs %s'):format(tostring(code), secs, status))
    if code ~= 0 then
      return ('Tracker failed (exit %s) after %.1fs\n\n%s\n\nlog: %s')
        :format(tostring(code), secs, status, core.LOG)
    end

    -- 3) write.
    --    The two multi-object menus call writeObjectSync directly; 蒙版同步 lets
    --    writeObjectSync decide on its own: single subject -> old workflow (nil,
    --    falls through below), multi subject -> mirror the reference grouping.
    local paint = core.readPaint and core.readPaint() or nil
    local summary, mode
    local wantSync = SYNC_MODE == 'one_mask' or SYNC_MODE == 'multi_mask'
    if core.writeObjectSync and (wantSync or SYNC_MODE == 'auto') then
      local s = core.writeObjectSync(catalog, ref, photos, SYNC_MODE)
      if s then
        summary = s
        if wantSync then
          mode = (SYNC_MODE == 'one_mask') and 'multi-object sync (one mask)' or 'multi-object sync (per-object mask)'
        else
          mode = 'multi-object sync (mirror reference)'
        end
      elseif wantSync then
        return '参考帧没有对象识别蒙版（Mask/Image），无法执行这个多对象同步。'
      end
    end
    if not summary then
      if paint and paint.entries > 0 then
        mode = 'object seed (SAM shape)'
        summary = core.writeSeeds and core.writeSeeds(catalog, ref, photos)
        if not summary or summary:match('applied 0 of %d+ targets') then
          mode = 'brush (SAM shape)'
          summary = core.writePaint(catalog, ref, photos) or summary
        end
      else
        mode = 'object (ReferencePoint)'
        summary = core.writeHints(catalog, ref, photos)
      end
    end
    return ('frames: %d/%d   tracking: %.1fs   mode: %s\n\n%s\n\n%s')
      :format(done, want, secs, mode, status, summary)
  end)

  if progress then
    LrTasks.pcall(function() progress:setPortionComplete(1) end)
    LrTasks.pcall(function() progress:done() end)
  end
  core.PROGRESS = nil

  if ok then
    LrDialogs.message('MaskHint Pilot', res, 'info')
  else
    core.log('ERROR ' .. tostring(res))
    LrDialogs.message('MaskHint Pilot', 'ERROR:\n' .. tostring(res), 'critical')
  end
end, 'MaskHint one-click')