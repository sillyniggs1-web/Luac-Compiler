script_name("HEXED Fog Editor")
script_author("HEXED Studio")
script_version("2.6")
script_description("cmd: /hfog")

do
    local allowed = {
        ["HEXED Fog Editor.lua"]  = true,
        ["HEXED Fog Editor.luac"] = true,
    }
    local fname = thisScript().filename or ""
    if not allowed[fname] then
        print("[HEXED Fog Editor] Invalid file name '" .. fname .. "'. Rename it to 'HEXED Fog Editor.lua' or 'HEXED Fog Editor.luac'.")
        thisScript():unload()
        return
    end
end

local AUTH = {}

local ffi    = require 'ffi'
local hook   = require 'monethook'
local imgui  = require 'mimgui'
local inicfg = require 'inicfg'
local bit    = require 'bit'

ffi.cdef[[ void _Z20emu_DistanceFogSetupfffff(float a, float b, float c, float d, float e); ]]

pcall(ffi.cdef, "float emu_fogdistances[3]; uint8_t emu_fogdirty;")
local gta = ffi.load('GTASA')

local INI = "HEXED Fog Editor"
local cfg = inicfg.load({
    fog = { enabled = 1, excludeguns = 1, excludepeds = 1, excludevehicles = 1, custom = 0, density = 3.0, r = 0.95, g = 0.95, b = 0.95 }
}, INI)

local FOG_NEAR  = 40.0
local FOG_FAR   = 250.0
local FOG_ALPHA = 0.90

local S = {
    show    = imgui.new.bool(false),
    enabled = imgui.new.bool(cfg.fog.enabled == 1),
    excludePeds     = imgui.new.bool(cfg.fog.excludepeds == 1),
    excludeGuns     = imgui.new.bool(cfg.fog.excludeguns == 1),
    excludeVehicles = imgui.new.bool((cfg.fog.excludevehicles or 1) == 1),
    custom  = imgui.new.bool((cfg.fog.custom or 0) == 1),
    density = imgui.new.float(cfg.fog.density or 3.0),
    color   = imgui.new.float[3](cfg.fog.r, cfg.fog.g, cfg.fog.b),
}

function AUTH.active() return S.enabled[0] end

local function toByte(v) return math.floor(math.min(math.max(v, 0), 1) * 255 + 0.5) end
local function colorToHex()
    return string.format("%02X%02X%02X", toByte(S.color[0]), toByte(S.color[1]), toByte(S.color[2]))
end
S.hex = imgui.new.char[16](colorToHex())

local function setHexBuf(str)
    ffi.fill(S.hex, 16, 0)
    ffi.copy(S.hex, str)
end

local function applyHex(str)
    str = str:gsub("^%s*#?", ""):gsub("%s+$", "")
    if #str == 3 then str = str:gsub(".", "%0%0") end
    if not str:match("^%x%x%x%x%x%x$") then return false end
    S.color[0] = tonumber(str:sub(1, 2), 16) / 255
    S.color[1] = tonumber(str:sub(3, 4), 16) / 255
    S.color[2] = tonumber(str:sub(5, 6), 16) / 255
    return true
end

local function save()
    cfg.fog.enabled = S.enabled[0] and 1 or 0
    cfg.fog.excludepeds = S.excludePeds[0] and 1 or 0
    cfg.fog.excludeguns = S.excludeGuns[0] and 1 or 0
    cfg.fog.excludevehicles = S.excludeVehicles[0] and 1 or 0
    cfg.fog.custom = S.custom[0] and 1 or 0
    cfg.fog.auto = nil
    cfg.fog.density = S.density[0]
    cfg.fog.r, cfg.fog.g, cfg.fog.b = S.color[0], S.color[1], S.color[2]
    inicfg.save(cfg, INI)
end

local gv = { 0, 0, 0, 0, 0 }
local gvValid = false
local fogHook

local H = { depth = 0, list = {}, seen = {} }

-- v2.5: a hook that re-enters itself (or throws) is switched off by name instead of
-- overflowing the stack and killing the whole script through monethook.
local MAX_REENTRY = 6
local MAX_NEST    = 12          -- global cap across ALL hooks of this script
local NEST        = 0
local dead        = {}          -- hooks that are now pure passthrough
local function killHook(name, hk, why)
    if hk then dead[hk] = true end   -- passthrough even if the unhook API is missing
    pcall(print, "[HEXED Fog Editor] hook '" .. tostring(name) .. "' disabled: " .. tostring(why))
    if hk then
        for _, fn in ipairs({ "remove", "disable", "unhook", "stop" }) do
            if hk[fn] then pcall(hk[fn]) break end
        end
    end
