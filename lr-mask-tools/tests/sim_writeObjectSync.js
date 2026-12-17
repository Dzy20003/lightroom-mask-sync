// Offline regression test for core.lua writeObjectSync (multi-object modes).
//   node sim_writeObjectSync.js
"use strict";
const fs = require("fs");
const path = require("path");
let fengari;
try { fengari = require(process.env.FENGARI || "fengari"); }
catch (e) { console.error("fengari not found (set FENGARI)."); process.exit(2); }
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = fengari;

const HERE = __dirname;
const CORE = fs.readFileSync(path.join(HERE, "..", "..", "lr-mask-pilot.lrplugin", "core.lua"), "utf8");
const DIR = process.env.SIM_DIR || "C:\\Users\\28013\\AppData\\Local\\Temp\\lrmask_sim";
function readText(n) { return fs.readFileSync(path.join(DIR, n), "utf8"); }

const PRELUDE = String.raw`local files = {}
local function norm(p) return (p:gsub("\\", "/"):lower()) end
io = {}
function io.open(p, mode)
  local key = norm(p)
  if mode == "wb" or mode == "w" then
    return { write = function() end, close = function() end }
  end
  local lines = files[key]
  if not lines then return nil end
  local i = 0
  return {
    lines = function() return function() i = i + 1; return lines[i] end end,
    read = function() i = i + 1; return lines[i] end,
    close = function() end, seek = function() return 0 end,
  }
end
_PLUGIN = { path = "C:\\sim\\plugin" }
function import(name)
  if name == "LrFileUtils" then return { exists = function() return false end } end
  if name == "LrPathUtils" then
    return {
      child = function(a, b) return a .. "\\" .. b end,
      leafName = function(p) local s = p:match("([^\\/]+)$"); return s or p end,
      removeExtension = function(n) return (n:gsub("%.[^%.]+$", "")) end,
    }
  end
  if name == "LrTasks" then return { pcall = pcall } end
  return {}
end
function SIM_SET_FILE(p, text)
  local lines = {}
  for line in text:gmatch("[^\n]+") do lines[#lines + 1] = line end
  files[norm(p)] = lines
end
local function parse_lr(s)
  local i, n = 1, #s
  local parse_value
  local function skipws()
    while i <= n do
      local c = s:sub(i, i)
      if c == " " or c == "\n" or c == "\t" or c == "\r" then i = i + 1 else return end
    end
  end
  local function parse_string()
    i = i + 1
    local buf = {}
    while i <= n do
      local c = s:sub(i, i)
      if c == "\\" then buf[#buf + 1] = s:sub(i + 1, i + 1); i = i + 2
      elseif c == '"' then i = i + 1; break
      else buf[#buf + 1] = c; i = i + 1 end
    end
    return table.concat(buf)
  end
  local function parse_table()
    i = i + 1
    local t = {}
    while true do
      skipws()
      local c = s:sub(i, i)
      if c == "}" then i = i + 1; break end
      if c == "," then i = i + 1
      elseif c == "" then break
      else
        local ks, ke, key = s:find("(%a[%w_]*)%s*=", i)
        if ks == i then i = ke + 1; t[key] = parse_value()
        else t[#t + 1] = parse_value() end
      end
    end
    return t
  end
  function parse_value()
    skipws()
    local c = s:sub(i, i)
    if c == '"' then return parse_string() end
    if c == "{" then return parse_table() end
    if s:sub(i, i + 3) == "true" then i = i + 4; return true end
    if s:sub(i, i + 4) == "false" then i = i + 5; return false end
    local j = i
    while i <= n and s:sub(i, i):match("[%d%.%-eE%+]") do i = i + 1 end
    if i == j then i = i + 1; return nil end
    return tonumber(s:sub(j, i - 1))
  end
  skipws()
  return parse_value()
end
SIM_PARSE = parse_lr
local function deepcopy(v)
  if type(v) ~= "table" then return v end
  local r = {}
  for k, val in pairs(v) do r[k] = deepcopy(val) end
  return r
end
APPLIED = {}
function SIM_MAKE(reffile, targets, settings)
  local function mk(name)
    local p = { name = name }
    p.getRawMetadata = function(self, k) return "C:\\photos\\" .. self.name end
    p.getFormattedMetadata = function(self, k) return self.name end
    p.getDevelopSettings = function(self) return deepcopy(settings) end
    p.applyDevelopSettings = function(self, t, m, f) APPLIED[self.name] = t end
    return p
  end
  local ref = mk(reffile)
  local photos = { ref }
  for _, t in ipairs(targets) do photos[#photos + 1] = mk(t) end
  local catalog = {
    withWriteAccessDo = function(self, n, fn, o) fn() end,
    updateAISettings = function(self) end,
    getTargetPhoto = function(self) return ref end,
  }
  return catalog, ref, photos
end
function SIM_DUMP()
  local names = {}
  for k in pairs(APPLIED) do names[#names + 1] = k end
  table.sort(names)
  for _, name in ipairs(names) do
    local dd = APPLIED[name]
    print("PHOTO|" .. name)
    for ci, corr in ipairs(dd.MaskGroupBasedCorrections) do
      print(string.format("CORR|%d|refx=%s|refy=%s|comps=%d", ci,
        tostring(corr.CorrectionReferenceX), tostring(corr.CorrectionReferenceY),
        #(corr.CorrectionMasks or {})))
      for mi, m in ipairs(corr.CorrectionMasks or {}) do
        print(string.format("  COMP|%d|what=%s|name=%s|masks=%s|blend=%s|value=%s",
          mi, tostring(m.What), tostring(m.MaskName), tostring(m.Masks and #m.Masks),
          tostring(m.MaskBlendMode), tostring(m.MaskValue)))
        for si, s in ipairs(m.Masks or {}) do
          local d = s.Dabs or {}
          print(string.format("    PAINT|%d|what=%s|radius=%s|flow=%s|cw=%s|dabs=%d|first=%s|last=%s",
            si, tostring(s.What), tostring(s.Radius), tostring(s.Flow), tostring(s.CenterWeight),
            #d, tostring(d[1]), tostring(d[#d])))
        end
      end
    end
  end
end
`;

