-- Info.lua : plug-in metadata.
-- Only the one-click command is exposed in the UI; the other menu files
-- (ExportFrames / WriteHint / ReadMasks / UpdateAI / SelfTest) stay on disk
-- for debugging.
return {
  LrSdkVersion = 15.6,
  LrSdkMinimumVersion = 13.3,
  LrToolkitIdentifier = 'com.deepseek.lrmaskpilot',
  LrPluginName = 'MaskHint Pilot',
  LrLibraryMenuItems = {
    { title = '蒙版同步', file = 'OneClick.lua' },
    { title = '多对象同步（同一蒙版）', file = 'MenuMultiOne.lua' },
    { title = '多对象同步（多蒙版）', file = 'MenuMultiEach.lua' },
  },
  VERSION = { major = 0, minor = 9, revision = 0 },
}
