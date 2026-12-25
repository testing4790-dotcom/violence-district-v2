-- ============================================================
-- Violence District - UHCore V2 + Remote Logger
-- UI/Loader: WindUI (mobile draggable)
-- ============================================================

-- Stop instance sebelumnya kalau script dijalankan ulang
local previous = getgenv().UHCoreV2
if previous and previous.StopAll then
    pcall(previous.StopAll)
end

local Players     = game:GetService("Players")
local RS          = game:GetService("ReplicatedStorage")
local WS          = game:GetService("Workspace")
local Lighting    = game:GetService("Lighting")
local RunService  = game:GetService("RunService")
local LP          = Players.LocalPlayer
local RemotesRoot = RS:FindFirstChild("Remotes") or RS:WaitForChild("Remotes", 10)

local function findRemote(...)
    local cur = RemotesRoot
    local path = {...}
    for i = 1, #path do
        if not cur then return nil end
        cur = cur:FindFirstChild(path[i])
    end
    return cur
end

local R = {
    Attack       = findRemote("Attacks", "BasicAttack"),
    AttackHit    = findRemote("Attacks", "hit"),
    AttackAfter  = findRemote("Attacks", "AfterAttack"),
    Repair       = findRemote("Generator", "RepairEvent"),
    GenSkill     = findRemote("Generator", "SkillCheckResultEvent"),
    Heal         = findRemote("Healing", "HealEvent"),
    HealSkill    = findRemote("Healing", "SkillCheckResultEvent"),
    ChangeOption = findRemote("Options", "changeoption"),
    SlowServer   = findRemote("Mechanics", "Slowserver"),
    Fall         = findRemote("Mechanics", "Fall"),
    Gift         = findRemote("Events", "Christmas", "gift"),
    PutDown      = findRemote("Events", "Christmas", "putdown"),
}

-- Remote spesifik dari dump Violence District (hindari Stophealing / Anim / VFX)
local HealRemotes, RepairRemotes = {}, {}
if R.Heal then table.insert(HealRemotes, R.Heal) end
if R.Repair then table.insert(RepairRemotes, R.Repair) end

-- ============================================================
-- Load WindUI
-- ============================================================
local WindUI
local okUI, errUI = pcall(function()
    WindUI = loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()
end)
if not okUI or not WindUI then
    warn("[UHCoreV2] Gagal load WindUI: " .. tostring(errUI))
    return
end

local function notify(title, content)
    pcall(function()
        WindUI:Notify({ Title = title, Content = content, Duration = 4 })
    end)
end

-- ============================================================
-- State
-- ============================================================
local C = {
    -- Player tab
    autoAtk = false,
    atkRange = 7,
    atkCD = 4,
    autoRepair = false,
    autoHeal = false,
    speedOn = false,
    speed = 24,
    baseSpeed = 16,
    -- ESP
    espSurvivors = false,
    espKillers = false,
    espGen = false,
    espPallet = false,
    espHook = false,
    espWindow = false,
    showDist = true,
    -- Utility
    antiSlow = false,
    fullbright = false,
    noFog = false,
    antiLag = false,
    -- Logger
    logAllIncoming = false,
}

-- ============================================================
-- Generic helpers
-- ============================================================
local function getChar(p)
    return p and p.Character
end

local function getHum(c)
    return c and c:FindFirstChildOfClass("Humanoid")
end

local function getRoot(c)
    return c and (c:FindFirstChild("HumanoidRootPart") or c:FindFirstChild("Torso"))
end

local function isKillerChar(c)
    if not c then return false end
    return c:FindFirstChild("Weapon") ~= nil
        or c:GetAttribute("MorphedKiller") ~= nil
        or c:GetAttribute("Slasher") == true
end

local function isKnockedChar(c)
    return c ~= nil and c:GetAttribute("Knocked") == true
end

local function isHookedChar(c)
    if not c then return false end
    return c:GetAttribute("IsHooked") == true
        or c:GetAttribute("Hooked") == true
        or c:GetAttribute("OnHook") == true
end

local function isCarriedChar(c)
    if not c then return false end
    return c:GetAttribute("IsCarried") == true
        or c:GetAttribute("Carried") == true
        or c:GetAttribute("BeingCarried") == true
end

local function isCarryingChar(c)
    if not c then return false end
    return c:GetAttribute("IsCarrying") == true
        or c:GetAttribute("Carrying") == true
        or c:GetAttribute("HoldingSurvivor") == true
end

-- ============================================================
-- Map scanning (sudah disesuaikan dengan Violence District sekarang)
-- ============================================================
local function getMap()
    return WS:FindFirstChild("Map")
end

local function getGenerators()
    local map = getMap()
    if not map then return {} end
    local folder = map:FindFirstChild("Generators")
    local list = {}
    if folder then
        for _, g in ipairs(folder:GetChildren()) do
            if g.Name == "Generator" and g:IsA("Model") then
                table.insert(list, g)
            end
        end
    else
        for _, g in ipairs(map:GetDescendants()) do
            if g.Name == "Generator" and g:IsA("Model") then
                table.insert(list, g)
            end
        end
    end
    return list
end

local function getGenProgress(g)
    local p = g:GetAttribute("RepairProgress")
    if type(p) ~= "number" then
        p = g:GetAttribute("Progress")
    end
    if type(p) ~= "number" then
        p = 0
        for _, ch in ipairs(g:GetDescendants()) do
            if ch:IsA("NumberValue") or ch:IsA("IntValue") then
                local n = string.lower(ch.Name)
                if string.find(n, "progress", 1, true) or string.find(n, "repair", 1, true) then
                    p = ch.Value
                    break
                end
            end
        end
    end
    p = tonumber(p) or 0
    if p <= 1 then
        p = p * 100
    end
    return math.clamp(p, 0, 100)
