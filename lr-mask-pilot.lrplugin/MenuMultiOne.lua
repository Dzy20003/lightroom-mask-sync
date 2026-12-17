-- 多对象同步（同一蒙版）：参考帧的全部对象识别主体写进同一个蒙版。
local LrPathUtils = import 'LrPathUtils'
_G.LRMASK_SYNC_MODE = 'one_mask'
dofile(LrPathUtils.child(_PLUGIN.path, 'OneClick.lua'))
