-- SelfTest.lua : reports whether the shared module loads and every dependency is
-- where the one-click expects it. Reports instead of guessing.
local LrDialogs = import 'LrDialogs'
local LrPathUtils = import 'LrPathUtils'
local LrTasks = import 'LrTasks'
local LrApplication = import 'LrApplication'

local lines = {}

local function add(s) lines[#lines + 1] = tostring(s) end

add('plugin path: ' .. tostring(_PLUGIN and _PLUGIN.path))

local corePath = LrPathUtils.child(_PLUGIN.path, 'core.lua')
add('core.lua: ' .. tostring(corePath))
add('core.lua exists: ' .. tostring(import('LrFileUtils').exists(corePath)))

local core
local ok, err = LrTasks.pcall(function()
  core = dofile(corePath)
end)
if ok and type(core) == 'table' then
  add('dofile: ok, functions = ' .. tostring(core.exportFrames ~= nil) .. '/' .. tostring(core.writeHints ~= nil))
else
  add('dofile FAILED: ' .. tostring(err))
end

local PY = 'C:\\lrmask\\.venv\\Scripts\\python.exe'
local fh = io.open(PY, 'r')
add('python: ' .. (fh and 'found' or 'MISSING') .. '  ' .. PY)
if fh then fh:close() end

local TRACK = 'C:\\lrmask\\track_frames.py'
fh = io.open(TRACK, 'r')
add('tracker: ' .. (fh and 'found' or 'MISSING'))
if fh then fh:close() end

local frames = 'C:\\Users\\28013\\AppData\\Local\\Temp\\lrmask_frames'
add('frames dir: ' .. tostring(import('LrFileUtils').exists(frames)))

LrTasks.startAsyncTask(function()
  local okCat, cat = LrTasks.pcall(function()
    local c = LrApplication.activeCatalog()
    local ref = c:getTargetPhoto()
    return {
      n = #c:getTargetPhotos(),
      ref = tostring(ref and ref:getFormattedMetadata('fileName')),
    }
  end)
  if okCat then
    add('selection: ' .. tostring(cat.n) .. ' photos, primary = ' .. tostring(cat.ref))
  else
    add('selection FAILED: ' .. tostring(cat))
  end

  local out = io.open('C:\\Users\\28013\\AppData\\Local\\Temp\\lrmask_selftest.txt', 'wb')
  if out then out:write(table.concat(lines, '\n') .. '\n') out:close() end
  LrDialogs.message('MaskHint Pilot self-test', table.concat(lines, '\n'), 'info')
end, 'MaskHint self-test')


