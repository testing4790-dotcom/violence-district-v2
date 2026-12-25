-- ============================================================
-- Dueling Grounds V1 (No Metatable Hook - Hitreg 100% Aman)
-- UI: WindUI (Mobile Draggable)
-- ============================================================

local prev = getgenv().DGCoreV1
if prev and prev.StopAll then
    pcall(prev.StopAll)
end

local Players    = game:GetService("Players")
local RS         = game:GetService("ReplicatedStorage")
local WS         = game:GetService("Workspace")
local Lighting   = game:GetService("Lighting")
local GuiService = game:GetService("GuiService")
local UIS        = game:GetService("UserInputService")
local VIM        = pcall(function() return game:GetService("VirtualInputManager") end) and game:GetService("VirtualInputManager") or nil
local LP         = Players.LocalPlayer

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
    -- Request (Client -> Server)
    StartBlock         = findRemote("PlayerCharacter", "Request", "StartBlock"),
    ReleaseBlock       = findRemote("PlayerCharacter", "Request", "ReleaseBlock"),
    StartDodge         = findRemote("PlayerCharacter", "Request", "StartDodge"),
    ResolveImpact      = findRemote("PlayerCharacter", "Request", "ResolveImpact"),
    StartStagger       = findRemote("PlayerCharacter", "Request", "StartStagger"),
    SetTargetSelection = findRemote("PlayerCharacter", "Request", "SetTargetSelection"),
    SetTargetLock      = findRemote("PlayerCharacter", "Request", "SetTargetLock"),
    RequestHitbox      = findRemote("PlayerCharacter", "Request", "RequestHitboxOnImpact"),
    -- Update (Server -> Client)
    RegisterImpact     = findRemote("PlayerCharacter", "Update", "RegisterImpact"),
    PostureBreak       = findRemote("Combat", "PostureBreak"),
}

-- ============================================================
-- Load WindUI
-- ============================================================
local WindUI
local okUI, errUI = pcall(function()
    WindUI = loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()
end)
if not okUI or not WindUI then
    warn("[DGCoreV1] Gagal load WindUI: " .. tostring(errUI))
    return
end

local function notify(title, content)
    pcall(function()
        WindUI:Notify({ Title = title, Content = content, Duration = 3 })
    end)
end

-- ============================================================
-- Config State
-- ============================================================
local C = {
    -- Combat
    autoAttack       = false,
    attackMode       = "Light", -- "Light", "Heavy", "Combo (3L+1H)"
    attackRange      = 11,
    attackDelay      = 0.65,
    attackIgnoreSafe = false,
    autoUltimate     = false,
    ultRange         = 14,
    autoCrit         = false,
    autoFace         = false,
    autoParryBlock   = false,
    autoParryInstant = false,
    autoDodge        = false,
    parryHold        = 0.22,
    parryCooldown    = 0.25,
    dodgeCooldown    = 0.55,
    -- Target Lock
    autoLock         = false,
    lockHard         = false,
    lockRange        = 55,
    lockOnlyCombat   = true,
    -- ESP
    espPlayers       = false,
    espOnlyCombat    = false,
    espShowStats     = true,
    espShowDist      = true,
    -- Utility
    fullbright       = false,
    noFog            = false,
    antiLag          = false,
    -- Safe Logger
    safeLogOn        = false,
    recordOutOn      = false,
}

-- ============================================================
-- Helpers khusus struktur Dueling Grounds
-- ============================================================
local function getLocalRoot()
    local rc = WS:FindFirstChild("RootCollider")
    if rc and rc:IsA("BasePart") then return rc end
    local pc = WS:FindFirstChild("Player_Client")
    if pc then
        local hrp = pc:FindFirstChild("HumanoidRootPart")
        if hrp then return hrp end
    end
    local ch = LP.Character
    return ch and ch:FindFirstChild("HumanoidRootPart") or nil
end

local function getEnemyWeapon(model)
    local mw = model:FindFirstChild("MountedWeapons")
    if mw then
        local first = mw:GetChildren()[1]
        if first then return first.Name end
    end
    return "?"
end

local function getEnemyName(model)
    local uid = model:GetAttribute("UserId")
    if type(uid) == "number" then
        local plr = Players:GetPlayerByUserId(uid)
        if plr then return plr.Name, plr end
    end
    local cid = model:GetAttribute("UniqueCharacterId")
    return "Player#" .. tostring(cid or "?"), nil
end

local function getEnemyModels()
    local list = {}
    for _, obj in ipairs(WS:GetChildren()) do
        if obj:IsA("Model") and obj.Name == "Player" then
            local uid = obj:GetAttribute("UserId")
            if uid ~= LP.UserId then
                local hrp = obj:FindFirstChild("HumanoidRootPart")
                if hrp then
                    table.insert(list, obj)
                end
            end
        end
    end
    return list
end

local function isEnemyAlive(model)
    local hp = model:GetAttribute("Health")
    if type(hp) == "number" then
        return hp > 0
    end
    local hum = model:FindFirstChildOfClass("Humanoid")
    return hum and hum.Health > 0
end

-- ============================================================
-- Auto Attack (Trigger tombol / input asli -> animasi + hitbox penuh)
-- ============================================================
local lastAutoAttack = 0
local lastAutoUlt = 0
local comboStep = 0