const EXTRA = String.raw`function SIM_MAKE(reffile, targets, refSettings, tgtSettings)
  local function DCOPY(v)
    if type(v) ~= "table" then return v end
    local r = {}
    for k, val in pairs(v) do r[k] = DCOPY(val) end
    return r
  end
  local function mk(name, settings)
    local p = { name = name }
    p.getRawMetadata = function(self, k) return "C:\\photos\\" .. self.name end
    p.getFormattedMetadata = function(self, k) return self.name end
    p.getDevelopSettings = function(self) return DCOPY(settings) end
    p.applyDevelopSettings = function(self, t, m, f) APPLIED[self.name] = t end
    return p
  end
  local ref = mk(reffile, refSettings)
  local photos = { ref }
  for _, t in ipairs(targets) do
    local nm, st
    if type(t) == 'table' then nm, st = t[1], (t[2] or {}) else nm, st = t, (tgtSettings and tgtSettings[t]) or {} end
    photos[#photos + 1] = mk(nm, st)
  end
  local catalog = {
    withWriteAccessDo = function(self, n, fn, o) fn() end,
    updateAISettings = function(self) end,
    getTargetPhoto = function(self) return ref end,
  }
  return catalog, ref, photos
end

function SIM_DUMP_OBJ()
  local names = {}
  for k in pairs(APPLIED) do names[#names + 1] = k end
  table.sort(names)
  for _, name in ipairs(names) do
    local g = APPLIED[name].MaskGroupBasedCorrections or {}
    print("PHOTO|" .. name .. "|corrections=" .. #g)
    for ci, corr in ipairs(g) do
      local types, objs = {}, 0
      for _, m in ipairs(corr.CorrectionMasks or {}) do
        types[#types + 1] = tostring(m.What)
        if m.What == 'Mask/Image' then objs = objs + 1 end
      end
      print(string.format(" CORR|%d|name=%s|id=%s|masks=%d|objs=%d|types=%s|refx=%s|le=%s",
        ci, tostring(corr.CorrectionName), tostring(corr.CorrectionID):sub(1, 8),
        #(corr.CorrectionMasks or {}), objs, table.concat(types, ','),
        tostring(corr.CorrectionReferenceX), tostring(corr.LocalExposure2012)))
      for mi, m in ipairs(corr.CorrectionMasks or {}) do
        if m.What == 'Mask/Image' then
          local g2 = m.Gesture and m.Gesture[1]
          local d = g2 and g2.Dabs or {}
          print(string.format("   OBJ|%d|name=%s|ref=%s|dabs=%d|dig=%s",
            mi, tostring(m.MaskName), tostring(m.ReferencePoint), #d, tostring(m.MaskDigest)))
        else
          print(string.format("   COMP|%d|what=%s|name=%s", mi, tostring(m.What), tostring(m.MaskName)))
        end
      end
    end
  end
end`;