end

local function getPallets()
    local map = getMap()
    if not map then return {} end
    local folder = map:FindFirstChild("pallets")
    if not folder then return {} end
    local list = {}
    for _, p in ipairs(folder:GetChildren()) do
        if p.Name == "Newpallet" and p:IsA("Model") then
            table.insert(list, p)
        end
    end
    return list
end

local function getHooks()
    local map = getMap()
    if not map then return {} end
    local folder = map:FindFirstChild("Hooks")
    if not folder then return {} end
    local list = {}
    for _, h in ipairs(folder:GetChildren()) do
        if h.Name == "Hook" and h:IsA("Model") then
            table.insert(list, h)
        end
    end
    return list
end

local windowCache, windowCacheTime = {}, 0
local function getWindows()
    local now = tick()
    if now - windowCacheTime < 10 then
        return windowCache
    end
    windowCacheTime = now
    windowCache = {}
    local map = getMap()
    if map then
        for _, d in ipairs(map:GetDescendants()) do
            if d:IsA("Model") and d.Name == "Window" and d:FindFirstChild("VaultTrigger") then
                table.insert(windowCache, d)
            end
        end
    end
    return windowCache
end

-- ============================================================
-- ESP
-- ============================================================
local activeHL, activeTags = {}, {}

local function updateHighlight(inst, color)
    local h = inst:FindFirstChild("V2_ESP_HL")
    if not h then
        h = Instance.new("Highlight")
        h.Name = "V2_ESP_HL"
        h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
        h.Parent = inst
    end
    h.FillColor = color
    h.OutlineColor = color
    h.FillTransparency = 0.72
    h.OutlineTransparency = 0.1
end

local function updateTag(head, text, color)
    local b = head:FindFirstChild("V2_Tag")
    if not b then
        b = Instance.new("BillboardGui")
        b.Name = "V2_Tag"
        b.Size = UDim2.new(0, 170, 0, 34)
        b.StudsOffset = Vector3.new(0, 3, 0)
        b.AlwaysOnTop = true
        b.Parent = head

        local l = Instance.new("TextLabel")
        l.Name = "Label"
        l.Size = UDim2.fromScale(1, 1)
        l.BackgroundTransparency = 1
        l.TextScaled = true
        l.TextColor3 = color
        l.TextStrokeTransparency = 0.2
        l.Font = Enum.Font.SourceSansBold
        l.Text = text
        l.Parent = b
    else
        local l = b:FindFirstChild("Label")
        if l then
            l.Text = text
            l.TextColor3 = color
        end
    end
end

local function pruneActive(active, desired, childName)
    local remove = {}
    for inst in pairs(active) do
        if not desired[inst] or not inst.Parent then
            table.insert(remove, inst)
        end
    end
    for _, inst in ipairs(remove) do
        local ch = inst:FindFirstChild(childName)
        if ch then pcall(function() ch:Destroy() end) end
        active[inst] = nil
    end
end

local function clearESP()
    for inst in pairs(activeHL) do
        local h = inst:FindFirstChild("V2_ESP_HL")
        if h then pcall(function() h:Destroy() end) end
    end
    activeHL = {}
    for head in pairs(activeTags) do
        local b = head:FindFirstChild("V2_Tag")
        if b then pcall(function() b:Destroy() end) end
    end
    activeTags = {}
end

local function updateESP()
    local desiredHL = {}
    local desiredTags = {}

    local myRoot = getRoot(LP.Character)

    if C.espGen then
        for _, g in ipairs(getGenerators()) do
            local p = getGenProgress(g)
            local color
            if p >= 99.5 then
                color = Color3.fromRGB(0, 255, 0)
            elseif p > 0 then
                color = Color3.fromRGB(255, 255, 0)
            else
                color = Color3.fromRGB(255, 0, 0)
            end
            desiredHL[g] = color
        end
    end

    if C.espPallet then
        for _, p in ipairs(getPallets()) do
            desiredHL[p] = Color3.fromRGB(255, 200, 80)
        end
    end

    if C.espHook then
        for _, h in ipairs(getHooks()) do
            desiredHL[h] = Color3.fromRGB(255, 0, 0)
        end
    end

    if C.espWindow then
        for _, w in ipairs(getWindows()) do
            desiredHL[w] = Color3.fromRGB(175, 215, 230)
        end
    end

    if C.espSurvivors or C.espKillers then
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP and p.Character then
                local c = p.Character
                local hum = getHum(c)
                local root = getRoot(c)
                local head = c:FindFirstChild("Head")
                if c.Name ~= "Lobby" and hum and root and head then
                    local killer = isKillerChar(c)
                    local enabled = (killer and C.espKillers) or ((not killer) and C.espSurvivors)
                    if enabled then
                        local color = killer and Color3.fromRGB(255, 80, 80) or Color3.fromRGB(80, 255, 80)
                        desiredHL[c] = color

                        local dist = 0
                        if myRoot then
                            dist = math.floor((myRoot.Position - root.Position).Magnitude)
                        end
                        local text = string.format("%s [%s]", p.Name, killer and "K" or "S")
                        if C.showDist then
                            text = text .. " " .. dist .. "m"
                        end
                        desiredTags[head] = { text = text, color = color }
                    end
                end
            end
        end
    end

    for inst, color in pairs(desiredHL) do
        if inst.Parent then
            updateHighlight(inst, color)
            activeHL[inst] = true
        end
    end
    pruneActive(activeHL, desiredHL, "V2_ESP_HL")

    for head, data in pairs(desiredTags) do
        if head.Parent then
            updateTag(head, data.text, data.color)
            activeTags[head] = true
        end
    end
    pruneActive(activeTags, desiredTags, "V2_Tag")