local function getMobileBtn(btnName)
    local pg = LP:FindFirstChild("PlayerGui")
    if not pg then return nil end
    local mc = pg:FindFirstChild("MobileControls")
    local br = mc and mc:FindFirstChild("BottomRightButtons")
    local btn = br and br:FindFirstChild(btnName)
    if btn and (btn:IsA("ImageButton") or btn:IsA("TextButton")) and btn.Visible then
        return btn
    end
    return nil
end

local function pressGuiButton(btn, holdSec)
    if not btn or not btn.Parent then return false end
    holdSec = holdSec or 0.06
    local fired = false

    -- 1. VirtualInputManager di titik tengah tombol
    -- Di HP (TouchEnabled), HANYA pakai SendTouchEvent supaya game tidak pindah ke mode Mouse!
    if VIM and btn.AbsoluteSize.X > 0 and btn.AbsoluteSize.Y > 0 then
        local insetOk, inset = pcall(function() return GuiService:GetGuiInset() end)
        local iy = (insetOk and inset) and inset.Y or 36
        local cx = btn.AbsolutePosition.X + btn.AbsoluteSize.X * 0.5
        local cy = btn.AbsolutePosition.Y + btn.AbsoluteSize.Y * 0.5 + iy
        if UIS.TouchEnabled then
            local touchId = math.random(100, 9999)
            local okTouch = pcall(function()
                VIM:SendTouchEvent(touchId, 0, cx, cy)
                task.delay(holdSec, function()
                    pcall(function() VIM:SendTouchEvent(touchId, 2, cx, cy) end)
                end)
            end)
            if okTouch then fired = true end
        else
            local okMouse = pcall(function()
                VIM:SendMouseButtonEvent(cx, cy, 0, true, game, 1)
                task.delay(holdSec, function()
                    pcall(function() VIM:SendMouseButtonEvent(cx, cy, 0, false, game, 1) end)
                end)
            end)
            if okMouse then fired = true end
        end
    end

    -- 2. firesignal: dipakai juga di HP karena handler serangan game mendengarkan
    --    MouseButton1Down; tanpa ini SendTouchEvent saja bisa memicu animasi
    --    tetapi hit/target tidak terdaftar (serangan terlihat "nebas angin").
    --    Kursor mouse PC dicegah lewat UIS.MouseIconEnabled=false di master loop.
    if type(firesignal) == "function" then
        pcall(function() firesignal(btn.MouseButton1Down); fired = true end)
        task.delay(holdSec, function()
            pcall(function() firesignal(btn.MouseButton1Up) end)
            pcall(function() firesignal(btn.Activated) end)
        end)
    end
    return fired
end

local function triggerNativeAttack(kind)
    local btn = getMobileBtn((kind == "Heavy") and "HeavyAttack" or "LightAttack")
    if btn then
        if pressGuiButton(btn, 0.06) then return true end
    end
    -- Fallback mouse click (PC / emulator)
    if kind == "Heavy" and type(mouse2click) == "function" then
        pcall(mouse2click)
        return true
    elseif kind ~= "Heavy" and type(mouse1click) == "function" then
        pcall(mouse1click)
        return true
    end
    return false
end

local function updateAutoAttack()
    if not C.autoAttack then return end
    local now = tick()
    if now - lastAutoAttack < C.attackDelay then return end
    local myRoot = getLocalRoot()
    if not myRoot then return end

    local nearest, nearestDist = nil, C.attackRange
    for _, m in ipairs(getEnemyModels()) do
        local safeOk = (not C.attackIgnoreSafe) or (m:GetAttribute("InSafeZone") ~= true)
        if isEnemyAlive(m) and safeOk then
            local hrp = m:FindFirstChild("HumanoidRootPart")
            if hrp then
                local d = (myRoot.Position - hrp.Position).Magnitude
                if d <= nearestDist then
                    nearestDist = d
                    nearest = hrp
                end
            end
        end
    end
    if not nearest then return end

    local kind = "Light"
    if C.attackMode == "Heavy" then
        kind = "Heavy"
    elseif C.attackMode == "Combo (3L+1H)" then
        comboStep = (comboStep % 4) + 1
        kind = (comboStep == 4) and "Heavy" or "Light"
    end

    lastAutoAttack = now
    triggerNativeAttack(kind)
end

local function updateAutoUltimate()
    if not C.autoUltimate then return end
    local now = tick()
    if now - lastAutoUlt < 1.0 then return end
    local ultBtn = getMobileBtn("Ultimate")
    if not ultBtn then return end

    local myRoot = getLocalRoot()
    if not myRoot then return end
    for _, m in ipairs(getEnemyModels()) do
        local safeOk = (not C.attackIgnoreSafe) or (m:GetAttribute("InSafeZone") ~= true)
        if isEnemyAlive(m) and safeOk then
            local hrp = m:FindFirstChild("HumanoidRootPart")
            if hrp and (myRoot.Position - hrp.Position).Magnitude <= C.ultRange then
                lastAutoUlt = now
                pressGuiButton(ultBtn, 0.08)
                return
            end
        end
    end
end