end

local function fogColor()
    if not S.custom[0] and gvValid then
        return gv[3], gv[4], gv[5]
    end
    return S.color[0], S.color[1], S.color[2]
end

local function applyCustomFog()
    local dens  = math.min(math.max(S.density[0], 0.1), 5.0)
    local t     = (dens - 0.1) / 4.9
    local h     = FOG_ALPHA * t
    local z     = (FOG_ALPHA - h) / (FOG_FAR - FOG_NEAR)
    if not (z > 1e-7) then z = 1e-7 end
    local x     = FOG_NEAR - h / z

    local r, g, b = fogColor()
    fogHook.call(FOG_NEAR, FOG_FAR, r, g, b)
    pcall(function()
        gta.emu_fogdistances[0] = x
        gta.emu_fogdistances[2] = z
        gta.emu_fogdirty = 1
    end)
end

local fogDepth = 0
local fogHookOk = pcall(function()
    fogHook = hook.new(
        "void(*)(float, float, float, float, float)",
        function(a, b, c, d, e)
            gv[1], gv[2], gv[3], gv[4], gv[5] = a, b, c, d, e
            gvValid = true

            if dead[fogHook] or NEST >= MAX_NEST or fogDepth >= MAX_REENTRY then
                if not dead[fogHook] then
                    killHook("emu_DistanceFogSetup", fogHook, "re-entered too deep (stack overflow guard)")
                end
                fogDepth = 0
                return fogHook.call(a, b, c, d, e)
            end
            fogDepth = fogDepth + 1
            NEST = NEST + 1

            if AUTH.active() and H.depth == 0 then
                local ok, err = pcall(applyCustomFog)
                if not ok then
                    killHook("emu_DistanceFogSetup", fogHook, err)
                    pcall(fogHook.call, a, b, c, d, e)
                end
            else
                fogHook.call(a, b, c, d, e)
            end

            NEST = NEST - 1
            if fogDepth > 0 then fogDepth = fogDepth - 1 end
        end,
        ffi.cast("uintptr_t", ffi.cast("void*", gta._Z20emu_DistanceFogSetupfffff))
    )
end)
if not fogHookOk or not fogHook then
    print("[HEXED Fog Editor] Could not hook the fog function (already hooked, or the game build changed). Restart the game and try again.")
    thisScript():unload()
    return
end

local calls = { ped = 0, gun = 0, veh = 0 }

local function mangleName(cls, fn, args)
    return "_ZN" .. #cls .. cls .. #fn .. fn .. "E" .. args
end
local function member(cls, fn) return mangleName(cls, fn, "v") end
local function plugin(fn) return mangleName("CVisibilityPlugins", fn, "P8RpAtomic") end

local function makeGroup(opt, key)
    local function begin()
        calls[key] = calls[key] + 1
        if opt[0] and AUTH.active() and gvValid then
            H.depth = H.depth + 1
            if H.depth == 1 then fogHook.call(gv[1], gv[2], gv[3], gv[4], gv[5]) end
            return true
        end
        return false
    end
    local function finish(tok)
        if tok then
            H.depth = H.depth - 1
            if H.depth <= 0 then
                H.depth = 0
                if AUTH.active() then applyCustomFog() end
            end
        end
    end
    return begin, finish
end