end

-- ============================================================
-- Lighting / anti lag
-- ============================================================
local LIGHT_PROPS = {
    "FogEnd", "FogStart", "FogColor", "Brightness", "ClockTime",
    "GeographicLatitude", "GlobalShadows", "Ambient", "OutdoorAmbient",
    "ExposureCompensation", "EnvironmentDiffuseScale", "EnvironmentSpecularScale",
    "ColorShift_Bottom", "ColorShift_Top", "ShadowSoftness",
}
local origLighting = nil

local function saveLighting()
    if origLighting then return end
    origLighting = { atmos = {}, blur = {} }
    for _, k in ipairs(LIGHT_PROPS) do
        local ok, v = pcall(function() return Lighting[k] end)
        if ok then origLighting[k] = v end
    end
    for _, v in ipairs(Lighting:GetChildren()) do
        if v:IsA("Atmosphere") then
            origLighting.atmos[v] = {
                Density = v.Density, Offset = v.Offset, Color = v.Color,
                Decay = v.Decay, Glare = v.Glare, Haze = v.Haze,
            }
        elseif v:IsA("BlurEffect") then
            origLighting.blur[v] = { Enabled = v.Enabled, Size = v.Size }
        end
    end
end

local function resetLightingToOrig()
    if not origLighting then return end
    for _, k in ipairs(LIGHT_PROPS) do
        if origLighting[k] ~= nil then
            pcall(function() Lighting[k] = origLighting[k] end)
        end
    end
    for a, d in pairs(origLighting.atmos) do
        if a.Parent then
            pcall(function()
                a.Density = d.Density
                a.Offset = d.Offset
                a.Color = d.Color
                a.Decay = d.Decay
                a.Glare = d.Glare
                a.Haze = d.Haze
            end)
        end
    end
    for b, d in pairs(origLighting.blur) do
        if b.Parent then
            pcall(function()
                b.Enabled = d.Enabled
                b.Size = d.Size
            end)
        end
    end
end

local function refreshLighting()
    if not C.fullbright and not C.noFog then
        if origLighting then
            resetLightingToOrig()
            origLighting = nil
        end
        return
    end
    saveLighting()
    resetLightingToOrig()

    if C.fullbright then
        pcall(function()
            Lighting.ClockTime = 6
            Lighting.GeographicLatitude = 40
            Lighting.Brightness = 2
            Lighting.GlobalShadows = true
            Lighting.Ambient = Color3.fromRGB(120, 120, 130)
            Lighting.OutdoorAmbient = Color3.fromRGB(130, 130, 140)
            Lighting.ExposureCompensation = 0.1
            Lighting.EnvironmentDiffuseScale = 0.5
            Lighting.EnvironmentSpecularScale = 0.5
            Lighting.ColorShift_Bottom = Color3.fromRGB(0, 0, 0)
            Lighting.ColorShift_Top = Color3.fromRGB(0, 0, 0)
            Lighting.ShadowSoftness = 0.2
        end)
    end

    if C.noFog then
        pcall(function()
            Lighting.FogEnd = 9999
            Lighting.FogStart = 0
            Lighting.FogColor = Color3.fromRGB(180, 180, 190)
        end)
        for _, v in ipairs(Lighting:GetChildren()) do
            if v:IsA("Atmosphere") then
                pcall(function()
                    v.Density = 0.05
                    v.Offset = 0
                    v.Haze = 0
                    v.Glare = 0
                end)
            elseif v:IsA("BlurEffect") then
                pcall(function() v.Enabled = false end)
            end
        end
    end
end

local origQuality = nil
local function refreshAntiLag()
    if C.antiLag then
        if not origQuality then
            local ok, q = pcall(function() return settings().Rendering.QualityLevel end)
            if ok then origQuality = q end
        end
        pcall(function() settings().Rendering.QualityLevel = Enum.QualityLevel.Level01 end)
    elseif origQuality then
        pcall(function() settings().Rendering.QualityLevel = origQuality end)
        origQuality = nil
    end
end

-- ============================================================
-- Logger: semua FireServer/InvokeServer ke file (tanpa clipboard)
-- ============================================================
local LOG_FILE = "violence_log.txt"
local LOG_MAX = 60000
local LOG_DEDUP = 0.25
local INCOMING_KEYWORDS = {
    "skill", "attack", "hit", "heal", "hook", "carry", "pallet", "vault",
    "gift", "parry", "lever", "slow", "fall", "knock", "stun", "damage",
    "grab", "lunge", "power", "frenzy", "trap", "chain", "throw", "flask",
    "spear", "mori", "kill", "down", "carried", "interact", "interract",
    "chase", "stalking", "instinct",
}
-- Remote yang selalu rame (per-frame / pergerakan) dan bikin file log
-- membengkak tanpa berguna untuk analisa aksi. Selalu dibuang dari log.
local NOISY_PATTERNS = {
    "updatecharacterlook", "replicatecharacterlook", "pushremote",
    "snapshotremote", "getping", "timeupdateevent", "playsoundclient",
    "forgevfx",
}

local function isNoisyRemote(rel)
    local low = string.lower(rel)
    for _, pat in ipairs(NOISY_PATTERNS) do
        if string.find(low, pat, 1, true) then
            return true
        end
    end
    return false
end