local function updateAutoFace()
    if not C.autoFace then return end
    local cam = WS.CurrentCamera
    local myRoot = getLocalRoot()
    if not cam or not myRoot then return end
    local bestHRP, bestDist = nil, math.max(C.attackRange + 8, 22)
    for _, m in ipairs(getEnemyModels()) do
        if isEnemyAlive(m) and m:GetAttribute("InSafeZone") ~= true then
            local hrp = m:FindFirstChild("HumanoidRootPart")
            if hrp then
                local d = (myRoot.Position - hrp.Position).Magnitude
                if d < bestDist then
                    bestDist = d
                    bestHRP = hrp
                end
            end
        end
    end
    if bestHRP then
        local camPos = cam.CFrame.Position
        local targetCF = CFrame.lookAt(camPos, bestHRP.Position)
        cam.CFrame = cam.CFrame:Lerp(targetCF, 0.35)
    end
end

local function dumpMobileButtons()
    local pg = LP:FindFirstChild("PlayerGui")
    if not pg then return end
    local out = { "[MOBILE BUTTONS DUMP] place=" .. tostring(game.PlaceId) }
    for _, d in ipairs(pg:GetDescendants()) do
        if (d:IsA("TextButton") or d:IsA("ImageButton")) and d.Visible then
            local full = d:GetFullName()
            if not string.find(string.lower(full), "windui", 1, true) then
                local txt = d:IsA("TextButton") and d.Text or ""
                out[#out + 1] = string.format("%s <%s> text=%q size=%dx%d",
                    full, d.ClassName, txt, math.floor(d.AbsoluteSize.X), math.floor(d.AbsoluteSize.Y))
            end
        end
    end
    if type(writefile) == "function" then
        pcall(writefile, "dg_buttons.txt", table.concat(out, "\n") .. "\n")
        notify("Button Dump", string.format("%d tombol -> dg_buttons.txt", #out - 1))
    else
        notify("Button Dump", "writefile tidak tersedia")
    end
end

-- ============================================================
-- Auto Parry & Auto Dodge (Tanpa hook metatable!)
-- ============================================================
local lastParryTime = 0
local lastDodgeTime = 0
local combatConns = {}

local function doBlockParry()
    local now = os.clock()
    if now - lastParryTime < C.parryCooldown then return end
    lastParryTime = now
    -- Prioritaskan tombol Block asli di HP agar animasi + state 100% sinkron
    local btn = getMobileBtn("Block")
    if btn and pressGuiButton(btn, C.parryHold) then
        return
    end
    if not R.StartBlock then return end
    pcall(function()
        R.StartBlock:FireServer({
            blockStrength = 1,
            startTime = now,
        })
    end)
    task.delay(C.parryHold, function()
        if R.ReleaseBlock then
            pcall(function() R.ReleaseBlock:FireServer() end)
        end
    end)
end

local function doDodge(dir)
    local now = os.clock()
    if now - lastDodgeTime < C.dodgeCooldown then return end
    lastDodgeTime = now
    -- Prioritaskan tombol Dodge asli di HP
    local btn = getMobileBtn("Dodge")
    if btn and pressGuiButton(btn, 0.06) then
        return
    end
    if not R.StartDodge then return end
    local d = dir
    if typeof(d) ~= "Vector3" or d.Magnitude < 0.01 then
        local root = getLocalRoot()
        d = root and root.CFrame.RightVector or Vector3.new(1, 0, 0)
    else
        d = Vector3.new(-d.Z, 0, d.X).Unit
    end
    pcall(function()
        R.StartDodge:FireServer({
            dodgeStamina = 1,
            direction = d,
            isReverse = false,
            startTime = now,
            actionId = "1",
        })
    end)
end

if R.RequestHitbox and R.RequestHitbox:IsA("RemoteEvent") then
    local c = R.RequestHitbox.OnClientEvent:Connect(function(...)
        if C.autoParryBlock then
            doBlockParry()
        elseif C.autoDodge then
            doDodge(nil)
        end
    end)
    table.insert(combatConns, c)
end

if R.RegisterImpact and R.RegisterImpact:IsA("RemoteEvent") then
    local c = R.RegisterImpact.OnClientEvent:Connect(function(impactId, data)
        if not C.autoParryInstant then return end
        if type(impactId) ~= "string" or type(data) ~= "table" then return end
        local results = data.impactResults
        if type(results) == "table" and results.Parry and R.ResolveImpact then
            local now = os.clock()
            local dir = data.generalDirection or Vector3.new(0, 0, -1)
            pcall(function()
                R.ResolveImpact:FireServer(
                    impactId,
                    "Parry",
                    {
                        slideDirection = dir,
                        staggerKnockback = 1,
                        staggerType = "Parry",
                        animationDirection = "Left",
                    },
                    {
                        startTime = now - 0.02,
                        endTime = now,
                    }
                )
            end)
            if R.StartStagger then
                pcall(function()
                    R.StartStagger:FireServer({
                        animationDirection = "Left",
                        actionId = "0",
                        staggerType = "Parry",
                    })
                end)
            end
        elseif C.autoDodge and R.ResolveImpact then
            local now = os.clock()
            pcall(function()
                R.ResolveImpact:FireServer(
                    impactId,
                    "Dodge",
                    nil,
                    {
                        startTime = now - 0.01,
                        endTime = now,
                    }
                )
            end)
        end
    end)
    table.insert(combatConns, c)
end

-- Auto Critical Strike saat Posture musuh pecah
if R.PostureBreak and R.PostureBreak:IsA("RemoteEvent") then
    local c = R.PostureBreak.OnClientEvent:Connect(function(victim)
        if not C.autoCrit then return end
        if typeof(victim) ~= "Instance" or not victim:IsA("Model") then return end
        if victim:GetAttribute("UserId") == LP.UserId then return end
        local myRoot = getLocalRoot()
        local vRoot = victim:FindFirstChild("HumanoidRootPart")
        if myRoot and vRoot and (myRoot.Position - vRoot.Position).Magnitude <= 16 then
            task.delay(0.08, function()
                triggerNativeAttack("Light")
            end)
        end
    end)
    table.insert(combatConns, c)
end

-- ============================================================
-- Auto Lock Target
-- ============================================================
local currentLockedHRP = nil

local function clearTargetLock()
    if currentLockedHRP ~= nil then
        currentLockedHRP = nil
        if R.SetTargetSelection then pcall(function() R.SetTargetSelection:FireServer(nil) end) end
        if R.SetTargetLock then pcall(function() R.SetTargetLock:FireServer(nil) end) end
    end
end

local function updateAutoLock()
    if not C.autoLock then
        clearTargetLock()
        return
    end
    local myRoot = getLocalRoot()
    if not myRoot then return end

    local bestHRP, bestDist = nil, C.lockRange
    for _, m in ipairs(getEnemyModels()) do
        if isEnemyAlive(m) then
            local inSafe = m:GetAttribute("InSafeZone") == true
            if (not C.lockOnlyCombat) or (not inSafe) then
                local hrp = m:FindFirstChild("HumanoidRootPart")
                if hrp then
                    local d = (myRoot.Position - hrp.Position).Magnitude
                    if d <= bestDist then
                        bestDist = d
                        bestHRP = hrp
                    end
                end
            end
        end
    end

    if bestHRP ~= currentLockedHRP then
        currentLockedHRP = bestHRP
        if R.SetTargetSelection then
            pcall(function() R.SetTargetSelection:FireServer(bestHRP) end)
        end
        if C.lockHard and R.SetTargetLock then
            pcall(function() R.SetTargetLock:FireServer(bestHRP) end)
        end
    end
end

-- ============================================================
-- ESP + HUD Combat (HP, Posture, Ult, Weapon, Dist)
-- ============================================================
local activeHL, activeTags = {}, {}

local function setHL(inst, color)
    local h = inst:FindFirstChild("DG_V1_HL")
    if not h then
        h = Instance.new("Highlight")
        h.Name = "DG_V1_HL"
        h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
        h.Parent = inst
    end
    h.FillColor = color
    h.OutlineColor = color
    h.FillTransparency = 0.78
    h.OutlineTransparency = 0.1
end

local function setTag(head, text, color)
    local b = head:FindFirstChild("DG_V1_Tag")
    if not b then
        b = Instance.new("BillboardGui")
        b.Name = "DG_V1_Tag"
        b.Size = UDim2.new(0, 210, 0, 44)
        b.StudsOffset = Vector3.new(0, 3.2, 0)
        b.AlwaysOnTop = true
        b.Parent = head

        local l = Instance.new("TextLabel")
        l.Name = "Label"
        l.Size = UDim2.fromScale(1, 1)
        l.BackgroundTransparency = 1
        l.TextScaled = true
        l.TextWrapped = true
        l.TextColor3 = color
        l.TextStrokeTransparency = 0.15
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

local function prune(active, desired, childName)
    local rem = {}
    for inst in pairs(active) do
        if not desired[inst] or not inst.Parent then
            table.insert(rem, inst)
        end
    end
    for _, inst in ipairs(rem) do
        local ch = inst:FindFirstChild(childName)
        if ch then pcall(function() ch:Destroy() end) end
        active[inst] = nil
    end
end

local function clearESP()
    for inst in pairs(activeHL) do
        local h = inst:FindFirstChild("DG_V1_HL")
        if h then pcall(function() h:Destroy() end) end
    end
    activeHL = {}
    for head in pairs(activeTags) do
        local b = head:FindFirstChild("DG_V1_Tag")
        if b then pcall(function() b:Destroy() end) end
    end
    activeTags = {}
end

local function updateESP()
    local desiredHL, desiredTags = {}, {}
    local myRoot = getLocalRoot()

    if C.espPlayers then
        for _, m in ipairs(getEnemyModels()) do
            local hrp = m:FindFirstChild("HumanoidRootPart")
            local head = m:FindFirstChild("Head")
            local inSafe = m:GetAttribute("InSafeZone") == true
            local inCombat = m:GetAttribute("InCombat") == true

            if hrp and head and ((not C.espOnlyCombat) or (not inSafe)) then
                local hp    = tonumber(m:GetAttribute("Health")) or 0
                local maxHp = tonumber(m:GetAttribute("MaxHealth")) or 100
                local post  = tonumber(m:GetAttribute("Posture")) or 0
                local maxP  = tonumber(m:GetAttribute("MaxPosture")) or 100
                local ult   = tonumber(m:GetAttribute("UltimateEnergy")) or 0

                local color
                if inSafe then
                    color = Color3.fromRGB(130, 190, 255)
                elseif maxP > 0 and (post / maxP) <= 0.3 then
                    color = Color3.fromRGB(255, 190, 40) -- posture hampir pecah
                elseif inCombat then
                    color = Color3.fromRGB(255, 70, 70)
                else
                    color = Color3.fromRGB(255, 130, 80)
                end

                desiredHL[m] = color

                local name = getEnemyName(m)
                local wep = getEnemyWeapon(m)
                local line1 = string.format("%s [%s]", name, wep)
                if C.espShowDist and myRoot then
                    line1 = line1 .. " " .. math.floor((myRoot.Position - hrp.Position).Magnitude) .. "m"
                end

                local text = line1
                if C.espShowStats then
                    text = line1 .. string.format("\nHP:%d/%d | P:%d/%d | U:%d",
                        math.floor(hp), math.floor(maxHp),
                        math.floor(post), math.floor(maxP),
                        math.floor(ult))
                end

                desiredTags[head] = { text = text, color = color }
            end
        end
    end

    for inst, col in pairs(desiredHL) do
        if inst.Parent then
            setHL(inst, col)
            activeHL[inst] = true
        end
    end
    prune(activeHL, desiredHL, "DG_V1_HL")

    for head, d in pairs(desiredTags) do
        if head.Parent then
            setTag(head, d.text, d.color)
            activeTags[head] = true
        end
    end
    prune(activeTags, desiredTags, "DG_V1_Tag")
end

-- ============================================================
-- Visual (Fullbright / NoFog / AntiLag)
-- ============================================================
local LIGHT_PROPS = {
    "FogEnd", "FogStart", "FogColor", "Brightness", "ClockTime",
    "GlobalShadows", "Ambient", "OutdoorAmbient", "ExposureCompensation",
}
local origLight = nil

local function saveLight()
    if origLight then return end
    origLight = { atmos = {}, blur = {} }
    for _, k in ipairs(LIGHT_PROPS) do
        local ok, v = pcall(function() return Lighting[k] end)
        if ok then origLight[k] = v end
    end
    for _, v in ipairs(Lighting:GetChildren()) do
        if v:IsA("Atmosphere") then
            origLight.atmos[v] = { Density = v.Density, Offset = v.Offset, Haze = v.Haze, Glare = v.Glare }
        elseif v:IsA("BlurEffect") then
            origLight.blur[v] = { Enabled = v.Enabled, Size = v.Size }
        end
    end
end

local function restoreLight()
    if not origLight then return end
    for _, k in ipairs(LIGHT_PROPS) do
        if origLight[k] ~= nil then pcall(function() Lighting[k] = origLight[k] end) end
    end
    for a, d in pairs(origLight.atmos) do
        if a.Parent then
            pcall(function() a.Density = d.Density; a.Offset = d.Offset; a.Haze = d.Haze; a.Glare = d.Glare end)
        end
    end
    for b, d in pairs(origLight.blur) do
        if b.Parent then pcall(function() b.Enabled = d.Enabled; b.Size = d.Size end) end
    end
end

local function refreshLight()
    if not C.fullbright and not C.noFog then
        if origLight then restoreLight(); origLight = nil end
        return
    end
    saveLight()
    restoreLight()
    if C.fullbright then
        pcall(function()
            Lighting.ClockTime = 12
            Lighting.Brightness = 2
            Lighting.Ambient = Color3.fromRGB(130, 130, 140)
            Lighting.OutdoorAmbient = Color3.fromRGB(140, 140, 150)
        end)
    end
    if C.noFog then
        pcall(function()
            Lighting.FogEnd = 9999
            Lighting.FogStart = 0
        end)
        for _, v in ipairs(Lighting:GetChildren()) do
            if v:IsA("Atmosphere") then
                pcall(function() v.Density = 0.05; v.Haze = 0; v.Glare = 0 end)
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
-- Safe Event Logger (Hanya OnClientEvent, TANPA hook __namecall!)
-- ============================================================
local SAFE_LOG_FILE = "dg_safe_log.txt"
local slog = { on = false, lines = {}, buf = {}, conns = {}, t0 = 0, outHooked = false, oldNC = nil, myNC = nil, mt = nil }
local OUT_NOISE = {
    UpdateCharacterCFrame = true,
    SetDesiredLookDirection = true,
    SetDesiredMoveDirection = true,
    UpdateDistanceTraveled = true,
    UpdateResetCountdown = true,
    UpdateCharacterBatchCFrame = true,
    UpdatePing = true,
}

local function ser(v, d)
    d = d or 0
    local t = typeof(v)
    if t == "string" then return string.format("%q", v)
    elseif t == "number" or t == "boolean" or t == "nil" then return tostring(v)
    elseif t == "Instance" then return v:GetFullName() .. "<" .. v.ClassName .. ">"
    elseif t == "table" and d < 3 then
        local p, n = {}, 0
        for k, val in pairs(v) do
            n = n + 1
            if n > 18 then p[#p + 1] = "..." break end
            p[#p + 1] = ser(k, d + 1) .. "=" .. ser(val, d + 1)
        end
        return "{" .. table.concat(p, ", ") .. "}"
    end
    return tostring(v)
end

local function flushSafeLog()
    if #slog.buf == 0 then return end
    local chunk = table.concat(slog.buf, "\n") .. "\n"
    slog.buf = {}
    if type(appendfile) == "function" then
        pcall(appendfile, SAFE_LOG_FILE, chunk)
    elseif type(writefile) == "function" then
        pcall(writefile, SAFE_LOG_FILE, table.concat(slog.lines, "\n") .. "\n")
    end
end

local function startSafeLog()
    if slog.on then return end
    slog.on = true
    slog.lines, slog.buf, slog.conns = {}, {}, {}
    slog.t0 = os.clock()
    if type(writefile) == "function" then pcall(writefile, SAFE_LOG_FILE, "") end
    local hdr = string.format("[START SAFE LOG] place=%d time=%d", game.PlaceId, os.time())
    slog.lines[1] = hdr
    slog.buf[1] = hdr

    local watch = { "PlayerCharacter", "Combat", "Match", "SpecialAnimation" }
    for _, fn in ipairs(watch) do
        local f = RemotesRoot and RemotesRoot:FindFirstChild(fn)
        if f then
            for _, r in ipairs(f:GetDescendants()) do
                if r:IsA("RemoteEvent") or r:IsA("UnreliableRemoteEvent") then
                    local rel = r:GetFullName():gsub("^ReplicatedStorage%.Remotes%.?", "")
                    local ok, c = pcall(function()
                        return r.OnClientEvent:Connect(function(...)
                            if not slog.on then return end
                            local args = {...}
                            local n = select("#", ...)
                            local p = {}
                            for i = 1, n do p[i] = ser(args[i], 0) end
                            local line = string.format("[%.3f] IN %s(%s)", os.clock() - slog.t0, rel, table.concat(p, ", "))
                            slog.lines[#slog.lines + 1] = line
                            slog.buf[#slog.buf + 1] = line
                        end)
                    end)
                    if ok and c then table.insert(slog.conns, c) end
                end
            end
        end
    end
    notify("Safe Logger", "ON -> " .. SAFE_LOG_FILE)
end

local function stopSafeLog()
    if not slog.on then return end
    slog.on = false
    flushSafeLog()
    for _, c in ipairs(slog.conns) do pcall(function() c:Disconnect() end) end
    slog.conns = {}
    notify("Safe Logger", string.format("OFF (%d baris -> %s)", #slog.lines, SAFE_LOG_FILE))
end

-- Hook OUT On-Demand (hanya aktif saat toggle ON, langsung dilepas saat OFF)
local function startOutRecord()
    if slog.outHooked then return end
    if not slog.on then startSafeLog() end
    local okMt, mt = pcall(getrawmetatable, game)
    if not okMt or not mt or not mt.__namecall or not newcclosure then
        notify("Record OUT", "Executor tidak mendukung hook metatable")
        return
    end
    slog.mt = mt
    slog.oldNC = mt.__namecall
    slog.myNC = newcclosure(function(self, ...)
        local m = getnamecallmethod()
        if C.recordOutOn and (m == "FireServer" or m == "InvokeServer") and typeof(self) == "Instance" then
            if not OUT_NOISE[self.Name] then
                local args = {...}
                local n = select("#", ...)
                pcall(function()
                    local rel = self:GetFullName():gsub("^ReplicatedStorage%.Remotes%.?", "")
                    local p = {}
                    for i = 1, n do p[i] = ser(args[i], 0) end
                    local line = string.format("[%.3f] OUT %s %s(%s)", os.clock() - slog.t0, m, rel, table.concat(p, ", "))
                    slog.lines[#slog.lines + 1] = line
                    slog.buf[#slog.buf + 1] = line
                end)
            end
        end
        return slog.oldNC(self, ...)
    end)
    local ok = pcall(function()
        setreadonly(mt, false)
        mt.__namecall = slog.myNC
        setreadonly(mt, true)
    end)
    if ok then
        slog.outHooked = true
        notify("Record OUT", "ON (sementara) -> " .. SAFE_LOG_FILE)
    end
end

local function stopOutRecord()
    if not slog.outHooked then return end
    slog.outHooked = false
    pcall(function()
        if slog.mt and slog.mt.__namecall == slog.myNC then
            setreadonly(slog.mt, false)
            slog.mt.__namecall = slog.oldNC
            setreadonly(slog.mt, true)
        end
    end)
    flushSafeLog()
    notify("Record OUT", "OFF & hook dilepas (hitreg normal)")
end

-- ============================================================
-- Master Loop
-- ============================================================
local running = true
local lastESP, lastLock, lastAtk, lastUlt, lastFlush = 0, 0, 0, 0, 0

task.spawn(function()
    while running do
        local now = tick()
        -- Sembunyikan kursor mouse PC di layar HP
        if UIS.TouchEnabled and UIS.MouseIconEnabled then
            pcall(function() UIS.MouseIconEnabled = false end)
        end
        if C.autoFace then
            pcall(updateAutoFace)
        end
        if C.autoUltimate and now - lastUlt >= 0.12 then
            lastUlt = now
            pcall(updateAutoUltimate)
        end
        if C.autoAttack and now - lastAtk >= 0.08 then
            lastAtk = now
            pcall(updateAutoAttack)
        end
        if now - lastESP >= 0.25 then
            lastESP = now
            pcall(updateESP)
        end
        if now - lastLock >= 0.15 then
            lastLock = now
            pcall(updateAutoLock)
        end
        if slog.on and now - lastFlush >= 1 then
            lastFlush = now
            pcall(flushSafeLog)
        end
        task.wait(0.04)
    end
end)

-- ============================================================
-- WindUI (Mobile Draggable)
-- ============================================================
local Window = WindUI:CreateWindow({
    Title = "Dueling Grounds V1",
    IconThemed = true,
    Author = "No-Hook Safe Core",
    Folder = "DG_V1_config",
    Size = UDim2.fromOffset(420, 350),
    SideBarWidth = 135,
    Transparent = true,
    Theme = "Dark",
    HasOutline = false,
    HideSearchBar = true,
    ScrollBarEnabled = true,
    User = { Enabled = true, Anonymous = false },
})

pcall(function() Window:SetToggleKey(Enum.KeyCode.K) end)
pcall(function() Window:Tag({ Title = "v1-safe", Color = Color3.fromHex("#30ff6a") }) end)
pcall(function()
    Window:EditOpenButton({
        Title = "DG",
        Icon = "swords",
        CornerRadius = UDim.new(0, 8),
        StrokeThickness = 2,
        Color = ColorSequence.new(Color3.fromRGB(30, 30, 30), Color3.fromRGB(255, 255, 255)),
        Draggable = true,
    })
end)

local CombatTab = Window:Tab({ Title = "Combat", Icon = "swords" })
local EspTab    = Window:Tab({ Title = "ESP", Icon = "eye" })
local UtilTab   = Window:Tab({ Title = "Utility", Icon = "zap" })
local LogTab    = Window:Tab({ Title = "Logger", Icon = "info" })
pcall(function() Window:SelectTab(1) end)

-- Combat Tab
CombatTab:Section({ Title = "Auto Attack (Animasi Asli + Jarak Hitbox)", Icon = "swords" })
CombatTab:Toggle({
    Title = "Auto Attack (Dalam Jarak)",
    Value = false,
    Callback = function(v) C.autoAttack = v end,
})
CombatTab:Dropdown({
    Title = "Mode Serangan",
    Values = { "Light", "Heavy", "Combo (3L+1H)" },
    Callback = function(v) C.attackMode = v end,
})
CombatTab:Slider({
    Title = "Jarak Hitbox (studs)",
    Value = { Min = 5, Max = 20, Default = 11 },
    Step = 1,
    Callback = function(v) C.attackRange = v end,
})
CombatTab:Slider({
    Title = "Jeda Serang (ms)",
    Value = { Min = 300, Max = 1500, Default = 650 },
    Step = 50,
    Callback = function(v) C.attackDelay = v / 1000 end,
})
CombatTab:Toggle({
    Title = "Skip Musuh di SafeZone",
    Value = false,
    Callback = function(v) C.attackIgnoreSafe = v end,
})
CombatTab:Toggle({
    Title = "Auto Ultimate (Saat Tombol Ult Muncul)",
    Value = false,
    Callback = function(v) C.autoUltimate = v end,
})
CombatTab:Slider({
    Title = "Jarak Auto Ultimate (studs)",
    Value = { Min = 6, Max = 28, Default = 14 },
    Step = 1,
    Callback = function(v) C.ultRange = v end,
})
CombatTab:Toggle({
    Title = "Auto Critical (Saat Posture Musuh Pecah)",
    Value = false,
    Callback = function(v) C.autoCrit = v end,
})
CombatTab:Toggle({
    Title = "Auto Aim Kamera ke Musuh",
    Value = false,
    Callback = function(v) C.autoFace = v end,
})
CombatTab:Button({
    Title = "Tes Pencet LIGHT (Cek Jarak & Tombol)",
    Callback = function()
        local btn = getMobileBtn("LightAttack")
        local myRoot = getLocalRoot()
        local enemies = getEnemyModels()
        local minD = 9999
        for _, m in ipairs(enemies) do
            local hrp = m:FindFirstChild("HumanoidRootPart")
            if hrp and myRoot then
                local d = (myRoot.Position - hrp.Position).Magnitude
                if d < minD then minD = d end
            end
        end
        local ok = btn and pressGuiButton(btn, 0.08) or false
        notify("Tes LIGHT", string.format("Btn=%s | Musuh=%d | Terdekat=%.1fm | Klik=%s",
            btn and "ADA" or "HILANG", #enemies, minD, tostring(ok)))
    end,
})

CombatTab:Section({ Title = "Defense (Tanpa Hook Hitreg Aman)", Icon = "shield" })
CombatTab:Toggle({
    Title = "Auto Parry (StartBlock)",
    Value = false,
    Callback = function(v) C.autoParryBlock = v end,
})
CombatTab:Toggle({
    Title = "Instant Parry (ResolveImpact - Eksperimen)",
    Value = false,
    Callback = function(v) C.autoParryInstant = v end,
})
CombatTab:Toggle({
    Title = "Auto Dodge (StartDodge)",
    Value = false,
    Callback = function(v) C.autoDodge = v end,
})
CombatTab:Slider({
    Title = "Durasi Tahan Parry (ms)",
    Value = { Min = 100, Max = 500, Default = 220 },
    Step = 10,
    Callback = function(v) C.parryHold = v / 1000 end,
})

CombatTab:Section({ Title = "Target Lock", Icon = "target" })
CombatTab:Toggle({
    Title = "Auto Lock Musuh Terdekat",
    Value = false,
    Callback = function(v)
        C.autoLock = v
        if not v then clearTargetLock() end
    end,
})
CombatTab:Toggle({
    Title = "Hard Lock (SetTargetLock)",
    Value = false,
    Callback = function(v) C.lockHard = v end,
})
CombatTab:Toggle({
    Title = "Abaikan Musuh di SafeZone",
    Value = true,
    Callback = function(v) C.lockOnlyCombat = v end,
})
CombatTab:Slider({
    Title = "Jarak Lock (studs)",
    Value = { Min = 15, Max = 120, Default = 55 },
    Step = 5,
    Callback = function(v) C.lockRange = v end,
})

-- ESP Tab
EspTab:Section({ Title = "Player ESP & Combat HUD", Icon = "eye" })
EspTab:Toggle({
    Title = "ESP Musuh",
    Value = false,
    Callback = function(v)
        C.espPlayers = v
        if not v then clearESP() end
    end,
})
EspTab:Toggle({
    Title = "Tampilkan HP / Posture / Ult",
    Value = true,
    Callback = function(v) C.espShowStats = v end,
})
EspTab:Toggle({
    Title = "Tampilkan Jarak",
    Value = true,
    Callback = function(v) C.espShowDist = v end,
})
EspTab:Toggle({
    Title = "Sembunyikan Pemain di SafeZone",
    Value = false,
    Callback = function(v) C.espOnlyCombat = v end,
})

-- Utility Tab
UtilTab:Section({ Title = "Visual & Performa", Icon = "monitor" })
UtilTab:Toggle({
    Title = "Fullbright",
    Value = false,
    Callback = function(v) C.fullbright = v; refreshLight() end,
})
UtilTab:Toggle({
    Title = "No Fog",
    Value = false,
    Callback = function(v) C.noFog = v; refreshLight() end,
})
UtilTab:Toggle({
    Title = "Anti Lag (Level01)",
    Value = false,
    Callback = function(v) C.antiLag = v; refreshAntiLag() end,
})
UtilTab:Button({
    Title = "Matikan Semua Fitur",
    Callback = function()
        C.autoParryBlock = false
        C.autoAttack = false
        C.autoUltimate = false
        C.autoCrit = false
        C.autoFace = false
        C.autoParryInstant = false
        C.autoDodge = false
        C.autoLock = false
        C.espPlayers = false
        C.fullbright = false
        C.noFog = false
        C.antiLag = false
        C.recordOutOn = false
        clearTargetLock()
        clearESP()
        refreshLight()
        refreshAntiLag()
        stopOutRecord()
        stopSafeLog()
        notify("DG V1", "Semua fitur dimatikan")
    end,
})

-- Logger Tab
LogTab:Section({ Title = "Safe Event Logger (Server -> Client)", Icon = "info" })
LogTab:Toggle({
    Title = "Safe Logger ON (dg_safe_log.txt)",
    Value = false,
    Callback = function(v)
        C.safeLogOn = v
        if v then startSafeLog() else stopSafeLog() end
    end,
})
LogTab:Toggle({
    Title = "Record OUT (PERINGATAN: matikan saat duel!)",
    Value = false,
    Callback = function(v)
        C.recordOutOn = v
        if v then startOutRecord() else stopOutRecord() end
    end,
})
LogTab:Button({
    Title = "Scan Tombol Mobile (dg_buttons.txt)",
    Callback = function() dumpMobileButtons() end,
})
LogTab:Paragraph({
    Title = "Info Hitreg",
    Desc = "Default TANPA hook metatable (hitreg 100% normal). Auto Attack menekan tombol asli game agar animasi + hitbox jalan natural. Nyalakan Record OUT sebentar saja saat mau rekam argumen Ultimate/Critical.",
})

-- ============================================================
-- Cleanup
-- ============================================================
local function StopAll()
    running = false
    C.autoAttack = false
    C.autoUltimate = false
    C.autoCrit = false
    C.autoFace = false
    C.autoParryBlock = false
    C.autoParryInstant = false
    C.autoDodge = false
    C.autoLock = false
    C.espPlayers = false
    C.fullbright = false
    C.noFog = false
    C.antiLag = false
    C.recordOutOn = false
    clearTargetLock()
    clearESP()
    refreshLight()
    refreshAntiLag()
    stopOutRecord()
    stopSafeLog()
    for _, c in ipairs(combatConns) do pcall(function() c:Disconnect() end) end
    combatConns = {}
    pcall(function() if Window and Window.Destroy then Window:Destroy() end end)
end

getgenv().DGCoreV1 = {
    StopAll = StopAll,
    Settings = C,
}

notify("Dueling Grounds V1", "Siap! Hitreg aman (tanpa hook metatable).")