const L = lauxlib.luaL_newstate();
lualib.luaL_openlibs(L);
function load(code, name, keep) {
  const bytes = to_luastring(code);
  if (lauxlib.luaL_loadbuffer(L, bytes, bytes.length, to_luastring(name)) !== lua.LUA_OK) {
    throw new Error("syntax " + name + ": " + to_jsstring(lua.lua_tostring(L, -1)));
  }
  if (lua.lua_pcall(L, 0, keep ? 1 : 0, 0) !== lua.LUA_OK) {
    throw new Error("run " + name + ": " + to_jsstring(lua.lua_tostring(L, -1)));
  }
  if (keep) lua.lua_setglobal(L, to_luastring(keep));
}
load(PRELUDE, "prelude");
load(EXTRA, "extra");
load(CORE, "core", "CORE");

const paintText = [
  "DSC_3224.dng#1 strokes=2",
  "r 0.010000",
  "d 0.300000 0.500000",
  "d 0.310000 0.500000",
  "r 0.005000",
  "d 0.305000 0.510000",
  "DSC_3224.dng#2 strokes=1",
  "r 0.008000",
  "d 0.560000 0.430000",
  "DSC_3226.dng#1 strokes=1",
  "r 0.010000",
  "d 0.280000 0.520000",
  "DSC_3226.dng#2 strokes=1",
  "r 0.008000",
  "d 0.575000 0.435000",
  "DSC_0117.dng#1 strokes=1",
  "r 0.010000",
  "d 0.290000 0.510000",
  "DSC_0117.dng#2 strokes=1",
  "r 0.008000",
  "d 0.570000 0.440000",
  "_DSC6653.dng#1 strokes=1",
  "r 0.010000",
  "d 0.310000 0.510000",
  "_DSC6653.dng#2 strokes=1",
  "r 0.010000",
  "d 0.410000 0.510000",
  "_DSC6653.dng#3 strokes=1",
  "r 0.010000",
  "d 0.510000 0.510000",
  "_DSC6655.dng#1 strokes=1",
  "r 0.010000",
  "d 0.320000 0.520000",
  "_DSC6655.dng#2 strokes=1",
  "r 0.010000",
  "d 0.420000 0.520000",
  "_DSC6655.dng#3 strokes=1",
  "r 0.010000",
  "d 0.520000 0.520000",
].join("\n");
lua.lua_pushstring(L, to_luastring(paintText));
lua.lua_setglobal(L, to_luastring("SIM_PAINT"));
load("SIM_SET_FILE(_PLUGIN.path .. '\\\\paint.txt', SIM_PAINT)", "setfile");

for (const [name, file] of [["SIM_M3223","masks_DSC_3223.txt"],["SIM_M0116","masks_DSC_0116.txt"],["SIM_M6654","masks__DSC6654.txt"],["SIM_M6653","masks__DSC6653.txt"]]) {
  lua.lua_pushstring(L, to_luastring(readText(file)));
  lua.lua_setglobal(L, to_luastring(name));
}

function runLua(code, label) {
  console.log("=== " + label);
  const bytes = to_luastring(code);
  if (lauxlib.luaL_loadbuffer(L, bytes, bytes.length, to_luastring(label)) !== lua.LUA_OK) {
    console.log("SYNTAX: " + to_jsstring(lua.lua_tostring(L, -1)));
    process.exit(1);
  }
  if (lua.lua_pcall(L, 0, 0, 0) !== lua.LUA_OK) {
    console.log("LUA ERROR: " + to_jsstring(lua.lua_tostring(L, -1)));
    process.exit(1);
  }
}

runLua(String.raw`
local raw = SIM_PARSE((SIM_M3223:match("^%s*MaskGroupBasedCorrections%s*=%s*(.*)")))
local settings = { MaskGroupBasedCorrections = raw }
local catalog, ref, photos = SIM_MAKE("DSC_3223.dng", { "DSC_3224.dng", "DSC_3226.dng" }, settings, {})
local res = CORE.writeObjectSync(catalog, ref, photos, 'auto')
print("RES_AUTO_3223|" .. tostring(res):gsub("\n", " ~ "))
SIM_DUMP_OBJ()
`, "case-auto-3223");

