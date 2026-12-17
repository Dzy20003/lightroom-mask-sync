-- 多对象同步（多蒙版）：每个对象识别主体各自一个蒙版。
local LrPathUtils = import 'LrPathUtils'
_G.LRMASK_SYNC_MODE = 'multi_mask'
dofile(LrPathUtils.child(_PLUGIN.path, 'OneClick.lua'))
