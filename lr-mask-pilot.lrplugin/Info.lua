-- Info.lua : plug-in metadata. Titles are ASCII on purpose.
return {
  LrSdkVersion = 15.6,
  LrSdkMinimumVersion = 13.3,
  LrToolkitIdentifier = 'com.deepseek.lrmaskpilot',
  LrPluginName = 'MaskHint Pilot',
  LrLibraryMenuItems = {
    { title = '0 One-Click: track + write + update', file = 'OneClick.lua' },
    { title = '1 Export JPG frames (1600px)', file = 'ExportFrames.lua' },
    { title = '2 Write Hint (existing hints.txt)', file = 'WriteHint.lua' },
    { title = '3 Read Masks', file = 'ReadMasks.lua' },
    { title = '4 Update AI', file = 'UpdateAI.lua' },
    { title = '9 Self-test', file = 'SelfTest.lua' },
  },
  VERSION = { major = 0, minor = 4, revision = 0 },
}