runLua(String.raw`
APPLIED = {}
local raw = SIM_PARSE((SIM_M0116:match("^%s*MaskGroupBasedCorrections%s*=%s*(.*)")))
local settings = { MaskGroupBasedCorrections = raw }
local catalog, ref, photos = SIM_MAKE("DSC_0116.jpg", { "DSC_0117.jpg" }, settings, {})
local res = CORE.writeObjectSync(catalog, ref, photos, 'auto')
print("RES_AUTO_0116|" .. tostring(res):gsub("\n", " ~ "))
SIM_DUMP_OBJ()
`, "case-auto-0116");

runLua(String.raw`
APPLIED = {}
local raw = SIM_PARSE((SIM_M6654:match("^%s*MaskGroupBasedCorrections%s*=%s*(.*)")))
local settings = { MaskGroupBasedCorrections = raw }
local raw3 = SIM_PARSE((SIM_M6653:match("^%s*MaskGroupBasedCorrections%s*=%s*(.*)")))
local tgt = { MaskGroupBasedCorrections = raw3 }
local catalog, ref, photos = SIM_MAKE("_DSC6654.dng", { { "_DSC6653.dng", tgt }, { "_DSC6655.dng", tgt } }, settings, {})
local res = CORE.writeObjectSync(catalog, ref, photos, 'auto')
print("RES_AUTO_6654|" .. tostring(res):gsub("\n", " ~ "))
SIM_DUMP_OBJ()
`, "case-auto-6654");

runLua(String.raw`
APPLIED = {}
local raw = SIM_PARSE((SIM_M6654:match("^%s*MaskGroupBasedCorrections%s*=%s*(.*)")))
local settings = { MaskGroupBasedCorrections = raw }
local raw3 = SIM_PARSE((SIM_M6653:match("^%s*MaskGroupBasedCorrections%s*=%s*(.*)")))
local tgt = { MaskGroupBasedCorrections = raw3 }
local catalog, ref, photos = SIM_MAKE("_DSC6654.dng", { { "_DSC6653.dng", tgt } }, settings, {})
local res = CORE.writeObjectSync(catalog, ref, photos, 'one_mask')
print("RES_ONE_6654|" .. tostring(res):gsub("\n", " ~ "))
SIM_DUMP_OBJ()
`, "case-one-6654");

runLua(String.raw`
APPLIED = {}
local raw = SIM_PARSE((SIM_M6654:match("^%s*MaskGroupBasedCorrections%s*=%s*(.*)")))
local settings = { MaskGroupBasedCorrections = raw }
local raw3 = SIM_PARSE((SIM_M6653:match("^%s*MaskGroupBasedCorrections%s*=%s*(.*)")))
local tgt = { MaskGroupBasedCorrections = raw3 }
local catalog, ref, photos = SIM_MAKE("_DSC6654.dng", { { "_DSC6653.dng", tgt } }, settings, {})
local res = CORE.writeObjectSync(catalog, ref, photos, 'multi_mask')
print("RES_MULTI_6654|" .. tostring(res):gsub("\n", " ~ "))
SIM_DUMP_OBJ()
`, "case-multi-6654");

runLua(String.raw`
APPLIED = {}
local one = { MaskGroupBasedCorrections = { { CorrectionName = "M1", CorrectionID = "ID1",
  CorrectionMasks = { { What = "Mask/Image", MaskSubType = 0, ReferencePoint = "0.5 0.5",
    Gesture = { { Dabs = { "r 0.01", "d 0.5 0.5" } } } } } } } }
local c1, r1, p1 = SIM_MAKE("A.dng", { "B.dng" }, one, {})
print("RES_SINGLE_AUTO|" .. tostring(CORE.writeObjectSync(c1, r1, p1, 'auto')))
local raw3 = SIM_PARSE((SIM_M6653:match("^%s*MaskGroupBasedCorrections%s*=%s*(.*)")))
local grad = { MaskGroupBasedCorrections = raw3 }
local c2, r2, p2 = SIM_MAKE("G.dng", { "H.dng" }, grad, {})
print("RES_GRAD_AUTO|" .. tostring(CORE.writeObjectSync(c2, r2, p2, 'auto')))
print("RES_GRAD_ONE|" .. tostring(CORE.writeObjectSync(c2, r2, p2, 'one_mask')))
`, "case-single-and-grad");
