// Offline regression test for core.lua writeHints.
//
// Loads the REAL plugin source into a Lua VM (fengari, pure JS) and feeds it a
// fake Lightroom API, so the component-level write-back logic can be checked
// without starting Lightroom.
//
//   pnpm add fengari            (once, anywhere; point FENGARI at it if needed)
//   node sim_writehints.js <masks.txt>
//
// <masks.txt> = the "MaskGroupBasedCorrections = { ... }" text of a reference
// frame, produced by probes/export_masks_text.py <baseName> <out.txt>.
"use strict";
const fs = require("fs");
const path = require("path");

let fengari;
try {
  fengari = require(process.env.FENGARI || "fengari");
} catch (e) {
  console.error("fengari not found. Install it (pnpm add fengari) or set FENGARI=<dir>.");
  process.exit(2);
}
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = fengari;

const HERE = __dirname;
const CORE_PATH = path.join(HERE, "..", "..", "lr-mask-pilot.lrplugin", "core.lua");
const MASKS_PATH = process.argv[2];
if (!MASKS_PATH) {
  console.error("usage: node sim_writehints.js <masks.txt>");
  process.exit(2);
}
const CORE = fs.readFileSync(CORE_PATH, "utf8");
const MASKS = fs.readFileSync(MASKS_PATH, "utf8");

const PRELUDE = String.raw`
local written = {}
local files = {}

local function norm(p) return (p:gsub("\\", "/"):lower()) end

-- Minimal stand-in for the parts of io the plugin uses.
io = {}
function io.open(p, mode)
  local key = norm(p)
  if mode == "wb" or mode == "w" then
    local buf = {}
    return {
      write = function(self, s) buf[#buf + 1] = tostring(s) end,
      close = function(self) written[key] = table.concat(buf) end,
    }
  end
  local lines = files[key]
  if not lines then return nil end
  local i = 0
  local h = {}
  h.lines = function(self) return function() i = i + 1; return lines[i] end end
  h.read = function(self) i = i + 1; return lines[i] end
  h.close = function(self) end
  h.seek = function(self) return 0 end
  return h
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

-- Parser for Lightroom's develop-settings text: { key = value, ... } with
-- quoted strings, bare numbers, true/false, and nested tables.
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
        if ks == i then
          i = ke + 1
          t[key] = parse_value()
        else
          t[#t + 1] = parse_value()
        end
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
SIM_WRITTEN = written

function SIM_SET_HINTS(text)
  files = {}
  local lines = {}
  for line in text:gmatch("[^\n]+") do lines[#lines + 1] = line end
  files["c:/sim/plugin/hints.txt"] = lines
end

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
      print(string.format("CORR|%s|%d|%s|%s", name, ci,
        tostring(corr.CorrectionReferenceX), tostring(corr.CorrectionReferenceY)))
      for mi, m in ipairs(corr.CorrectionMasks) do
        local firstDab = nil
        for _, item in ipairs(m.Gesture or {}) do
          if item.Dabs and item.Dabs[2] then firstDab = item.Dabs[2] break end
        end
        print(string.format("CMP|%s|%d|%d|%s|%s|%s", name, ci, mi,
          tostring(m.What), tostring(m.ReferencePoint), tostring(firstDab)))
      end
    end
  end
end
`;

function newState() {
  const L = lauxlib.luaL_newstate();
  lualib.luaL_openlibs(L);
  const load = (code, name, keepAs) => {
    const bytes = to_luastring(code);
    if (lauxlib.luaL_loadbuffer(L, bytes, bytes.length, to_luastring(name)) !== lua.LUA_OK) {
      throw new Error("syntax " + name + ": " + to_jsstring(lua.lua_tostring(L, -1)));
    }
    if (lua.lua_pcall(L, 0, keepAs ? 1 : 0, 0) !== lua.LUA_OK) {
      throw new Error("run " + name + ": " + to_jsstring(lua.lua_tostring(L, -1)));
    }
    if (keepAs) lua.lua_setglobal(L, to_luastring(keepAs));
  };
  load(PRELUDE, "prelude");
  load(CORE, "core", "CORE");
  return { L, load };
}

function runScenario(label, hintText, buildCode) {
  console.log("");
  console.log("########## " + label);
  const { L, load } = newState();
  load("SIM_SET_HINTS([==[" + hintText + "]==])", "hints");
  lua.lua_pushstring(L, to_luastring(MASKS));
  lua.lua_setglobal(L, to_luastring("SIM_MASKS"));
  const bytes = to_luastring(buildCode);
  if (lauxlib.luaL_loadbuffer(L, bytes, bytes.length, to_luastring("build")) !== lua.LUA_OK) {
    console.log("SYNTAX: " + to_jsstring(lua.lua_tostring(L, -1)));
    return;
  }
  if (lua.lua_pcall(L, 0, 1, 0) !== lua.LUA_OK) {
    console.log("LUA ERROR: " + to_jsstring(lua.lua_tostring(L, -1)));
    return;
  }
  const res = to_jsstring(lua.lua_tostring(L, -1));
  lua.lua_pop(L, 1);
  console.log(res.trim());
  try { load("SIM_DUMP()", "dump"); } catch (e) { console.log("dump error: " + e.message); }
}

// Uses the real reference-frame masks read from <masks.txt>.
const realMasks = String.raw`
local raw = SIM_PARSE((SIM_MASKS:match("^%s*MaskGroupBasedCorrections%s*=%s*(.*)")))
local settings = { MaskGroupBasedCorrections = raw }
local catalog, ref, photos = SIM_MAKE("_DSC0496.dng", { "_DSC0497.dng" }, settings)
return CORE.writeHints(catalog, ref, photos)
`;

// 0491-style: two corrections, each with a paint + an object component.
const synthTwoCorrections = String.raw`
local function dab(x, y) return string.format("d %.6f %.6f", x, y) end
local function comp_paint(cx, cy)
  return { What = "Mask/Paint", MaskBlendMode = 0,
           Gesture = { { Dabs = { "r 0.02", dab(cx - 0.01, cy), dab(cx + 0.01, cy) } } } }
end
local function comp_obj(x, y)
  return { What = "Mask/Image", MaskSubType = 0,
           ReferencePoint = string.format("%.6f %.6f", x, y),
           Gesture = { { Dabs = { "r 0.02", dab(x, y) } } } }
end
local settings = { MaskGroupBasedCorrections = {
  { CorrectionID = "A", CorrectionMasks = { comp_paint(0.42, 0.50), comp_obj(0.42, 0.50) },
    CorrectionReferenceX = 0.42, CorrectionReferenceY = 0.50 },
  { CorrectionID = "B", CorrectionMasks = { comp_paint(0.60, 0.42), comp_obj(0.60, 0.42) },
    CorrectionReferenceX = 0.60, CorrectionReferenceY = 0.42 },
} }
local catalog, ref, photos = SIM_MAKE("_DSC0491.dng", { "_DSC0492.dng" }, settings)
return CORE.writeHints(catalog, ref, photos)
`;

runScenario("A: two object components in ONE correction, hints #1 + #2",
  "_DSC0497.dng#1 0.310 0.540\n_DSC0497.dng#2 0.560 0.430", realMasks);
runScenario("B: same frame, single unsuffixed hint (legacy) - object 2 must stay put",
  "_DSC0497.dng 0.310 0.540", realMasks);
runScenario("C: two corrections, one object each (0491 layout)",
  "_DSC0492.dng#1 0.45 0.51\n_DSC0492.dng#2 0.63 0.44", synthTwoCorrections);
