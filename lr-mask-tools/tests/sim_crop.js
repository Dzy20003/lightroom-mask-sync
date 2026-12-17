// Offline numeric test for the crop geometry helpers in core.lua.
//   node sim_crop.js
"use strict";
const fs = require("fs");
const path = require("path");
let fengari;
try { fengari = require(process.env.FENGARI || "fengari"); }
catch (e) { console.error("fengari not found (set FENGARI)."); process.exit(2); }
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = fengari;

const CORE = fs.readFileSync(path.join(__dirname, "..", "..", "lr-mask-pilot.lrplugin", "core.lua"), "utf8");

const PRE = String.raw`
_PLUGIN = { path = "C:\\sim\\plugin" }
function import(name)
  if name == "LrFileUtils" then return { exists = function() return false end } end
  if name == "LrPathUtils" then
    return { child = function(a, b) return a .. "\\" .. b end,
             leafName = function(p) local s = p:match("([^\\/]+)$"); return s or p end }
  end
  if name == "LrTasks" then return { pcall = pcall } end
  return {}
end
io = { open = function() return nil end }
`;

const TEST = String.raw`
local g = CORE._cropGeom({CropLeft=0.1, CropTop=0.2, CropRight=0.9, CropBottom=0.8, CropAngle=0}, 3000, 2000)
assert(g ~= nil)
local u, v = CORE._toDisplay(g, 0.1, 0.2)
print(string.format("corner->display %.9f %.9f", u, v))
assert(math.abs(u) < 1e-9 and math.abs(v) < 1e-9)
u, v = CORE._toDisplay(g, 0.9, 0.8)
assert(math.abs(u - 1) < 1e-9 and math.abs(v - 1) < 1e-9)
u, v = CORE._fromDisplay(g, 0.5, 0.5)
assert(math.abs(u - 0.5) < 1e-9 and math.abs(v - 0.5) < 1e-9)

local g2 = CORE._cropGeom({CropLeft=0.12, CropTop=0.07, CropRight=0.88, CropBottom=0.91, CropAngle=6.5}, 3200, 2400)
assert(g2 ~= nil)
math.randomseed(7)
local maxerr = 0
for i = 1, 1000 do
  local x, y = math.random(), math.random()
  local a, b = CORE._toDisplay(g2, x, y)
  local rx, ry = CORE._fromDisplay(g2, a, b)
  local e = math.max(math.abs(rx - x), math.abs(ry - y))
  if e > maxerr then maxerr = e end
end
print(string.format("roundtrip maxerr=%.3g", maxerr))
assert(maxerr < 1e-9)

local cx, cy = CORE._fromDisplay(g2, 0.5, 0.5)
print(string.format("centre %.9f %.9f", cx, cy))
assert(math.abs(cx - 0.5) < 1e-9 and math.abs(cy - 0.49) < 1e-9)

assert(CORE._cropGeom({CropLeft=0, CropTop=0, CropRight=0, CropBottom=0, CropAngle=0}, 3000, 2000) == nil)
assert(CORE._cropGeom({CropLeft=0, CropTop=0, CropRight=1, CropBottom=1, CropAngle=0}, 3000, 2000) == nil)
print("CROP OK")
`;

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
load(PRE, "pre");
load(CORE, "core", "CORE");
load(TEST, "test");