local logger = {
    on = false,
    lines = {},
    buffer = {},
    conns = {},
    t0 = 0,
    skipped = 0,
    lastKey = {},
}

local function serialize(v, depth, seen)
    depth = depth or 0
    seen = seen or {}
    local t = typeof(v)

    if t == "string" then
        return string.format("%q", v)
    elseif t == "number" or t == "boolean" or t == "nil" then
        return tostring(v)
    elseif t == "Instance" then
        if v:IsA("Player") then
            return string.format("Player(%s,%d)", v.Name, v.UserId)
        end
        return string.format("%s<%s>", v:GetFullName(), v.ClassName)
    elseif t == "Vector3" or t == "Vector2" or t == "Color3" or t == "UDim2" then
        return tostring(v)
    elseif t == "CFrame" then
        return (tostring(v):gsub("\n", " "))
    elseif t == "EnumItem" then
        return v.Name
    elseif t == "table" and depth < 4 then
        if seen[v] then return "{...}" end
        seen[v] = true
        local parts, n = {}, 0
        for k, val in pairs(v) do
            n = n + 1
            if n > 25 then
                parts[#parts + 1] = "..."
                break
            end
            parts[#parts + 1] = serialize(k, depth + 1, seen) .. "=" .. serialize(val, depth + 1, seen)
        end
        seen[v] = nil
        return "{" .. table.concat(parts, ", ") .. "}"
    end

    return tostring(v)
end

local function logContext()
    local ok, s = pcall(function()
        local c = LP.Character
        if not c then return "" end
        local hum = getHum(c)
        local root = getRoot(c)
        local pos = "nil"
        local state, walkSpeed, jumpPower = "?", "?", "?"
        if root then
            pos = string.format("%.1f,%.1f,%.1f", root.Position.X, root.Position.Y, root.Position.Z)
        end
        if hum then
            pcall(function() state = tostring(hum:GetState()) end)
            pcall(function() walkSpeed = string.format("%.1f", hum.WalkSpeed) end)
            pcall(function() jumpPower = string.format("%.1f", hum.JumpPower) end)
        end
        return string.format(
            " | role=%s hp=%s pos=%s state=%s ws=%s jp=%s knocked=%s hookedProgress=%s hookCount=%s carried=%s",
            isKillerChar(c) and "Killer" or "Survivor",
            hum and math.floor(hum.Health) or "?",
            pos,
            state, walkSpeed, jumpPower,
            tostring(c:GetAttribute("Knocked")),
            tostring(c:GetAttribute("HookedProgress")),
            tostring(c:GetAttribute("HookCount")),
            tostring(c:GetAttribute("IsCarried"))
        )
    end)
    return ok and s or ""
end

local function isInterestingIncoming(rel)
    local low = string.lower(rel)
    for _, kw in ipairs(INCOMING_KEYWORDS) do
        if string.find(low, kw, 1, true) then
            return true
        end
    end
    return false
end

local function shouldLogKey(key)
    if LOG_DEDUP <= 0 then return true end
    local now = tick()
    local last = logger.lastKey[key]
    if last and (now - last) < LOG_DEDUP then
        return false
    end
    logger.lastKey[key] = now
    return true
end

local function emitLog(line)
    if #logger.lines >= LOG_MAX then
        logger.skipped = logger.skipped + 1
        return
    end
    logger.lines[#logger.lines + 1] = line
    logger.buffer[#logger.buffer + 1] = line
end

local function sysLog(text)
    if logger.on then
        emitLog(string.format("[%.3f] SYS %s", tick() - logger.t0, text))
    end
end

local function flushLogger()
    if #logger.buffer == 0 then return end
    local chunk = table.concat(logger.buffer, "\n") .. "\n"
    logger.buffer = {}
    if type(appendfile) == "function" then
        pcall(appendfile, LOG_FILE, chunk)
    elseif type(writefile) == "function" then
        pcall(writefile, LOG_FILE, table.concat(logger.lines, "\n") .. "\n")
    end
end

local function logOutgoing(self, method, ...)
    local args = {...}
    local nArgs = select("#", ...)
    pcall(function()
        local okFull, full = pcall(function() return self:GetFullName() end)
        if not okFull then return end
        local rel = full:gsub("^ReplicatedStorage%.Remotes%.?", "")
        if isNoisyRemote(rel) then return end
        local parts = {}
        for i = 1, nArgs do
            parts[i] = serialize(args[i], 0, {})
        end
        local argStr = table.concat(parts, ", ")
        local key = method .. " " .. rel .. "(" .. argStr .. ")"
        if shouldLogKey(key) then
            emitLog(string.format("[%.3f] OUT %s %s(%s)%s",
                tick() - logger.t0, method, rel, argStr, logContext()))
        end
    end)
end

local function logIncoming(rel, ...)
    local args = {...}
    local nArgs = select("#", ...)
    pcall(function()
        local parts = {}
        for i = 1, nArgs do
            parts[i] = serialize(args[i], 0, {})
        end
        local argStr = table.concat(parts, ", ")
        local key = "IN " .. rel .. "(" .. argStr .. ")"
        if shouldLogKey(key) then
            emitLog(string.format("[%.3f] IN %s(%s)", tick() - logger.t0, rel, argStr))
        end
    end)
end

local function startIncoming()
    if not RemotesRoot then return end
    for _, obj in ipairs(RemotesRoot:GetDescendants()) do
        if obj:IsA("RemoteEvent") or obj:IsA("UnreliableRemoteEvent") then
            local okRel, rel = pcall(function()
                return (obj:GetFullName():gsub("^ReplicatedStorage%.Remotes%.?", ""))
            end)
            if okRel and rel then
                local okConn, conn = pcall(function()
                    return obj.OnClientEvent:Connect(function(...)
                        if not logger.on then return end
                        if isNoisyRemote(rel) then return end
                        if not C.logAllIncoming and not isInterestingIncoming(rel) then return end
                        logIncoming(rel, ...)
                    end)
                end)
                if okConn and conn then
                    table.insert(logger.conns, conn)
                end
            end
        end
    end
end

local function startLogger()
    if logger.on then return end
    logger.on = true
    logger.lines = {}
    logger.buffer = {}
    logger.conns = {}
    logger.lastKey = {}
    logger.skipped = 0
    logger.t0 = tick()
    if type(writefile) == "function" then
        pcall(writefile, LOG_FILE, "")
    end
    emitLog(string.format("[START] time=%d place=%d creator=%d", os.time(), game.PlaceId, game.CreatorId))
    emitLog("[CTX] " .. logContext())
    emitLog(string.format("[FLAGS] autoAtk=%s autoRepair=%s autoHeal=%s speedOn=%s speed=%s antiSlow=%s fullbright=%s noFog=%s antiLag=%s logAllIncoming=%s",
        tostring(C.autoAtk), tostring(C.autoRepair), tostring(C.autoHeal),
        tostring(C.speedOn), tostring(C.speed), tostring(C.antiSlow),
        tostring(C.fullbright), tostring(C.noFog), tostring(C.antiLag),
        tostring(C.logAllIncoming)))
    startIncoming()
    if type(writefile) ~= "function" then
        notify("Logger", "writefile tidak tersedia di executor ini!")
    else
        notify("Logger", "ON -> " .. LOG_FILE)
    end
end

local function stopLogger()
    if not logger.on then return end
    logger.on = false
    pcall(flushLogger)
    for _, c in ipairs(logger.conns) do
        pcall(function() c:Disconnect() end)
    end
    logger.conns = {}
    notify("Logger", string.format("OFF. %d baris -> %s", #logger.lines, LOG_FILE))
end

-- ============================================================
-- Hooks: satu __namecall + satu __newindex (tidak dobel)
-- ============================================================
local okMt, mt = pcall(getrawmetatable, game)
if not okMt then mt = nil end
local oldNamecall, myNamecall
local oldNewIndex, myNewIndex
local hookOK = false

if mt then
    oldNamecall = mt.__namecall
    oldNewIndex = mt.__newindex
    if oldNamecall and oldNewIndex and newcclosure then
        myNamecall = newcclosure(function(self, ...)
            local method = getnamecallmethod()
            if method == "FireServer" or method == "InvokeServer" then
                if logger.on then
                    pcall(logOutgoing, self, method, ...)
                end
                if C.antiSlow and typeof(self) == "Instance" then
                    local name = self.Name
                    local lname = string.lower(name)
                    if self == R.SlowServer or self == R.Fall
                        or lname == "slowserver" or lname == "fall"
                        or (string.find(lname, "slow", 1, true) and string.find(lname, "server", 1, true)) then
                        return nil
                    end
                end
            end
            return oldNamecall(self, ...)
        end)

        myNewIndex = newcclosure(function(t, k, v)
            if C.speedOn and k == "WalkSpeed" and typeof(t) == "Instance"
                and t:IsA("Humanoid") and t.Parent == LP.Character then
                return oldNewIndex(t, k, C.speed)
            end
            return oldNewIndex(t, k, v)
        end)

        local okHook = pcall(function()
            setreadonly(mt, false)
            mt.__namecall = myNamecall
            mt.__newindex = myNewIndex
            setreadonly(mt, true)
        end)
        hookOK = okHook
    end
end

-- ============================================================
-- Anti slow / speed
-- ============================================================
local function applyAntiSlowStates()
    local hum = getHum(LP.Character)
    if hum then
        pcall(function()
            hum:SetStateEnabled(Enum.HumanoidStateType.Ragdoll, false)
            hum:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false)
        end)
    end
end

local function applySpeed()
    if not C.speedOn then return end
    local hum = getHum(LP.Character)
    if hum then
        pcall(function() hum.WalkSpeed = C.speed end)
    end
end

local function fireChangeOption()
    if not R.ChangeOption then return end
    for _, opt in ipairs({"WalkSpeed", "walkspeed", "Speed", "speed"}) do
        pcall(function() R.ChangeOption:FireServer(opt, C.speed) end)
    end
end

local function setSpeedOn(on)
    if on == C.speedOn then return end
    C.speedOn = on
    if on then
        local hum = getHum(LP.Character)
        C.baseSpeed = hum and hum.WalkSpeed or 16
        fireChangeOption()
        applySpeed()
    else
        local hum = getHum(LP.Character)
        if hum then
            pcall(function() hum.WalkSpeed = C.baseSpeed end)
        end
    end
end

-- ============================================================
-- Auto Attack (pola lama: BasicAttack -> hit(player) -> AfterAttack)
-- ============================================================
local atkBusy = false
local lastAttack = 0

local function isValidAttackTarget(p)
    if p == LP then return false end
    local c = p.Character
    if not c then return false end
    local hum = getHum(c)
    local root = getRoot(c)
    if not hum or not root or hum.Health <= 0 then return false end
    if isKillerChar(c) then return false end
    if isKnockedChar(c) or isHookedChar(c) or isCarriedChar(c) then return false end
    return true
end

local function tryAutoAttack()
    if atkBusy then return end
    if tick() - lastAttack < C.atkCD then return end
    local myChar = LP.Character
    if not myChar or not isKillerChar(myChar) then return end
    local myRoot = getRoot(myChar)
    local myHum = getHum(myChar)
    if not myRoot or not myHum or myHum.Health <= 0 then return end
    if isCarryingChar(myChar) then return end

    local best, bestDist = nil, C.atkRange
    for _, p in ipairs(Players:GetPlayers()) do
        if isValidAttackTarget(p) then
            local tr = getRoot(p.Character)
            if tr then
                local d = (myRoot.Position - tr.Position).Magnitude
                if d <= bestDist then
                    best = p
                    bestDist = d
                end
            end
        end
    end
    if not best then return end

    atkBusy = true
    lastAttack = tick()
    task.spawn(function()
        pcall(function()
            if R.Attack then R.Attack:FireServer() end
        end)
        task.wait(0.3)
        pcall(function()
            if R.AttackHit then R.AttackHit:FireServer(best) end
        end)
        task.wait(0.1)
        pcall(function()
            if R.AttackAfter then R.AttackAfter:FireServer() end
        end)
        task.wait(0.2)
        atkBusy = false
    end)
end

-- ============================================================
-- Auto Repair (scan generator sudah benar + skillcheck)
-- ============================================================
local lastRepairFire = 0

local function findNearestGenerator(maxDist)
    local myRoot = getRoot(LP.Character)
    if not myRoot then return nil end
    local best, bestPoint, bestDist = nil, nil, maxDist
    for _, g in ipairs(getGenerators()) do
        if getGenProgress(g) < 99.5 then
            local anchor = g:FindFirstChild("RootPart")
                or g:FindFirstChild("HitBox")
                or g.PrimaryPart
                or g:FindFirstChildWhichIsA("BasePart")
            if anchor then
                local d = (myRoot.Position - anchor.Position).Magnitude
                if d <= bestDist then
                    bestDist = d
                    best = g
                    local pt, ptD = nil, math.huge
                    for i = 1, 4 do
                        local pnt = g:FindFirstChild("GeneratorPoint" .. i)
                        if pnt then
                            local pd = (myRoot.Position - pnt.Position).Magnitude
                            if pd < ptD then
                                ptD = pd
                                pt = pnt
                            end
                        end
                    end
                    bestPoint = pt or anchor
                end
            end
        end
    end
    return best, bestPoint, bestDist
end

local function tryAutoRepair()
    local myRoot = getRoot(LP.Character)
    if not myRoot then return end
    local gen, point, dist = findNearestGenerator(10)
    if not gen then return end

    -- Perfect skillcheck bila GUI skillcheck sedang tampil
    local pg = LP:FindFirstChild("PlayerGui")
    local gui = pg and pg:FindFirstChild("SkillCheckPromptGui")
    local check = gui and gui:FindFirstChild("Check")
    if check and check:IsA("GuiObject") and check.Visible and R.GenSkill then
        sysLog("repair skillcheck success gen=" .. gen:GetFullName())
        pcall(function() R.GenSkill:FireServer("success", 1, gen, point) end)
        pcall(function() check.Visible = false end)
    end

    -- Mulai repair kalau belum ada yang repair
    local count = gen:GetAttribute("PlayersRepairingCount")
    local nobodyRepairing = (type(count) ~= "number") or count <= 0
    if nobodyRepairing and tick() - lastRepairFire >= 1 then
        lastRepairFire = tick()
        local firedPrompt = false
        for _, o in ipairs(gen:GetDescendants()) do
            if o:IsA("ProximityPrompt") and o.Enabled then
                pcall(fireproximityprompt, o)
                firedPrompt = true
                break
            end
        end
        for _, r in ipairs(RepairRemotes) do
            pcall(function() r:FireServer(gen) end)
        end
        sysLog(string.format("repair start gen=%s dist=%.1f prompt=%s",
            gen:GetFullName(), dist or -1, tostring(firedPrompt)))
    end
end

-- ============================================================
-- Auto Heal / Revive
-- ============================================================
local lastHealFire = 0
local activeHealTarget = nil

local function findHealTarget()
    local myRoot = getRoot(LP.Character)
    if not myRoot then return nil end
    local best, bestDist = nil, 8
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LP and p.Character then
            local c = p.Character
            local hum = getHum(c)
            local root = getRoot(c)
            if hum and root and not isKillerChar(c) then
                local knocked = isKnockedChar(c)
                local low = hum.Health > 0 and hum.Health < hum.MaxHealth * 0.95
                local need = (knocked or low) and not isHookedChar(c) and not isCarriedChar(c)
                if need then
                    local d = (myRoot.Position - root.Position).Magnitude
                    if d <= bestDist then
                        best = p
                        bestDist = d
                    end
                end
            end
        end
    end
    return best
end

local function tryAutoHeal()
    local target = findHealTarget()
    if not target or not target.Character then
        activeHealTarget = nil
        return
    end
    activeHealTarget = target
    local targetChar = target.Character

    -- Perfect skillcheck heal
    local pg = LP:FindFirstChild("PlayerGui")
    local gui = pg and pg:FindFirstChild("SkillCheckPromptGui")
    local check = gui and gui:FindFirstChild("Check")
    if check and check:IsA("GuiObject") and check.Visible and R.HealSkill then
        sysLog("heal skillcheck success target=" .. target.Name)
        pcall(function() R.HealSkill:FireServer("success", 1, targetChar) end)
        pcall(function() check.Visible = false end)
    end

    if tick() - lastHealFire >= 1 then
        lastHealFire = tick()
        local foundPrompt = false
        for _, o in ipairs(targetChar:GetDescendants()) do
            if o:IsA("ProximityPrompt") and o.Enabled then
                local pn = string.lower(o.Name)
                if string.find(pn, "heal", 1, true)
                    or string.find(pn, "revive", 1, true)
                    or string.find(pn, "help", 1, true) then
                    pcall(fireproximityprompt, o)
                    foundPrompt = true
                    break
                end
            end
        end
        if not foundPrompt then
            for _, r in ipairs(HealRemotes) do
                pcall(function() r:FireServer(target) end)
            end
        end
        sysLog("heal start target=" .. target.Name .. " prompt=" .. tostring(foundPrompt))
    end
end

-- ============================================================
-- Master loop (satu loop, tidak ada thread dobel)
-- ============================================================
local running = true
local lastESPUpdate, lastRepairCheck, lastHealCheck, lastAtkCheck, lastLogFlush = 0, 0, 0, 0, 0

task.spawn(function()
    while running do
        local now = tick()

        if C.speedOn then
            local hum = getHum(LP.Character)
            if hum and hum.WalkSpeed ~= C.speed then
                pcall(function() hum.WalkSpeed = C.speed end)
            end
        end

        if now - lastESPUpdate >= 0.3 then
            lastESPUpdate = now
            pcall(updateESP)
        end

        if C.autoAtk and now - lastAtkCheck >= 0.2 then
            lastAtkCheck = now
            pcall(tryAutoAttack)
        end

        if C.autoRepair and now - lastRepairCheck >= 0.15 then
            lastRepairCheck = now
            pcall(tryAutoRepair)
        end

        if C.autoHeal and now - lastHealCheck >= 0.15 then
            lastHealCheck = now
            pcall(tryAutoHeal)
        end

        if logger.on and now - lastLogFlush >= 1 then
            lastLogFlush = now
            pcall(flushLogger)
        end

        task.wait(0.1)
    end
end)

local charConn = LP.CharacterAdded:Connect(function()
    task.wait(0.5)
    if C.antiSlow then
        applyAntiSlowStates()
    end
    if C.speedOn then
        applySpeed()
        fireChangeOption()
    end
end)

-- ============================================================
-- UI WindUI
-- ============================================================
local Window = WindUI:CreateWindow({
    Title = "Violence V2",
    IconThemed = true,
    Icon = "rbxassetid://104487529937663",
    Author = "Updated Core + Logger",
    Folder = "ViolenceV2_config",
    Size = UDim2.fromOffset(420, 350),
    SideBarWidth = 140,
    Transparent = true,
    Theme = "Dark",
    HasOutline = false,
    HideSearchBar = true,
    ScrollBarEnabled = true,
    User = { Enabled = true, Anonymous = false },
})

pcall(function() Window:SetToggleKey(Enum.KeyCode.K) end)
pcall(function() Window:Tag({ Title = "v2", Color = Color3.fromHex("#30ff6a") }) end)
pcall(function()
    Window:EditOpenButton({
        Title = "V2",
        Icon = "monitor",
        CornerRadius = UDim.new(0, 8),
        StrokeThickness = 2,
        Color = ColorSequence.new(Color3.fromRGB(30, 30, 30), Color3.fromRGB(255, 255, 255)),
        Draggable = true,
    })
end)

local PlayerTab = Window:Tab({ Title = "Player", Icon = "user" })
local EspTab    = Window:Tab({ Title = "ESP", Icon = "eye" })
local UtilTab   = Window:Tab({ Title = "Utility", Icon = "zap" })
local LogTab    = Window:Tab({ Title = "Logger", Icon = "info" })
pcall(function() Window:SelectTab(1) end)

-- Player tab
PlayerTab:Section({ Title = "Killer: Auto Attack", Icon = "swords" })
PlayerTab:Toggle({
    Title = "Auto Attack (Killer)",
    Value = false,
    Callback = function(v)
        C.autoAtk = v
        sysLog("autoAtk=" .. tostring(v))
    end,
})
PlayerTab:Slider({
    Title = "Attack Range",
    Value = { Min = 3, Max = 15, Default = 7 },
    Step = 1,
    Callback = function(v) C.atkRange = v end,
})
PlayerTab:Slider({
    Title = "Attack Cooldown",
    Value = { Min = 1, Max = 8, Default = 4 },
    Step = 1,
    Callback = function(v) C.atkCD = v end,
})

PlayerTab:Section({ Title = "Survivor: Auto Support", Icon = "zap" })
PlayerTab:Toggle({
    Title = "Auto Repair Generator",
    Value = false,
    Callback = function(v)
        C.autoRepair = v
        sysLog("autoRepair=" .. tostring(v) .. " (butuh generator <=10 studs)")
    end,
})
PlayerTab:Toggle({
    Title = "Auto Heal / Revive",
    Value = false,
    Callback = function(v)
        C.autoHeal = v
        sysLog("autoHeal=" .. tostring(v) .. " (butuh target <=8 studs)")
    end,
})

PlayerTab:Section({ Title = "Movement", Icon = "target" })
PlayerTab:Toggle({
    Title = "Speed Hack",
    Value = false,
    Callback = function(v)
        setSpeedOn(v)
        sysLog("speedOn=" .. tostring(v) .. " speed=" .. tostring(C.speed))
    end,
})
PlayerTab:Slider({
    Title = "Speed Value",
    Value = { Min = 16, Max = 120, Default = 24 },
    Step = 1,
    Callback = function(v)
        C.speed = v
        if C.speedOn then
            fireChangeOption()
            applySpeed()
        end
    end,
})
PlayerTab:Button({
    Title = "Matikan Semua Fitur",
    Callback = function()
        C.autoAtk = false
        C.autoRepair = false
        C.autoHeal = false
        C.espSurvivors = false
        C.espKillers = false
        C.espGen = false
        C.espPallet = false
        C.espHook = false
        C.espWindow = false
        C.antiSlow = false
        if C.fullbright or C.noFog then
            C.fullbright = false
            C.noFog = false
            refreshLighting()
        end
        if C.antiLag then
            C.antiLag = false
            refreshAntiLag()
        end
        if C.speedOn then setSpeedOn(false) end
        stopLogger()
        clearESP()
        notify("V2", "Semua fitur dimatikan")
    end,
})

-- ESP tab
EspTab:Section({ Title = "Player", Icon = "user" })
EspTab:Toggle({
    Title = "ESP Survivor",
    Value = false,
    Callback = function(v) C.espSurvivors = v end,
})
EspTab:Toggle({
    Title = "ESP Killer",
    Value = false,
    Callback = function(v) C.espKillers = v end,
})
EspTab:Toggle({
    Title = "Show Distance",
    Value = true,
    Callback = function(v) C.showDist = v end,
})

EspTab:Section({ Title = "Object", Icon = "package" })
EspTab:Toggle({
    Title = "ESP Generator (progress)",
    Value = false,
    Callback = function(v) C.espGen = v end,
})
EspTab:Toggle({
    Title = "ESP Pallet (Newpallet)",
    Value = false,
    Callback = function(v) C.espPallet = v end,
})
EspTab:Toggle({
    Title = "ESP Hook",
    Value = false,
    Callback = function(v) C.espHook = v end,
})
EspTab:Toggle({
    Title = "ESP Window / Vault",
    Value = false,
    Callback = function(v) C.espWindow = v end,
})

-- Utility tab
UtilTab:Section({ Title = "Movement / Lighting", Icon = "monitor" })
UtilTab:Toggle({
    Title = "Anti Slow / Anti Fall",
    Value = false,
    Callback = function(v)
        C.antiSlow = v
        sysLog("antiSlow=" .. tostring(v))
        if v then applyAntiSlowStates() end
    end,
})
UtilTab:Toggle({
    Title = "Fullbright",
    Value = false,
    Callback = function(v)
        C.fullbright = v
        refreshLighting()
    end,
})
UtilTab:Toggle({
    Title = "No Fog",
    Value = false,
    Callback = function(v)
        C.noFog = v
        refreshLighting()
    end,
})
UtilTab:Toggle({
    Title = "Anti Lag (Level01)",
    Value = false,
    Callback = function(v)
        C.antiLag = v
        refreshAntiLag()
    end,
})

-- Logger tab
LogTab:Section({ Title = "Remote Logger", Icon = "info" })
LogTab:Toggle({
    Title = "Logger ON (tulis violence_log.txt)",
    Value = false,
    Callback = function(v)
        if v then
            startLogger()
        else
            stopLogger()
        end
    end,
})
LogTab:Toggle({
    Title = "Log semua OnClientEvent (verbose)",
    Value = false,
    Callback = function(v)
        C.logAllIncoming = v
        sysLog("logAllIncoming=" .. tostring(v))
    end,
})
LogTab:Button({
    Title = "Flush Log Sekarang",
    Callback = function()
        flushLogger()
        notify("Logger", string.format("Flushed: %d baris", #logger.lines))
    end,
})
LogTab:Button({
    Title = "Hapus File Log",
    Callback = function()
        if type(writefile) == "function" then
            pcall(writefile, LOG_FILE, "")
        end
        notify("Logger", "File dikosongkan")
    end,
})
LogTab:Paragraph({
    Title = "Cara pakai logger",
    Desc = "ON-kan Logger, lakukan aksi manual di game (serang / parry / repair / heal / dll), lalu OFF-kan. File violence_log.txt ada di folder workspace executor. Kirim file itu ke chat untuk dianalisa.",
})

-- ============================================================
-- Cleanup / API
-- ============================================================
local function StopAll()
    running = false
    C.autoAtk = false
    C.autoRepair = false
    C.autoHeal = false
    C.espSurvivors = false
    C.espKillers = false
    C.espGen = false
    C.espPallet = false
    C.espHook = false
    C.espWindow = false
    C.antiSlow = false
    if C.speedOn then setSpeedOn(false) end
    if C.fullbright or C.noFog then
        C.fullbright = false
        C.noFog = false
        refreshLighting()
    end
    if C.antiLag then
        C.antiLag = false
        refreshAntiLag()
    end
    stopLogger()
    clearESP()
    pcall(function() charConn:Disconnect() end)
    if hookOK and mt then
        pcall(function()
            setreadonly(mt, false)
            if mt.__namecall == myNamecall then mt.__namecall = oldNamecall end
            if mt.__newindex == myNewIndex then mt.__newindex = oldNewIndex end
            setreadonly(mt, true)
        end)
    end
    pcall(function()
        if Window and Window.Destroy then Window:Destroy() end
    end)
end

getgenv().UHCoreV2 = {
    StopAll = StopAll,
    Settings = C,
    Logger = logger,
    StartLogger = startLogger,
    StopLogger = stopLogger,
    FlushLogger = flushLogger,
    LogFile = LOG_FILE,
    GetGenerators = getGenerators,
    GetPallets = getPallets,
    GetHooks = getHooks,
    GetWindows = getWindows,
    GetGenProgress = getGenProgress,
    IsKillerChar = isKillerChar,
}

notify("Violence V2", "Loader siap. Tab Player / ESP / Utility / Logger.")