local function hookFn(sym, ret, args, cat, before, after)
    pcall(ffi.cdef, ret .. " " .. sym .. "(" .. args .. ");")
    local okA, addr = pcall(function() return ffi.cast("uintptr_t", ffi.cast("void*", gta[sym])) end)
    if not okA then return false end
    local akey = tostring(tonumber(addr))
    if H.seen[akey] then return false end
    local info = { name = sym, cat = cat, n = 0, depth = 0 }
    local h
    local ok = pcall(function()
        h = hook.new(ret .. "(*)(" .. args .. ")", function(...)
            if not AUTH.active() then return h.call(...) end
            if dead[h] or NEST >= MAX_NEST or info.depth >= MAX_REENTRY then
                if not dead[h] then
                    H.depth = 0
                    killHook(sym, h, "re-entered too deep (stack overflow guard)")
                end
                info.depth = 0
                return h.call(...)
            end
            info.depth = info.depth + 1
            NEST = NEST + 1
            info.n = info.n + 1
            local tok = false
            if before then
                local okb, t = pcall(before)
                if okb then tok = t else killHook(sym, h, t) end
            end
            local okc, r = pcall(h.call, ...)
            if after then
                local oka, err = pcall(after, tok)
                if not oka then killHook(sym, h, err) end
            end
            NEST = NEST - 1
            if info.depth > 0 then info.depth = info.depth - 1 end
            if not okc then error(r, 0) end
            return r
        end, addr)
    end)
    if ok and h then
        info.h = h
        H.seen[akey] = true
        H.list[#H.list + 1] = info
        return true
    end
    return false
end

local function hookMany(names, ret, args, cat, before, after)
    local n = 0
    for _, sym in ipairs(names) do
        if hookFn(sym, ret, args, cat, before, after) then n = n + 1 end
    end
    return n
end

local pedBegin, pedEnd = makeGroup(S.excludePeds, "ped")
if not hookFn(member("CPed", "Render"), "void", "void*", "ped", pedBegin, pedEnd) then

    local tok = false
    local function splitBegin() if not tok then tok = pedBegin() end end
    local function splitEnd()   if tok then pedEnd(tok) tok = false end end
    local endOk = hookFn(mangleName("CPed", "RemoveLighting", "b"), "void", "void*, bool", "ped", nil, splitEnd)
               or hookFn(member("CPed", "RemoveLighting"), "void", "void*", "ped", nil, splitEnd)
    if endOk then hookFn(member("CPed", "SetupLighting"), "void", "void*", "ped", splitBegin, nil) end
end

local gunBegin, gunEnd = makeGroup(S.excludeGuns, "gun")
hookFn(plugin("RenderWeaponCB"), "void*", "void*", "gun", gunBegin, gunEnd)
hookFn(mangleName("CVisibilityPlugins", "RenderWeaponPedsForPC", "v"), "void", "void", "gun", gunBegin, gunEnd)

local vehBegin, vehEnd = makeGroup(S.excludeVehicles, "veh")
local vehEntities = {}
for _, cls in ipairs({ "CAutomobile", "CBike", "CBmx", "CBoat", "CHeli", "CPlane", "CTrain",
                       "CQuadBike", "CMonsterTruck", "CTrailer", "CVehicle" }) do
    vehEntities[#vehEntities + 1] = member(cls, "Render")
end
local vehEntityN = hookMany(vehEntities, "void", "void*", "veh", vehBegin, vehEnd)

hookMany({ plugin("RenderVehicleHiDetailAlphaCB"),
           plugin("RenderVehicleHiDetailAlphaCB_BigVehicle"),
           plugin("RenderTrainHiDetailAlphaCB") }, "void*", "void*", "veh", vehBegin, vehEnd)

do
    local vtok = false
    local function lightBegin()
        if vtok then vehEnd(vtok) end
        vtok = vehBegin()
    end
    local function lightEnd()
        if vtok then vehEnd(vtok) vtok = false end
    end

    local endOk = hookFn(mangleName("CVehicle", "RemoveLighting", "b"), "void", "void*, bool", "veh", nil, lightEnd)
               or hookFn(member("CVehicle", "RemoveLighting"), "void", "void*", "veh", nil, lightEnd)
    if endOk then hookFn(member("CVehicle", "SetupLighting"), "bool", "void*", "veh", lightBegin, nil) end
end

if vehEntityN == 0 then
    hookMany({ plugin("RenderVehicleHiDetailCB"),
               plugin("RenderVehicleHiDetailCB_BigVehicle"),
               plugin("RenderVehicleLoDetailCB"),
               plugin("RenderVehicleReallyLowDetailCB"),
               plugin("RenderTrainHiDetailCB") }, "void*", "void*", "veh", vehBegin, vehEnd)
end

local CF = imgui.ColorEditFlags

function imgui.CenterText(text)
    imgui.SetCursorPosX(imgui.GetWindowWidth() / 2 - imgui.CalcTextSize(text).x / 2)
    imgui.Text(text)
end

function imgui.Theme()
	imgui.SwitchContext()

	local style = imgui.GetStyle()
	local colors = style.Colors
	style.Alpha = 1
	style.WindowPadding = imgui.ImVec2(8, 8)
	style.WindowRounding = 8
	style.WindowBorderSize = 1
	style.WindowMinSize = imgui.ImVec2(32, 32)
	style.WindowTitleAlign = imgui.ImVec2(0.5, 0.5)
	style.ChildRounding = 0
	style.ChildBorderSize = 1
	style.PopupRounding = 0
	style.PopupBorderSize = 1
	style.FramePadding = imgui.ImVec2(4, 3)
	style.FrameRounding = 8
	style.FrameBorderSize = 1
	style.ItemSpacing = imgui.ImVec2(8, 4)
	style.ItemInnerSpacing = imgui.ImVec2(4, 4)
	style.IndentSpacing = 21
	style.ScrollbarSize = 20
	style.ScrollbarRounding = 8
	style.GrabMinSize = 20
	style.GrabRounding = 8
	style.TabRounding = 4
	style.ButtonTextAlign = imgui.ImVec2(0.5, 0.5)
	style.SelectableTextAlign = imgui.ImVec2(0, 0)

	local BLACK = imgui.ImVec4(0.04, 0.04, 0.04, 1)
	local BLACK_LIGHT = imgui.ImVec4(0.09, 0.09, 0.09, 1)
	local BLUE = imgui.ImVec4(0.0, 0.45, 0.95, 1)
	local BLUE_HOVER = imgui.ImVec4(0.12, 0.56, 1.0, 1)
	local BLUE_ACTIVE = imgui.ImVec4(0.0, 0.33, 0.75, 1)
	local WHITE = imgui.ImVec4(1, 1, 1, 1)
	local GREY = imgui.ImVec4(0.5, 0.5, 0.5, 1)

	colors[imgui.Col.Text] = WHITE
	colors[imgui.Col.TextDisabled] = GREY
	colors[imgui.Col.WindowBg] = BLACK
	colors[imgui.Col.ChildBg] = BLACK
	colors[imgui.Col.PopupBg] = BLACK
	colors[imgui.Col.Border] = BLUE
	colors[imgui.Col.BorderShadow] = BLACK
	colors[imgui.Col.FrameBg] = BLACK_LIGHT
	colors[imgui.Col.FrameBgHovered] = BLUE_ACTIVE
	colors[imgui.Col.FrameBgActive] = BLUE
	colors[imgui.Col.TitleBg] = BLACK
	colors[imgui.Col.TitleBgActive] = BLACK
	colors[imgui.Col.TitleBgCollapsed] = BLACK
	colors[imgui.Col.MenuBarBg] = BLACK
	colors[imgui.Col.ScrollbarBg] = BLACK
	colors[imgui.Col.ScrollbarGrab] = BLUE
	colors[imgui.Col.ScrollbarGrabHovered] = BLUE_HOVER
	colors[imgui.Col.ScrollbarGrabActive] = BLUE_ACTIVE
	colors[imgui.Col.CheckMark] = BLUE
	colors[imgui.Col.SliderGrab] = BLUE
	colors[imgui.Col.SliderGrabActive] = BLUE_ACTIVE
	colors[imgui.Col.Button] = BLUE
	colors[imgui.Col.ButtonHovered] = BLUE_HOVER
	colors[imgui.Col.ButtonActive] = BLUE_ACTIVE
	colors[imgui.Col.Header] = BLUE
	colors[imgui.Col.HeaderHovered] = BLUE_HOVER
	colors[imgui.Col.HeaderActive] = BLUE_ACTIVE
	colors[imgui.Col.Separator] = BLUE
	colors[imgui.Col.SeparatorHovered] = BLUE_HOVER
	colors[imgui.Col.SeparatorActive] = BLUE_ACTIVE
	colors[imgui.Col.ResizeGrip] = BLUE
	colors[imgui.Col.ResizeGripHovered] = BLUE_HOVER
	colors[imgui.Col.ResizeGripActive] = BLUE_ACTIVE
	colors[imgui.Col.Tab] = BLUE
	colors[imgui.Col.TabHovered] = BLUE_HOVER
	colors[imgui.Col.TabActive] = BLUE_ACTIVE
	colors[imgui.Col.TabUnfocused] = BLACK_LIGHT
	colors[imgui.Col.TabUnfocusedActive] = BLUE
	colors[imgui.Col.PlotLines] = BLUE
	colors[imgui.Col.PlotLinesHovered] = BLUE_HOVER
	colors[imgui.Col.PlotHistogram] = BLUE
	colors[imgui.Col.PlotHistogramHovered] = BLUE_HOVER
	colors[imgui.Col.TextSelectedBg] = BLUE
	colors[imgui.Col.DragDropTarget] = BLUE_HOVER
	colors[imgui.Col.NavHighlight] = BLUE
	colors[imgui.Col.NavWindowingHighlight] = imgui.ImVec4(1, 1, 1, 0.3)
	colors[imgui.Col.NavWindowingDimBg] = imgui.ImVec4(0, 0, 0, 0.5)
	colors[imgui.Col.ModalWindowDimBg] = imgui.ImVec4(0, 0, 0, 0.5)
end

imgui.OnInitialize(function()
    imgui.Theme()
end)

pcall(ffi.cdef, "void _Z12AND_OpenLinkPKc(const char* link);")
local function openLink(link)
    pcall(function() gta._Z12AND_OpenLinkPKc(link) end)
end

local function drawMenu()
    imgui.CenterText("Density")
    imgui.PushItemWidth(230)
    imgui.SliderFloat("##density", S.density, 0.1, 5.0, "%.2f")
    imgui.PopItemWidth()
    imgui.Spacing()
    imgui.Spacing()

    imgui.CenterText("Exclude")
    imgui.Checkbox("Peds", S.excludePeds)
    imgui.SameLine()
    imgui.Checkbox("Guns", S.excludeGuns)
    imgui.SameLine()
    imgui.Checkbox("Vehicles", S.excludeVehicles)
    imgui.Spacing()
    imgui.Spacing()

    imgui.CenterText("Color")

    imgui.Checkbox("Custom Color", S.custom)
    if not S.custom[0] then
        imgui.SameLine()
        local lr, lg, lb = 0.5, 0.5, 0.5
        if gvValid then lr, lg, lb = gv[3], gv[4], gv[5] end
        imgui.ColorButton("##livefog", imgui.ImVec4(lr, lg, lb, 1), CF.NoAlpha or 2, imgui.ImVec2(24, 24))
        imgui.SameLine()
        imgui.TextDisabled("Following Timecyc")
    else
        local cflags = bit.bor(CF.NoInputs or 32, CF.NoLabel or 128, CF.NoAlpha or 2)
        if imgui.ColorEdit3("##fogcolor", S.color, cflags) then
            setHexBuf(colorToHex())
        end
        imgui.SameLine()
        imgui.PushItemWidth(190)
        if imgui.InputText("##fanhex", S.hex, 16) then
            applyHex(ffi.string(S.hex))
        end
        imgui.PopItemWidth()
    end
    imgui.Spacing()
    imgui.Separator()
    imgui.Spacing()

    if S.enabled[0] then
        if imgui.Button("Deactivate", imgui.ImVec2(150, 35)) then
            S.enabled[0] = false
            save()
        end
    else
        if imgui.Button("Activate", imgui.ImVec2(150, 35)) then
            S.enabled[0] = true
            save()
        end
    end
    imgui.SameLine()
    if imgui.Button("Save", imgui.ImVec2(90, 35)) then save() end
    imgui.SameLine()
    if imgui.Button("HXD", imgui.ImVec2(35, 35)) then
        openLink("https://discord.gg/MmqnsXg2QC")
    end
end

imgui.OnFrame(function() return S.show[0] end, function()
    local sw, sh = getScreenResolution()

    if AUTH.active() and gvValid and H.depth == 0 then pcall(applyCustomFog) end

    imgui.SetNextWindowPos(imgui.ImVec2(sw / 2, sh / 2 - 70), imgui.Cond.FirstUseEver)
    imgui.Begin("HEXED STUDIO FOG EDITOR", S.show,
        imgui.WindowFlags.NoScrollbar + imgui.WindowFlags.AlwaysAutoResize)
    pcall(drawMenu)
    imgui.End()
end)

function main()
    sampRegisterChatCommand("hfog", function() S.show[0] = not S.show[0] end)

    while true do
        wait(0)

        if H.depth ~= 0 then
            H.depth = 0
            if AUTH.active() and gvValid then pcall(applyCustomFog) end
        end
    end
end

local function tryUnhook(h)
    if not h then return end
    pcall(function()
        if h.remove then h.remove()
        elseif h.disable then h.disable()
        elseif h.unhook then h.unhook()
        elseif h.stop then h.stop() end
    end)
end

function onScriptTerminate(scr, quit)
    if scr ~= thisScript() then return end
    save()
    tryUnhook(fogHook)
    for _, info in ipairs(H.list) do tryUnhook(info.h) end
end
