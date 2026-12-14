repeat wait() until game:IsLoaded()

if game.PlaceId ~= 79546208627805 and game.PlaceId ~= 126509999114328 then
    return
end

-- Main Script - Auto Farm Manager
-- Sugar Hub - Auto Farm System

-- ============================================
-- LOGGING
--   Log.dev(...)          debug output. Silent by default; shown when DEV_PRINT below is true
--                         or when DevPrint = true is set in _G.Config.
--   Log.err(reason, next) always shown, format: "Error : <what happened> / <what happens next>"
-- Always shown (plain print): Version, Sugar Hub Started/Complete, current map, [Quest] Done, [Teleport]
-- Class modules get the same logger through _G.WSM_Log.
-- The game debug line "is player, return yes? false" is hidden by the hook block right below (shown + traced when DevPrint = true).
-- ============================================
do
    local DEV_PRINT = false -- set true here to see every debug print
    local Log = {}
    function Log.dev(...)
        local cfg = _G.Config
        if DEV_PRINT or (type(cfg) == "table" and cfg.DevPrint == true) then
            print(...)
        end
    end
    function Log.err(reason, nextStep)
        warn("Error : " .. tostring(reason) .. " / " .. tostring(nextStep))
    end
    _G.WSM_Log = Log
end

-- ============================================
-- HIDE "is player, return yes?" and "make explosive" (game debug lines)
-- The game prints this line once per shot. Only a message whose FIRST argument contains both
-- "is player" and "return yes" is dropped; every other print/warn passes through untouched.
-- A message whose first argument contains "make explosive" is dropped the same way.
-- With DevPrint = true the line is NOT hidden: it passes through and the first 3 callers are traced,
-- so the source can be found. Needs hookfunction + newcclosure; without them nothing is hooked.
-- Only reaches print/warn calls made from this Lua VM (another VM/Actor is not covered).
-- ============================================
do
    if hookfunction and newcclosure and not _G.WSM_IsPlayerHook then
        _G.WSM_IsPlayerHook = true
        local traced = 0
        local function install(fn)
            local old
            old = hookfunction(fn, newcclosure(function(...)
                local first = ...
                if type(first) == "string" then
                    local low = first:lower()
                    -- "make explosive" (game debug line): hidden unless DevPrint = true
                    if low:find("make explosive", 1, true) then
                        local cfgE = _G.Config
                        if type(cfgE) == "table" and cfgE.DevPrint == true then
                            return old(...)
                        end
                        return -- hidden
                    end
                    if low:find("is player", 1, true) and low:find("return yes", 1, true) then
                        local cfg = _G.Config
                        if type(cfg) == "table" and cfg.DevPrint == true then
                            if traced < 3 then
                                traced += 1
                                local lines = { "[Trace] is-player message #" .. traced .. ", callers:" }
                                for level = 2, 8 do
                                    local src, line, name = debug.info(level, "sln")
                                    if not src then break end
                                    lines[#lines + 1] = string.format("  level %d: %s : line %s : %s",
                                        level, tostring(src), tostring(line), tostring(name))
                                end
                                old(table.concat(lines, "\n"))
                            end
                            return old(...)
                        end
                        return -- hidden
                    end
                end
                return old(...)
            end))
        end
        pcall(install, print)
        pcall(install, warn)
    end
end

local Log = _G.WSM_Log

print("Version - 1.2.28 (Test)")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local LocalPlayer = Players.LocalPlayer

print("=== Sugar Hub Started ===")
print("[Map] " .. (game.PlaceId == 79546208627805 and "Lobby" or "Farm map"))

-- ============================================
-- RETRY: ถ้าสคริปต์บูตไม่จบใน BOOT_TIMEOUT วิ = TP กลับ Lobby (79546208627805) แล้วลองใหม่
-- ไม่ใช่ rejoin แมพเดิม เพราะตอนนี้สคริปต์ค้ายอยู่ใน Farm Map ที่โดน Step 3.7 ล้างแล้ว
-- ต้องอยู่ใน task.spawn แยก thread ไม่งั้น error หรือค้างใน main body จะฆ่าตัวนี้ตายไปด้วย
-- os.clock() ใช้ไม่ได้ = นับเป็น CPU time ไม่ใช่เวลาจริง -> ใช้ tick()
-- ปลดที่ _G.KaitunExecuted = true (ตอน STEP 3 หา firePart เจอ = บูตครบทุกขั้น)
-- ============================================
local BOOT_TIMEOUT = 30
task.spawn(function()
    local started = tick()
    local attempt = 0
    while not _G.KaitunExecuted do
        if (tick() - started) > BOOT_TIMEOUT then
            attempt += 1
            Log.err(("[Retry] boot not finished in %ds"):format(BOOT_TIMEOUT),
                ("teleporting to Lobby and retrying (try #%d)"):format(attempt))
            pcall(function()
                game:GetService("TeleportService"):Teleport(79546208627805, LocalPlayer)
            end)
            task.wait(5)
            started = tick()
        end
        task.wait(1)
    end
end)

-- ============================================
-- GOD MODE: กันดาเมจพื้นฐาน (เปิดเฉพาะ Farm Map ตั้งแต่เริ่มเกม พร้อมกับ Watchers)
-- กลบ remote รายงานความเสียหายจาก client -> server (แบบเดียวกับ Player.lua ใน UI Toggle)
-- กันได้: กระสุน NPC, melee (wolf/bear/cultist), กับดัก, ฟ้าผ่า, ค้างคาว, นกเค้าแมว, ลูกธนู
-- หมายเหตุ: ดาเมจที่ server หักเอง (เช่น Frog) กลบไม่ได้จาก client
-- ============================================
local blockedDamage = {
    NPCProjectileDamagePlayer = true, -- กระสุนระยะไกล
    NPCProjectileDamagePet    = true, -- กระสุนโดนเพ็ท
    ClientTriggerNPCAttack    = true, -- melee ระยะใกล้ (wolf/bear/cultist ฯลฯ)
    JungleSpikeTrapDamage     = true, -- กับดักหนาม
    RamChargePlayer           = true, -- ถูกพุ่งชน (Ram/สัตว์ชน)
    CheckLightningDamage      = true, -- ไฟฟ้าฝน — WeatherEffectModule
    HitByBatScream            = true, -- ค้างคาวกรีด — BatClient
    OwlChasePlayer            = true, -- นกเค้าแมวโฉบ — OwlModuleClient
    TriggerArrowTrap          = true, -- กับดักลูกศรป่าดงดิบ — ArrowTrapClient
}

local oldNamecall
local godModeEnabled = true -- God Mode เปิดตลอดตั้งแต่เริ่มเกม

oldNamecall = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
    if godModeEnabled and game.PlaceId ~= 79546208627805 -- เปิดเฉพาะ Farm Map (Lobby = ปล่อยโจมตีปกติ)
        and getnamecallmethod() == "FireServer"
        and self.ClassName == "RemoteEvent" and blockedDamage[self.Name] then
        return nil
    end
    return oldNamecall(self, ...)
end))


-- ============================================
-- Config (can be set externally via _G.Config before running this script)
-- ============================================
_G.Config = _G.Config or {}
local Config = _G.Config

-- Defaults: if not set externally, use false / leave unset
Config.Horst = Config.Horst == true
Config.Masterp = Config.Masterp == true  -- default false (unset = false)
Config.ToggleRender3D = Config.ToggleRender3D == true
-- Config.DevPrint: default off. true = show every debug print (errors are always shown).
Config.DevPrint = Config.DevPrint == true
Config.BuyClass = Config.BuyClass or {}  -- Table of class names to buy, e.g. {"Camper", "Medic"}
-- UpgradeClass: class หลักที่จะใช้ฟาร์ม (ตอนนี้รอบรับ Cyborg — ใช้ Laser Cannon ยิงแทนตี)
-- ตอนอยู่ lobby: equip class นี้ทันที + อัปเกรดถ้า CanLevelUp
-- ตอนเข้า Stronghold: equip Laser Cannon + ยิงแทนตี
-- ถ้าไม่ตั้ง = ฟาร์มปกติ (ตีต้นไม้ด้วยขวาน)
Config.UpgradeClass = Config.UpgradeClass or {}  -- Table เช่น {"Cyborg"} - ตอนนี้ใช้แค่ตัวแรก
-- Config.Diamonds: no default (if not set externally = nil = never send DONE)
-- Config.AutoReturnLobby: default on. In a farm map, teleport back to Lobby when a class level-up is ready
--   or all goals are met (so the Lobby can upgrade the class / send DONE). Set false to disable.
Config.CandyFarm = Config.CandyFarm ~= false  -- default on; set false to disable
Config.CandyStopMargin = tonumber(Config.CandyStopMargin) or 25  -- seconds before opening
Config.CandyJobBudget = tonumber(Config.CandyJobBudget) or 20  -- reserve enough time for one candy job
Config.CandyFeed = Config.CandyFeed ~= false
Config.CandyLights = Config.CandyLights ~= false
-- Phase 5B-1 toggles (default on): Auto Coins, its warp fallback, and the four new candy kinds
Config.AutoCoins = Config.AutoCoins ~= false
Config.CoinWarpFallback = Config.CoinWarpFallback ~= false
Config.CandyBalance = Config.CandyBalance ~= false
Config.CandyLava = Config.CandyLava ~= false
Config.CandySnowstuck = Config.CandySnowstuck ~= false
Config.CandyRace = Config.CandyRace ~= false

local TaskLock, DragLock
do
    local function newLock()
        local L = {owner = nil}
        function L.tryAcquire(name) if L.owner == nil or L.owner == name then L.owner = name return true end return false end
        function L.acquire(name, timeout)
            local t0 = os.clock()
            while not L.tryAcquire(name) do
                if timeout and os.clock() - t0 > timeout then return false end
                task.wait(0.1)
            end
            return true
        end
        function L.release(name) if L.owner == name then L.owner = nil end end
        function L.isFree() return L.owner == nil end
        return L
    end
    TaskLock = newLock()
    DragLock = newLock()
    _G.TaskLock, _G.DragLock = TaskLock, DragLock
end

-- Horst and Masterp must not be on together: kick the player and stop the script
if Config.Horst and Config.Masterp then
    LocalPlayer:Kick("Can't set both Horst and Masterp at the same time.")
    return
end

-- กรอง log ของ Horst: on_loaded.lua พิมพ์สถานะ "ส่งชีทสำเร็จ" ทุกครั้งที่อัปเดต (ทุก 30 วิ ตาม throttle)
-- เป็นสัญญาณว่าส่งถึงปลายทาง ไม่ต้องเห็นทุกครั้ง - print อื่นทั้งหมดยังออกตามปกติ
-- ต้องติดตั้งก่อนโหลด on_loaded.lua: โค้ด obfuscated อาจจับค่า print ไปตั้งแต่ตอนโหลด
if Config.Horst then
    local horstRealPrint = print
    print = function(...)
        local parts = {}
        for i = 1, select("#", ...) do
            parts[#parts + 1] = tostring((select(i, ...)))
        end
        local line = string.lower(table.concat(parts, " "))
        if line:find("sheet", 1, true)
            or line:find("sent description", 1, true)
            or line:find("sent done", 1, true) then
            return
        end
        horstRealPrint(...)
    end
end

-- If Horst is enabled, load the Horst script
if Config.Horst then
    loadstring(game:HttpGet("https://raw.githubusercontent.com/HorstSpaceX/last_update/main/on_loaded.lua"))()
end

-- If Masterp is enabled, load the Masterp client
if Config.Masterp then
    loadstring(game:HttpGet("https://cdn.masterpx.xyz/s/masterp-manager/client", true))()
end

-- ============================================
-- Check if goals are met (check real-time values from game)
-- ============================================
-- CheckGoals(dryRun, asLobby)
--   dryRun : only evaluate the goals, never send DONE
--   asLobby: evaluate with Lobby rules (class goals included) even while in a farm map
-- Both functions share one do-block so the extra state does not use up top-level local slots.
local CheckGoals
local forceTeleportLobby
do
    local LOBBY_PLACE_ID = 79546208627805
    local doneSent = false

    -- DONE is sent at most once per script run (CheckGoals runs on every Diamonds change)
    local function sendDone()
        if doneSent then return end
        if Config.Masterp then
            if _G.Masterp_Done then
                local ok, err = pcall(_G.Masterp_Done)
                if ok then
                    doneSent = true
                    warn("[Masterp] DONE sent")
                else
                    Log.err("[Masterp] DONE not sent: " .. tostring(err), "DONE will be retried on the next goal check")
                end
            end
            return
        end
        if _G.Horst_AccountChangeDone then
            doneSent = true
            _G.Horst_AccountChangeDone()
            warn("[Horst] DONE sent") -- warn is not hidden by the print filter
        end
    end

    CheckGoals = function(dryRun, asLobby)
        if not (Config.Horst or Config.Masterp) then return false end

        local diamondsGoal = Config.Diamonds ~= nil
        local classesGoal = Config.BuyClass and #Config.BuyClass > 0
        local upgradeGoal = Config.UpgradeClass and #Config.UpgradeClass > 0

        -- no goal configured at all = never send DONE
        if not diamondsGoal and not classesGoal and not upgradeGoal then
            return false
        end

        local isLobby = asLobby or game.PlaceId == LOBBY_PLACE_ID

        local currentDiamonds = LocalPlayer:GetAttribute("Diamonds") or 0
        local diamondsMet = (not diamondsGoal) or (currentDiamonds >= Config.Diamonds)

        if not isLobby then
            -- Farm map can only verify Diamonds. Without a Diamonds goal there is nothing to send here.
            if not diamondsGoal or not diamondsMet then
                return false
            end
            -- Class goals can only be verified in the Lobby, so let the Lobby send DONE.
            if classesGoal or upgradeGoal then
                return false
            end
            if not dryRun then sendDone() end
            return true
        end

        -- Lobby (or asLobby): check Diamonds + BuyClass + UpgradeClass
        local classesMet = true
        local ClassProgress = LocalPlayer:FindFirstChild("ClassProgress")

        if classesGoal then
            if not ClassProgress then
                classesMet = false
            else
                for _, className in ipairs(Config.BuyClass) do
                    if not ClassProgress:FindFirstChild(className) then
                        classesMet = false
                        break
                    end
                end
            end
        end

        if upgradeGoal and classesMet then
            if not ClassProgress then
                classesMet = false
            else
                for _, clsName in ipairs(Config.UpgradeClass) do
                    if type(clsName) ~= "string" then continue end
                    local folder = ClassProgress:FindFirstChild(clsName)
                    if not folder then
                        classesMet = false
                        break
                    end
                    local lvl = folder:GetAttribute("Level") or 1
                    if lvl < 3 then
                        classesMet = false
                        break
                    end
                end
            end
        end

        if diamondsMet and classesMet then
            if not dryRun then sendDone() end
            return true
        end

        return false
    end

    -- ============================================
    -- Force Teleport Lobby
    -- Used from the farm map when a class level-up is ready or all goals are met,
    -- so the Lobby flow can upgrade the class and send DONE.
    -- Debounced: ignores calls made within 15s of the previous attempt.
    -- ============================================
    local lastAttempt = 0
    forceTeleportLobby = function(reason)
        if game.PlaceId == LOBBY_PLACE_ID then return end
        if tick() - lastAttempt < 15 then return end
        lastAttempt = tick()

        print("[Teleport] Forcing teleport to Lobby (" .. tostring(reason or "requested") .. ")")
        if type(_G.updateStatus) == "function" then
            pcall(_G.updateStatus, "Teleporting to Lobby...")
        end
        task.wait(2)
        pcall(function()
            game:GetService("TeleportService"):Teleport(LOBBY_PLACE_ID, LocalPlayer)
        end)
        task.wait(5)
    end
end

-- ============================================
-- Anti-AFK (prevent Roblox from kicking for inactivity)
-- ============================================
local VirtualUser = game:GetService("VirtualUser")
LocalPlayer.Idled:Connect(function()
    VirtualUser:CaptureController()
    VirtualUser:ClickButton2(Vector2.new())
end)

-- ============================================
-- GUI Setup
-- ============================================

local mainFrame, statusValueLabel, updateDiamondsLabel -- [locals-reduce P2-01] declared here, assigned inside the block below
do -- [locals-reduce P2-01] scoped block start
local playerGui = LocalPlayer:WaitForChild("PlayerGui")

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "SugarHubGUI"
screenGui.ResetOnSpawn = false
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 999999
screenGui.IgnoreGuiInset = true
screenGui.Parent = playerGui

-- Main Frame (ขนาด/ตำแหน่งเป็น scale ทั้งหมด เพื่อปรับตามขนาดจอ - เหมือน Anime Expeditions)
mainFrame = Instance.new("Frame")
mainFrame.Name = "MainFrame"
mainFrame.Size = UDim2.new(0.6, 0, 0.6, 0)
mainFrame.Position = UDim2.new(0.5, 0, 0.65, 0)
mainFrame.AnchorPoint = Vector2.new(0.5, 0.5)
mainFrame.BackgroundColor3 = Color3.fromRGB(245, 235, 220)
mainFrame.BorderSizePixel = 0
mainFrame.Parent = screenGui

local mainCorner = Instance.new("UICorner")
mainCorner.CornerRadius = UDim.new(0, 12)
mainCorner.Parent = mainFrame

local mainPadding = Instance.new("UIPadding")
mainPadding.PaddingTop = UDim.new(0.03, 0)
mainPadding.PaddingBottom = UDim.new(0.03, 0)
mainPadding.PaddingLeft = UDim.new(0.04, 0)
mainPadding.PaddingRight = UDim.new(0.04, 0)
mainPadding.Parent = mainFrame

local listLayout = Instance.new("UIListLayout")
listLayout.Padding = UDim.new(0.02, 0)
listLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
listLayout.VerticalAlignment = Enum.VerticalAlignment.Center
listLayout.SortOrder = Enum.SortOrder.LayoutOrder
listLayout.Parent = mainFrame

-- ฟังก์ชันใส่ลูกน้ำ (เหมือน Anime Expeditions)
local function formatNumber(num)
    local formatted = tostring(num)
    local k
    while true do
        formatted, k = string.gsub(formatted, "^(-?%d+)(%d%d%d)", '%1,%2')
        if k == 0 then
            break
        end
    end
    return formatted
end

-- Username Box (LayoutOrder 1 - เหมือน Anime Expeditions)
local usernameBox = Instance.new("Frame")
usernameBox.Name = "UsernameBox"
usernameBox.Size = UDim2.new(1, 0, 0.15, 0)
usernameBox.BackgroundColor3 = Color3.fromRGB(139, 90, 43)
usernameBox.BorderSizePixel = 0
usernameBox.LayoutOrder = 1
usernameBox.Parent = mainFrame

local usernameCorner = Instance.new("UICorner")
usernameCorner.CornerRadius = UDim.new(0, 10)
usernameCorner.Parent = usernameBox

local usernameStroke = Instance.new("UIStroke")
usernameStroke.Color = Color3.fromRGB(70, 45, 22)
usernameStroke.Thickness = 3
usernameStroke.Parent = usernameBox

local usernameLabel = Instance.new("TextLabel")
usernameLabel.Size = UDim2.new(1, 0, 1, 0)
usernameLabel.BackgroundTransparency = 1
usernameLabel.Text = LocalPlayer.Name
usernameLabel.TextColor3 = Color3.fromRGB(245, 222, 179)
usernameLabel.TextSize = 80
usernameLabel.Font = Enum.Font.GothamBold
usernameLabel.TextScaled = true
usernameLabel.Parent = usernameBox

local usernamePadding = Instance.new("UIPadding")
usernamePadding.PaddingLeft = UDim.new(0.03, 0)
usernamePadding.PaddingRight = UDim.new(0.03, 0)
usernamePadding.PaddingTop = UDim.new(0.15, 0)
usernamePadding.PaddingBottom = UDim.new(0.15, 0)
usernamePadding.Parent = usernameLabel

-- ฟังก์ชันสร้างกล่อง Stat แบบ name/colon/value (เหมือน Anime Expeditions)
local function createStatBox(name, key, color, layoutOrder)
    local statBox = Instance.new("Frame")
    statBox.Name = key .. "Box"
    statBox.Size = UDim2.new(1, 0, 0.18, 0)
    statBox.BackgroundColor3 = color
    statBox.BorderSizePixel = 0
    statBox.LayoutOrder = layoutOrder
    statBox.Parent = mainFrame

    local statCorner = Instance.new("UICorner")
    statCorner.CornerRadius = UDim.new(0, 10)
    statCorner.Parent = statBox

    local statStroke = Instance.new("UIStroke")
    statStroke.Color = Color3.fromRGB(139, 90, 43)
    statStroke.Thickness = 3
    statStroke.Parent = statBox

    local contentFrame = Instance.new("Frame")
    contentFrame.Size = UDim2.new(1, 0, 1, 0)
    contentFrame.BackgroundTransparency = 1
    contentFrame.Parent = statBox

    local contentPadding = Instance.new("UIPadding")
    contentPadding.PaddingLeft = UDim.new(0.03, 0)
    contentPadding.PaddingRight = UDim.new(0.03, 0)
    contentPadding.PaddingTop = UDim.new(0.1, 0)
    contentPadding.PaddingBottom = UDim.new(0.1, 0)
    contentPadding.Parent = contentFrame

    local nameLabel = Instance.new("TextLabel")
    nameLabel.Size = UDim2.new(0.4, 0, 1, 0)
    nameLabel.Position = UDim2.new(0, 0, 0, 0)
    nameLabel.BackgroundTransparency = 1
    nameLabel.Text = name
    nameLabel.TextColor3 = Color3.fromRGB(70, 45, 22)
    nameLabel.TextSize = 72
    nameLabel.Font = Enum.Font.GothamBold
    nameLabel.TextScaled = true
    nameLabel.TextXAlignment = Enum.TextXAlignment.Left
    nameLabel.Parent = contentFrame

    local colonLabel = Instance.new("TextLabel")
    colonLabel.Size = UDim2.new(0.1, 0, 1, 0)
    colonLabel.Position = UDim2.new(0.4, 0, 0, 0)
    colonLabel.BackgroundTransparency = 1
    colonLabel.Text = ":"
    colonLabel.TextColor3 = Color3.fromRGB(70, 45, 22)
    colonLabel.TextSize = 72
    colonLabel.Font = Enum.Font.GothamBold
    colonLabel.TextScaled = true
    colonLabel.Parent = contentFrame

    local valueLabel = Instance.new("TextLabel")
    valueLabel.Size = UDim2.new(0.5, 0, 1, 0)
    valueLabel.Position = UDim2.new(0.5, 0, 0, 0)
    valueLabel.BackgroundTransparency = 1
    valueLabel.Text = "..."
    valueLabel.TextColor3 = Color3.fromRGB(70, 45, 22)
    valueLabel.TextSize = 72
    valueLabel.Font = Enum.Font.GothamBold
    valueLabel.TextScaled = true
    valueLabel.TextXAlignment = Enum.TextXAlignment.Right
    valueLabel.Parent = contentFrame

    return valueLabel
end

-- Status Box (LayoutOrder 2)
local diamondsValueLabel
statusValueLabel = createStatBox("Status", "Status", Color3.fromRGB(194, 144, 90), 2)
statusValueLabel.Text = "Initializing..."

-- Diamonds Box (LayoutOrder 3) - อ่านค่าจาก LocalPlayer.Diamonds attribute (ดูตาม diamond_checker_print.lua)
diamondsValueLabel = createStatBox("Diamonds", "Diamonds", Color3.fromRGB(210, 180, 140), 3)

function updateDiamondsLabel()
    local diamonds = LocalPlayer:GetAttribute("Diamonds")
    diamondsValueLabel.Text = diamonds and formatNumber(diamonds) or "..."
end
end -- [locals-reduce P2-01] scoped block end

-- ส่ง Description ให้ Horst
-- CLASS_QUESTS ต้อง declare ก่อน (hoist) เพราะ function bodies ในบาง executor scope leak
local CLASS_QUESTS = {
    Cyborg = {
        [2] = { AlienTechKills = 200, MultiDamageShots = 50 },
        [3] = { AlienTechKills = 350, MultiDamageShots = 100 },
    },
    ["Ghost Ranger"] = {
        [2] = { GhostCrossbowHits = 100 },
        [3] = { GhostCrossbowHits = 300 },
    },
    Witch = {
        [2] = { HitPotion = 100 },
        [3] = { HitPotion = 300 },
    },
    Assassin = {
        [2] = { TravelStuds = 2500, PerfectKills = 100 },
        [3] = { TravelStuds = 10000, PerfectKills = 250 },
    },
    Pyromaniac = {
        [2] = { EnemyKillsWithFire = 150 },
        [3] = { EnemyKillsWithFire = 400 },
    },
    Gunslinger = {
        [2] = { TrustyRevolverKills = 250 },
        [3] = { TrustyRevolverKills = 500 },
    },
    -- ... (จะ merge เพิ่มด้านล่าง)
}

-- ค่า stat ล่าสุดของแต่ละคลาสจาก ClassStatUpdated (ดูตัว watcher ด้านล่าง)
-- ประกาศไว้ตรงนี้เพราะบล็อกสร้างข้อความคลาสของ Description ด้านล่างต้องอ่านค่านี้
local classStatCache = {}  -- [className] = { [statKey] = value }

-- Throttle: ยิง Description ได้ครั้งเดียวทุก HORST_MIN_INTERVAL วิ
-- ทุก call site ต้องผ่าน gate นี้: sendHorstDescription() + ClassStatUpdated (ยิงตรง)
-- เหตุผล: Diamonds attribute เปลี่ยนทีละน้อย + ClassStatUpdated ยิงทุก stat
--          = ไม่ throttle แล้วเตะ rate limit ของ on_loaded.lua
local HORST_MIN_INTERVAL, sendHorstDescription -- [locals-reduce P2-02] declared here, assigned inside the block below
do -- [locals-reduce P2-02] scoped block start
HORST_MIN_INTERVAL = 30
local horstLastSend = 0

local function horstThrottle(force)
    if not (Config.Horst or Config.Masterp) then return false end
    if Config.Horst and not _G.Horst_SetDescription then return false end
    if Config.Masterp and not _G.Masterp_Description then return false end
    local now = tick()
    if force or (now - horstLastSend) >= HORST_MIN_INTERVAL then
        horstLastSend = now
        return true
    end
    return false
end

-- ส่งเข้า Sheets: Horst_SetDescription ตัวที่ 2 = HttpService:JSONEncode(...)
-- (เอกสาร: https://github.com/HorstSpaceX/Documentation)
-- ชีทเก็บแค่ Diamonds + Class (ชื่อ+เลเวลรวมช่องเดียว "Cyborg (Lv.3)") ข้อมูล quest อยู่ในข้อความอย่างเดียว
-- เลเวลอ่านจาก ClassProgress ก่อน (ตอนอยู่ lobby เกมเก็บเลเวลไว้ที่นั้น) ไม่งั้นค่อยใช้ attribute
local function horstClassText()
    local cp = LocalPlayer:FindFirstChild("ClassProgress")
    local cls = LocalPlayer:GetAttribute("Class")
    local lvl = LocalPlayer:GetAttribute("ClassLevel") or 1

    -- ตอนอยู่ lobby เกมอาจยังไม่ sync attribute Class มา — หา folder ที่ Equipped แทน
    if not cls and cp then
        for _, folder in ipairs(cp:GetChildren()) do
            if folder:GetAttribute("Equipped") == true then
                cls, lvl = folder.Name, folder:GetAttribute("Level") or lvl
                break
            end
        end
    end
    if not cls then return "None" end

    local folder = cp and cp:FindFirstChild(cls)
    if folder then lvl = folder:GetAttribute("Level") or lvl end
    return string.format("%s (Lv.%d)", cls, lvl)
end

local function horstJson()
    local data = {
        Diamonds = LocalPlayer:GetAttribute("Diamonds") or 0,
        Class = horstClassText(),
    }
    local ok, json = pcall(function() return HttpService:JSONEncode(data) end)
    return ok and json or nil
end

-- ข้อความห้ามมี | และ ; (Horst ใช้เป็นตัวคั่นฟิลด์) — ตัดทิ้งก่อนส่งเสมอ
local function horstSend(text)
    text = tostring(text):gsub("|", "/"):gsub(";", ",")
    if Config.Masterp then
        -- Same data Horst puts in the sheet: Diamonds, Class
        local payload = {
            __order = { "Diamonds", "Class" },
            Diamonds = LocalPlayer:GetAttribute("Diamonds") or 0,
            Class = horstClassText(),
        }
        local ok, err = pcall(_G.Masterp_Description, text, payload)
        if not ok then
            Log.err("[Masterp] description not sent: " .. tostring(err), "it will be sent again on the next update")
        end
        return
    end
    _G.Horst_SetDescription(text, horstJson())
end

-- ============================================
-- ข้อความ Class ใน Description + ไฟล์เซฟคลาส (Lobby -> แมพฟาร์ม)
-- ============================================
-- แมพฟาร์มไม่มีโฟลเดอร์ ClassProgress จึงเช็คคลาสที่ไม่ได้ equip ไม่ได้
-- Lobby จึงจดข้อมูลคลาสที่มีลงไฟล์ workspace รายบัญชี  Classes_<Username>.json
-- แมพฟาร์มอ่านไฟล์นั้นมาแสดง และใช้ค่าสด (classStatCache) ทับเฉพาะคลาสที่ equip อยู่
-- ไม่จดและไม่แสดงคลาสที่ยังไม่มี  ถ้าไม่มีไฟล์/executor ไม่มี writefile -> ใช้ข้อความเดิม
-- อยู่ใน do-block เพื่อไม่กิน top-level local  เปิดให้ข้างนอกเรียกผ่าน _G.WSM_ClassText
do
    local safeName = tostring(LocalPlayer.Name):gsub("[^%w_%-]", "_")
    local OLD_CLASSES_FILE = "Classes_" .. safeName .. ".json"  -- old location (workspace root), read as a fallback only
    local SAVE_DIR = "Sugar Hub/99 Night (Kaitun)"
    local CLASSES_FILE = SAVE_DIR .. "/" .. OLD_CLASSES_FILE
    -- Create "Sugar Hub" and "Sugar Hub/99 Night (Kaitun)" in the workspace when missing.
    -- Returns true when the folder exists; false when the executor has no folder functions (then the old root path is used).
    local function ensureSaveDir()
        if type(makefolder) ~= "function" or type(isfolder) ~= "function" then return false end
        local ok = pcall(function()
            if not isfolder("Sugar Hub") then makefolder("Sugar Hub") end
            if not isfolder(SAVE_DIR) then makefolder(SAVE_DIR) end
        end)
        return ok and isfolder(SAVE_DIR) == true
    end
    local LOBBY_ID = 79546208627805

    local snapshot, snapshotLoaded = nil, false
    local function loadSnapshot()
        if snapshotLoaded then return snapshot end
        snapshotLoaded = true
        if type(isfile) ~= "function" or type(readfile) ~= "function" then return nil end
        local ok, data = pcall(function()
            if isfile(CLASSES_FILE) then
                return HttpService:JSONDecode(readfile(CLASSES_FILE))
            end
            -- file saved by an older version of this script (workspace root)
            if isfile(OLD_CLASSES_FILE) then
                return HttpService:JSONDecode(readfile(OLD_CLASSES_FILE))
            end
            return nil
        end)
        if ok and type(data) == "table" and type(data.classes) == "table" then
            snapshot = data
        end
        return snapshot
    end

    -- รายชื่อคลาสที่ตั้งไว้ (BuyClass ก่อน แล้ว UpgradeClass) ไม่ซ้ำ
    local function configuredClasses()
        local out, seen = {}, {}
        for _, list in ipairs({ Config.BuyClass, Config.UpgradeClass }) do
            if type(list) == "table" then
                for _, c in ipairs(list) do
                    if type(c) == "string" and not seen[c] then
                        seen[c] = true
                        out[#out + 1] = c
                    end
                end
            end
        end
        return out
    end

    -- เรียงชื่อคลาสที่จะแสดง: คลาสที่ตั้งไว้ใน Config (BuyClass ก่อน แล้ว UpgradeClass) มาก่อน
    -- แล้วตามด้วยคลาสอื่นที่มีทั้งหมดเรียงตามตัวอักษร  (owned = set { [className] = true })
    local function orderedClassNames(owned)
        local out, seen = {}, {}
        for _, c in ipairs(configuredClasses()) do
            if owned[c] then
                seen[c] = true
                out[#out + 1] = c
            end
        end
        local rest = {}
        for c in pairs(owned) do
            if not seen[c] then rest[#rest + 1] = c end
        end
        table.sort(rest)
        for _, c in ipairs(rest) do out[#out + 1] = c end
        return out
    end

    -- "Cyborg Lv2 (45%)" / "Cyborg Lv3 (MAX)" / "Cyborg Lv1" (คลาสที่ไม่มีข้อมูลเควสต์ -> ไม่โชว์ %)
    local function formatClass(className, lvl, getStat, dev)
        local text = className .. " Lv" .. lvl
        if lvl >= 3 then return text .. " (MAX)" end
        local targetLevel = lvl + 1
        local reqs = CLASS_QUESTS[className] and CLASS_QUESTS[className][targetLevel]
        if not reqs then return text end

        local totalPct, count = 0, 0
        for statKey, goal in pairs(reqs) do
            local have = getStat(statKey) or 0
            if type(have) == "number" and goal > 0 then
                totalPct = totalPct + math.min(have / goal, 1) * 100
                count = count + 1
            end
        end
        if count == 0 then return text end

        local avgPct = math.floor(totalPct / count)
        if dev then
            Log.dev(string.format("[Quest] %s -> Lv.%d: %d%% (avg)", className, targetLevel, avgPct))
            for statKey, goal in pairs(reqs) do
                local have = getStat(statKey) or 0
                if type(have) == "number" and goal > 0 then
                    Log.dev(string.format("  - %s: %d / %d", statKey, have, goal))
                end
            end
        end
        return text .. " (" .. avgPct .. "%)"
    end

    -- Lobby: อ่านจาก ClassProgress ตรงๆ แสดง "ทุกคลาสที่มี" (คลาสที่ยังไม่มี = ไม่มีโฟลเดอร์ = ไม่แสดง)
    local function lobbyText()
        local cp = LocalPlayer:FindFirstChild("ClassProgress")
        if not cp then return "None" end
        local owned = {}
        for _, folder in ipairs(cp:GetChildren()) do owned[folder.Name] = true end
        local lines = {}
        for _, className in ipairs(orderedClassNames(owned)) do
            local folder = cp:FindFirstChild(className)
            if folder then
                lines[#lines + 1] = formatClass(className, folder:GetAttribute("Level") or 1,
                    function(k) return folder:GetAttribute(k) end, true)
            end
        end
        return #lines > 0 and table.concat(lines, ", ") or "None"
    end

    -- ข้อความคลาสที่ equip อยู่ จากค่าสด (stat ใช้ classStatCache ก่อน แล้วค่อยใช้ค่าในไฟล์)
    local function liveText(className, lvl, snapStats)
        return formatClass(className, lvl, function(k)
            local cached = classStatCache[className]
            local v = cached and cached[k]
            if v == nil and snapStats then v = snapStats[k] end
            return v
        end)
    end

    -- แมพฟาร์ม
    local function farmText()
        local equipped = LocalPlayer:GetAttribute("Class")
        local equippedLvl = LocalPlayer:GetAttribute("ClassLevel") or 1
        local snap = loadSnapshot()
        if not snap then
            -- ยังไม่มีไฟล์จาก Lobby -> แสดงเฉพาะคลาสที่ equip เหมือนเดิม
            if equipped then
                return liveText(equipped, equippedLvl) .. " [Can't check classes during farming]"
            end
            return "None [Can't check classes during farming]"
        end

        -- แสดงทุกคลาสที่มีในไฟล์ + คลาสที่ equip อยู่ตอนนี้ (เผื่อยังไม่ถูกจดลงไฟล์)
        local owned = {}
        for className, entry in pairs(snap.classes) do
            if type(entry) == "table" then owned[className] = true end
        end
        if equipped then owned[equipped] = true end

        local lines = {}
        for _, className in ipairs(orderedClassNames(owned)) do
            local entry = type(snap.classes[className]) == "table" and snap.classes[className] or nil
            local stats = entry and type(entry.stats) == "table" and entry.stats or nil
            if className == equipped then
                lines[#lines + 1] = liveText(className, equippedLvl, stats)
            elseif entry then
                lines[#lines + 1] = formatClass(className, tonumber(entry.level) or 1,
                    function(k) return stats and stats[k] end)
            end
        end
        return #lines > 0 and table.concat(lines, ", ") or "None"
    end

    _G.WSM_ClassText = function(isLobby)
        if isLobby then return lobbyText() end
        return farmText()
    end

    -- ===== Lobby: เขียนไฟล์ =====
    -- จดเฉพาะคลาสที่มี (มีโฟลเดอร์ใน ClassProgress) : เลเวล + ค่า stat ของเควสต์ถัดไป
    local function buildClasses()
        local cp = LocalPlayer:FindFirstChild("ClassProgress")
        if not cp then return nil end
        local classes, n = {}, 0
        for _, folder in ipairs(cp:GetChildren()) do
            local lvl = folder:GetAttribute("Level") or 1
            local stats = {}
            local quest = CLASS_QUESTS[folder.Name]
            local reqs = lvl < 3 and quest and quest[lvl + 1]
            if reqs then
                for statKey in pairs(reqs) do
                    local v = folder:GetAttribute(statKey)
                    if type(v) == "number" then stats[statKey] = v end
                end
            end
            classes[folder.Name] = { level = lvl, stats = stats }
            n = n + 1
        end
        if n == 0 then return nil end
        return classes
    end

    -- ลายเซ็นข้อมูลแบบเรียงลำดับคงที่ (ใช้เทียบว่าเปลี่ยนไหม ไม่พึ่งลำดับ pairs ของ JSON)
    local function signature(classes)
        local names = {}
        for name in pairs(classes) do names[#names + 1] = name end
        table.sort(names)
        local parts = {}
        for _, name in ipairs(names) do
            local e = classes[name]
            local keys = {}
            for k in pairs(e.stats) do keys[#keys + 1] = k end
            table.sort(keys)
            local sp = {}
            for _, k in ipairs(keys) do sp[#sp + 1] = k .. "=" .. tostring(e.stats[k]) end
            parts[#parts + 1] = name .. ":" .. tostring(e.level) .. ":" .. table.concat(sp, ",")
        end
        return table.concat(parts, ";")
    end

    -- เขียนไฟล์เฉพาะตอนข้อมูลเปลี่ยน (เช็คทุก 3 วิ)
    if game.PlaceId == LOBBY_ID and (Config.Horst or Config.Masterp) and type(writefile) == "function" then
        task.spawn(function()
            local lastSig = nil
            while true do
                local classes = buildClasses()
                if classes then
                    local sig = signature(classes)
                    if sig ~= lastSig then
                        local ok = pcall(function()
                            local path = ensureSaveDir() and CLASSES_FILE or OLD_CLASSES_FILE
                            writefile(path, HttpService:JSONEncode({ classes = classes }))
                        end)
                        if ok then lastSig = sig end
                    end
                end
                task.wait(3)
            end
        end)
    end
end

function sendHorstDescription(force)
    if not horstThrottle(force) then return end

    local diamonds = LocalPlayer:GetAttribute("Diamonds") or 0

    local isLobby = game.PlaceId == 79546208627805
    local hasConfig = (Config.BuyClass and #Config.BuyClass > 0) or
                     (Config.UpgradeClass and #Config.UpgradeClass > 0)

    -- ถ้าไม่มี config เลย → ไม่ต้องแสดง Class
    if not hasConfig then
        horstSend(string.format("🌲 99 Nights • Diamonds: %d", diamonds))
        return
    end

    local classText = _G.WSM_ClassText(isLobby)

    horstSend(string.format(
        "🌲 99 Nights • Diamonds: %d • Class: %s", diamonds, classText))
end
end -- [locals-reduce P2-02] scoped block end

local function checkDiamondsGoalAndSendDone()
    sendHorstDescription()
    CheckGoals()
end

LocalPlayer:GetAttributeChangedSignal("Diamonds"):Connect(function()
    updateDiamondsLabel()
    checkDiamondsGoalAndSendDone()
end)
updateDiamondsLabel()

-- ClassStatUpdated Remote watcher: ดัก event จาก server → อัปเดต quest % real-time
-- signature: ClassStatUpdated:FireClient(player, className, statKey, value, delta)
do -- [locals-reduce P2-03] scoped block start
local questDoneReported = {} -- ["Class:Lv"] = true once the quest-complete line was printed

-- Shared quest-complete message, the same format for every class (called by each class module):
--   [Quest] Done : <Class> Lv.<level to reach> - <Stat> have/goal, <Stat> have/goal
-- Printed once per class and level, and only when every stat has reached its goal.
-- Returns true when the quest of that class is complete.
_G.WSM_QuestDone = function(className)
    local lvl = (LocalPlayer:GetAttribute("ClassLevel") or 1) + 1
    local key = className .. ":" .. lvl
    if questDoneReported[key] then return true end

    local reqs = CLASS_QUESTS[className] and CLASS_QUESTS[className][lvl]
    local stats = classStatCache[className]
    if not (reqs and stats) then return false end

    local names = {}
    for stat in pairs(reqs) do names[#names + 1] = stat end
    table.sort(names)

    local parts = {}
    for _, stat in ipairs(names) do
        local have, goal = stats[stat] or 0, reqs[stat]
        if type(have) ~= "number" or type(goal) ~= "number" or have < goal then return false end
        parts[#parts + 1] = string.format("%s %d/%d", stat, have, goal)
    end

    questDoneReported[key] = true
    print(string.format("[Quest] Done : %s Lv.%d - %s", className, lvl, table.concat(parts, ", ")))
    return true
end
end -- [locals-reduce P2-03] scoped block end

pcall(function()
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    -- รอ remote แบบ indefinite ใน background task (กัน hook ก่อน remote พร้อม)
    task.spawn(function()
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        local Remotes = ReplicatedStorage:WaitForChild("RemoteEvents", 300)  -- รอ 5 นาที
        if not Remotes then
            Log.err("[ClassStat] RemoteEvents not found after 5 min", "quest progress tracking from ClassStatUpdated is disabled")
            return
        end
        -- ตอนนี้รอ ClassStatUpdated แบบ indefinite (กัน hook ก่อน remote replicate)
        local ClassStatUpdated = Remotes:WaitForChild("ClassStatUpdated", math.huge)
        if not ClassStatUpdated or not ClassStatUpdated.OnClientEvent then return end
        ClassStatUpdated.OnClientEvent:Connect(function(className, statKey, value, delta)
            if not className or not statKey then return end
            classStatCache[className] = classStatCache[className] or {}
            classStatCache[className][statKey] = value

            -- ถ้าอยู่แมพฟาร์ม → คำนวณ % + print + ส่ง Horst update
            -- ใช้กับ "currently equipped class" (LocalPlayer.ClassLevel) — ไม่ใช่ [1] เสมอ
            local isLobby = game.PlaceId == 79546208627805
            if not isLobby and (Config.Horst or Config.Masterp) then
                -- ตรวจว่า className นี้อยู่ใน UpgradeClass list ไหม
                local isTracked = false
                for _, clsName in ipairs(Config.UpgradeClass or {}) do
                    if clsName == className then isTracked = true break end
                end
                if isTracked then
                    -- ข้อความสร้างจาก _G.WSM_ClassText (ค่าสดจาก classStatCache) และ throttle อยู่ใน sendHorstDescription
                    sendHorstDescription()
                end
            end
        end)
        Log.dev("[ClassStat] watching ClassStatUpdated")
    end)
end)

-- รอให้ attribute Diamonds sync มาจาก server ก่อน (อาจยังเป็น nil ตอนสคริปต์เริ่ม)
-- ป้องกันการส่ง "Diamonds: 0" ไปที่ Horst ทั้งที่ยังโหลดค่าจริงไม่เสร็จ
task.spawn(function()
    local waited = 0
    while LocalPlayer:GetAttribute("Diamonds") == nil and waited < 15 do
        task.wait(0.2)
        waited = waited + 0.2
    end
    updateDiamondsLabel()
    sendHorstDescription(true)  -- ครั้งแรกบังคับส่ง ไม่ต้องรอ throttle
    checkDiamondsGoalAndSendDone()
end)

-- HEARTBEAT: กัน "ค่าล่าสุดหาย" — ถ้าค่าเปลี่ยนตอนที่ throttle ยังไม่คลาย แล้วไม่มี event ตามมาอีก
-- ข้อความนั้นจะไม่ถูกส่งเลย (เช่น Diamonds เปลี่ยนครั้งสุดท้ายก่อนจบสคริปต์)
-- วนทุก 30 วิ = ยิงให้แน่นอน 1 ครั้ง/30 วิ (ถ้าเพิ่งยิงไปเองจะข้ามรอบนั้น ไม่ยิงซ้ำ)
if Config.Horst or Config.Masterp then
    task.spawn(function()
        while true do
            task.wait(HORST_MIN_INTERVAL)
            sendHorstDescription()
        end
    end)
end

-- FARM MAP WATCHER: go back to Lobby when
--   (a) the equipped UpgradeClass (below Lv.3) has completed its next quest (or CanLevelUp is true), or
--   (b) it already is Lv.3 and the Lobby can finish every goal by itself (DONE is sent there).
-- The farm map has no ClassProgress folder, so this uses LocalPlayer attributes Class / ClassLevel,
-- the ClassStatUpdated cache and CLASS_QUESTS. Waits 20s after start; forceTeleportLobby is debounced.
if Config.AutoReturnLobby ~= false and game.PlaceId ~= 79546208627805 then
    task.spawn(function()
        local started = tick()
        while true do
            task.wait(5)
            if tick() - started >= 20 then
                local reason
                local equipped = LocalPlayer:GetAttribute("Class")
                local lvl = LocalPlayer:GetAttribute("ClassLevel") or 1
                local tracked = false
                if equipped and type(Config.UpgradeClass) == "table" then
                    for _, cn in ipairs(Config.UpgradeClass) do
                        if cn == equipped then tracked = true break end
                    end
                end

                if tracked then
                    local cpf = LocalPlayer:FindFirstChild("ClassProgress")
                    local folder = cpf and cpf:FindFirstChild(equipped)
                    if lvl < 3 then
                        if equipped == "Witch" and _G.WSM_Witch and _G.WSM_Witch.isWitch then
                            -- Module_Witch decides when to leave (it waits for the Stronghold round to finish)
                        elseif equipped == "Ghost Ranger" and _G.WSM_GhostRanger and _G.WSM_GhostRanger.isGhostRanger then
                            -- Module_GhostRanger decides when to leave (it waits for the Stronghold round to finish)
                        elseif equipped == "Assassin" and _G.WSM_Assassin and _G.WSM_Assassin.isAssassin then
                            -- Module_Assassin decides when to leave (it waits for the Stronghold round to finish)
                        elseif equipped == "Pyromaniac" and _G.WSM_Pyromaniac and _G.WSM_Pyromaniac.isPyromaniac then
                            -- Module_Pyromaniac decides when to leave (it waits for the Stronghold round to finish)
                        elseif equipped == "Gunslinger" and _G.WSM_Gunslinger and _G.WSM_Gunslinger.isGunslinger then
                            -- Module_Gunslinger decides when to leave (it waits for the Stronghold round to finish)
                        elseif folder and folder:GetAttribute("CanLevelUp") == true then
                            reason = equipped .. " can level up (Lv." .. lvl .. ")"
                        else
                            local reqs = CLASS_QUESTS[equipped] and CLASS_QUESTS[equipped][lvl + 1]
                            if reqs then
                                local complete = true
                                for statKey, goal in pairs(reqs) do
                                    local have = classStatCache[equipped] and classStatCache[equipped][statKey]
                                    if type(have) ~= "number" and folder then
                                        have = folder:GetAttribute(statKey)
                                    end
                                    if type(have) ~= "number" or have < goal then
                                        complete = false
                                        break
                                    end
                                end
                                if complete then
                                    reason = equipped .. " quest for Lv." .. (lvl + 1) .. " complete"
                                end
                            end
                        end
                    elseif Config.Horst or Config.Masterp then
                        -- Lv.3 reached. Only return when the Lobby alone can finish the goals:
                        -- every BuyClass/UpgradeClass entry is the equipped class and any Diamonds goal is met.
                        local simple = true
                        for _, list in ipairs({ Config.UpgradeClass, Config.BuyClass or {} }) do
                            for _, cn in ipairs(list) do
                                if cn ~= equipped then simple = false end
                            end
                        end
                        local diamondsOk = Config.Diamonds == nil
                            or (LocalPlayer:GetAttribute("Diamonds") or 0) >= Config.Diamonds
                        if simple and diamondsOk then
                            reason = equipped .. " reached Lv.3, Lobby can send DONE"
                        end
                    end
                end

                if reason then
                    forceTeleportLobby(reason)
                end
            end
        end
    end)
end

-- ============================================
-- Toggle GUI/Render3D ด้วยปุ่ม N
-- ============================================
do -- [locals-reduce P2-04] scoped block start
local UserInputService = game:GetService("UserInputService")
local isGuiVisible = true

-- ถ้าเปิด ToggleRender3D ให้ปิด Render3D ตอนเริ่มต้น (เพราะ GUI เปิดอยู่)
if Config.ToggleRender3D then
    RunService:Set3dRenderingEnabled(false)
end

UserInputService.InputBegan:Connect(function(input, gameProcessed)
    if gameProcessed then return end

    if input.KeyCode == Enum.KeyCode.N then
        isGuiVisible = not isGuiVisible
        mainFrame.Visible = isGuiVisible

        -- ถ้าเปิด ToggleRender3D ให้เปิด/ปิด 3D Rendering ตาม GUI (กลับกัน)
        if Config.ToggleRender3D then
            RunService:Set3dRenderingEnabled(not isGuiVisible)
        end
    end
end)

-- Hub Name Box (LayoutOrder 4 - อยู่ล่างสุด เหมือน Sugar Hub ใน Anime Expeditions)
local hubBox = Instance.new("Frame")
hubBox.Name = "HubBox"
hubBox.Size = UDim2.new(1, 0, 0.15, 0)
hubBox.BackgroundColor3 = Color3.fromRGB(139, 90, 43)
hubBox.BorderSizePixel = 0
hubBox.LayoutOrder = 4
hubBox.Parent = mainFrame

local hubCorner = Instance.new("UICorner")
hubCorner.CornerRadius = UDim.new(0, 10)
hubCorner.Parent = hubBox

local hubStroke = Instance.new("UIStroke")
hubStroke.Color = Color3.fromRGB(70, 45, 22)
hubStroke.Thickness = 3
hubStroke.Parent = hubBox

local hubLabel = Instance.new("TextLabel")
hubLabel.Size = UDim2.new(1, 0, 1, 0)
hubLabel.BackgroundTransparency = 1
hubLabel.Text = "Sugar Hub"
hubLabel.TextColor3 = Color3.fromRGB(245, 222, 179)
hubLabel.TextSize = 80
hubLabel.Font = Enum.Font.GothamBold
hubLabel.TextScaled = true
hubLabel.Parent = hubBox

local hubPadding = Instance.new("UIPadding")
hubPadding.PaddingLeft = UDim.new(0.03, 0)
hubPadding.PaddingRight = UDim.new(0.03, 0)
hubPadding.PaddingTop = UDim.new(0.15, 0)
hubPadding.PaddingBottom = UDim.new(0.15, 0)
hubPadding.Parent = hubLabel
end -- [locals-reduce P2-04] scoped block end

-- Update Status Function (pcall กันพัง ถ้า label ถูก Destroy ไปแล้วจะไม่ทำให้ script ทั้งเส้นตายไปด้วย)
local function updateStatus(text)
    pcall(function()
        statusValueLabel.Text = text
    end)
end

-- ============================================
-- Retry helper: วนจนสำเร็จ ไม่มีเพดานรอบ ไม่มี timeout
-- ============================================
local function retryUntil(label, fn, interval)
    interval = interval or 0.5
    local attempt = 0
    while true do
        attempt = attempt + 1
        local ok, result = pcall(fn)
        if ok and result then
            if attempt > 1 then
                Log.dev(("  [OK] %s succeeded on attempt %d"):format(label, attempt))
            end
            return result
        end
        if not ok then
            Log.err(("[retry] %s failed on attempt %d: %s"):format(label, attempt, tostring(result)), "retrying")
        end
        if attempt % 20 == 0 then
            Log.dev(("  ...%s not yet (attempt %d)"):format(label, attempt))
        end
        pcall(updateStatus, ("%s... (%d)"):format(label, attempt))
        task.wait(interval)
    end
end

-- ============================================
-- GLOBAL SHIELD: กล่องล่องหน 6 ด้านคลุมตัวเรา "ตลอดเวลา" (ตั้งแต่เริ่มฟาร์มจนจบ)
-- หุ้ม 4 ด้านข้าง + บน + ล่าง กันมอนประชิดและกระสุน
-- สร้างแบบ WELD ติดกับ HumanoidRootPart => ขยับตาม "ทันที" ในระดับ physics
-- (แม้ FPS เหลือ 5 ก็ตามสนิท เพราะเป็นชิ้นส่วนเดียวกันกับตัวละคร ไม่ต้องรอ loop ขยับ)
-- ============================================
local destroyShield, buildShield, setShieldSolid -- [locals-reduce P2-05] declared here, assigned inside the block below
do -- [locals-reduce P2-05] scoped block start
local SHIELD_SIZE = 8     -- ครึ่งรัศมี 4 รอบ HRP = พอดีคลุมหัวถึงเท้า
local SHIELD_THICK = 1
-- shieldSolid = true เปิดกายภาพ 4 ด้านข้าง = "กันมอนเดินเข้ามาหาเรา" (ดันมอนออกนอกโล่)
-- ใช้ตอนอยู่นอก Stronghold (แมพฟาร์ม/แถวกองไฟ) - พอเข้า Stronghold (Step 3.6)
-- สคริปต์จะเรียก setShieldSolid(false) สลับเป็นโหมดโปร่งเอง = ไม่ชนมอน/พื้นห้อง/แท่น
-- กันโล่ไปติดพื้นตอนรอมอนเกิดที่ TriggerZone
-- ทุกโหมด: ด้านบน/ล่างโปร่งเสมอ + ดัก raycast กระสุนได้ (CanQuery = true เสมอ)
local shieldSolid = true

local shieldFolder = nil

function destroyShield()
    if shieldFolder then
        pcall(function() shieldFolder:Destroy() end)
        shieldFolder = nil
    end
end

function buildShield()
    destroyShield()

    local char = LocalPlayer.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    if not (char and hrp) then return end

    shieldFolder = Instance.new("Folder")
    shieldFolder.Name = "SugarHubShield"

    local half = SHIELD_SIZE / 2
    local t = SHIELD_THICK
    -- กล่องสมมาตรครบ 6 ด้านรอบ HRP: คลุม -4..+4 = หัวจดเท้า (HRP อยู่กลางตัวละคร)
    local faces = {
        {Vector3.new(SHIELD_SIZE, t, SHIELD_SIZE), Vector3.new(0,  half, 0), false}, -- บน
        {Vector3.new(SHIELD_SIZE, t, SHIELD_SIZE), Vector3.new(0, -half, 0), false}, -- ล่าง
        {Vector3.new(t, SHIELD_SIZE, SHIELD_SIZE), Vector3.new( half, 0, 0), true},  -- ขวา
        {Vector3.new(t, SHIELD_SIZE, SHIELD_SIZE), Vector3.new(-half, 0, 0), true},  -- ซ้าย
        {Vector3.new(SHIELD_SIZE, SHIELD_SIZE, t), Vector3.new(0, 0,  half), true},  -- หน้า
        {Vector3.new(SHIELD_SIZE, SHIELD_SIZE, t), Vector3.new(0, 0, -half), true},  -- หลัง
    }

    for i, f in ipairs(faces) do
        local p = Instance.new("Part")
        p.Name = "ShieldFace" .. i
        p.Size = f[1]
        p.Anchored = false       -- ห้าม anchor - weld กับ HRP เพื่อให้ตามทันทีทุกเฟรม
        p.CanCollide = shieldSolid and f[3]
        p.CanQuery = true        -- ให้ raycast กระสุนชนกล่องแทนตัวเรา
        p.CanTouch = false       -- ไม่ไป trigger Touched ของอย่างอื่น
        p.Transparency = 1
        p.Massless = true        -- ไม่เพิ่มน้ำหนัก/แรงกระทบต่อตัวละคร
        p.Material = Enum.Material.SmoothPlastic
        p.CFrame = hrp.CFrame * CFrame.new(f[2])
        p.Parent = shieldFolder

        local weld = Instance.new("WeldConstraint")
        weld.Part0 = hrp
        weld.Part1 = p
        weld.Parent = p
    end

    -- เก็บไว้ในตัวละคร: ตาย/เกิดใหม่ถูกลบไปด้วย ไม่ค้างใน workspace
    shieldFolder.Parent = char
end

-- สลับโหมดโล่: true = ชนมอนได้ (กันมอนเดินเข้ามา), false = โปร่ง (ไม่ชนอะไรเลย แค่ดักกระสุน)
-- เรียกแล้ว rebuild โล่ทันทีถ้ากำลังสร้างอยู่ (ตายเกิดใหม่ก็จะได้โหมดล่าสุดเสมอ)
function setShieldSolid(enabled)
    if shieldSolid == enabled then return end
    shieldSolid = enabled
    if shieldFolder then
        Log.dev("[Shield] Switch mode -> " .. (enabled and "SOLID (block monsters)" or "PHASE (no collision)"))
        buildShield()
    end
end
end -- [locals-reduce P2-05] scoped block end

-- ตายเกิดใหม่ = สร้างโล่ใหม่ให้อัตโนมัติ
LocalPlayer.CharacterAdded:Connect(function(char)
    local hrp = char:WaitForChild("HumanoidRootPart", 10)
    if hrp then
        task.wait(0.2) -- รอ character ตั้งค่าเสร็จก่อน
        buildShield()
    end
end)

Log.dev("✅ GUI Loaded")

-- ============================================
-- STEP 1: Check Map and Enter Solo if needed
-- ============================================

local function isLobby()
    return workspace:FindFirstChild("Boards") ~= nil
end

----------------------------------------------------------------
-- Auto-level-up + equip class (Lobby)
-- 1. ถ้ามี UpgradeClass ใน Config → equip class นั้นก่อน (ถ้ามีอยู่แล้ว)
-- 2. เช็ค class ทุกตัวที่ owned → ถ้า CanLevelUp=true → ยิง RequestLevelUpClass
-- 3. ตอนนี้รอบรับแค่ตัวแรกของ UpgradeClass เป็น "main" class
----------------------------------------------------------------
local function lobbyAutoLevelUp()
    local Client = require(LocalPlayer.PlayerScripts.Client)
    local ClassProgress = LocalPlayer:FindFirstChild("ClassProgress")
    if not ClassProgress then
        return
    end

    -- Validate Config.UpgradeClass: ต้องเป็น table ของ string เท่านั้น
    local validClasses = {}
    if Config.UpgradeClass == nil then
        -- ไม่ได้ตั้ง → silent skip
    elseif type(Config.UpgradeClass) ~= "table" then
        Log.err(string.format("[ClassUpgrade] Config.UpgradeClass is %s (expected table)", type(Config.UpgradeClass)),
            "ignoring UpgradeClass")
    else
        for i, v in ipairs(Config.UpgradeClass) do
            if type(v) ~= "string" then
                Log.err(string.format("[ClassUpgrade] UpgradeClass[%d] is %s (expected string)", i, type(v)),
                    "skipping this entry")
            else
                table.insert(validClasses, v)
            end
        end
    end

    if #validClasses == 0 then
        -- ไม่มี class ที่ valid → skip ทั้งหมด
        return
    end

    -- Equip the first UpgradeClass that is still below Lv.3 (skips finished classes).
    -- Called AFTER the level-ups below: if it ran first, the class that just reached Lv.3 would still be
    -- equipped when entering the farm map and the next class in UpgradeClass would never be picked.
    local function equipNextClass()
    for _, mainClass in ipairs(validClasses) do
        local folder = ClassProgress:FindFirstChild(mainClass)
        if not folder then
            Log.err("[ClassUpgrade] " .. mainClass .. " is in UpgradeClass but not owned", "trying the next class in UpgradeClass")
        else
            local curLvl = folder:GetAttribute("Level") or 1
            if curLvl >= 3 then
                -- skip, ลอง class ถัดไป
            else
                if folder:GetAttribute("Equipped") ~= true then
                    Client.Events.UpdateEquipped:FireServer(mainClass)
                    local t = 0
                    while folder:GetAttribute("Equipped") ~= true and t < 3 do
                        task.wait(0.1)
                        t = t + 0.1
                    end
                    if folder:GetAttribute("Equipped") ~= true then
                        Log.err("[ClassUpgrade] equip " .. mainClass .. " timed out (server did not respond)", "continuing without confirmation")
                    end
                end
                break  -- เจอ class ที่ยังไม่ Lv.3 → หยุด
            end
        end
    end
    end

    -- 2) อัปเกรดทุก class ที่ CanLevelUp → รวมเป็นบรรทัดเดียว
    local upgrades = {}
    for _, folder in ipairs(ClassProgress:GetChildren()) do
        if folder:GetAttribute("CanLevelUp") == true and (folder:GetAttribute("Level") or 1) < 3 then
            local cn = folder:GetAttribute("ClassName") or folder.Name
            local fromLv = folder:GetAttribute("Level") or 1
            local ok = pcall(function()
                Client.Events.RequestLevelUpClass:FireServer(cn)
            end)
            if not ok then
                Log.err("[ClassUpgrade] RequestLevelUpClass(" .. cn .. ") call failed", "will retry on the next Lobby visit")
            end
            -- wait up to 3s for the server to raise the level (equipNextClass below reads it)
            for _ = 1, 30 do
                task.wait(0.1)
                if (folder:GetAttribute("Level") or 1) > fromLv then break end
            end
            local toLv = folder:GetAttribute("Level") or 1
            if toLv > fromLv then
                table.insert(upgrades, cn .. " Lv" .. fromLv .. "->Lv" .. toLv)
            else
                Log.err("[ClassUpgrade] " .. cn .. " is still Lv." .. toLv .. " after the level-up request (server did not process it)", "will retry on the next Lobby visit")
            end
        end
    end

    if #upgrades > 0 then
        local msg = "[ClassUpgrade] " .. table.concat(upgrades, ", ")
        Log.dev(msg)
        updateStatus(msg)
    end

    -- 3) pick the class to farm with, now that the levels are up to date
    equipNextClass()
end


Log.dev("\n[Step 1] Checking current map...")
updateStatus("Checking Map...")

if isLobby() then
    Log.dev("Currently in Lobby - Entering Solo map...")
    updateStatus("Entering Solo Map...")

    local Client = require(LocalPlayer.PlayerScripts.Client)

    -- ============================================
    -- Daily Quests & Badges (before entering map)
    -- ============================================

    local function makeInvisible()
        local character = LocalPlayer.Character
        if not character then return end

        for _, part in pairs(character:GetDescendants()) do
            if part:IsA("BasePart") or part:IsA("Decal") then
                part.Transparency = 1
            elseif part:IsA("Accessory") then
                local handle = part:FindFirstChild("Handle")
                if handle then handle.Transparency = 1 end
            end
        end

        local humanoid = character:FindFirstChild("Humanoid")
        if humanoid then
            humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
            humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
        end
    end

    -- Make invisible first
    updateStatus("Preparing...")
    makeInvisible()
    task.wait(0.1)

    local LEVER_PATH = {
        "Boards", "DailyQuest", "MainBoard", "Functional", "Lever",
        "Meshes/dailyquestmachine_Cube.007 (1)",
    }

    local function resolvePath(root, path)
        local node = root
        for _, name in ipairs(path) do
            if not node then return nil end
            node = node:FindFirstChild(name)
        end
        return node
    end

    local function needsRoll()
        -- เทียบ DailyQuests.QuestDay กับ workspace.DailyQuestDay
        local day = workspace:GetAttribute("DailyQuestDay")
        local quests = LocalPlayer:FindFirstChild("DailyQuests")
        if not day or not quests then return false end
        return quests:GetAttribute("QuestDay") ~= day
    end

    local function getRollPrompt()
        local folder = workspace:FindFirstChild("DailyQuests")
        local promptPart = folder and folder:FindFirstChild("PromptPart")
        local attachment = promptPart and promptPart:FindFirstChild("PromptAttachment")
        return attachment and attachment:FindFirstChildWhichIsA("ProximityPrompt"), promptPart
    end

    local function firePrompt(prompt)
        if not prompt or not prompt.Enabled then return false end
        if typeof(fireproximityprompt) == "function" then
            return (pcall(fireproximityprompt, prompt))
        end
        -- fallback สำหรับ executor ที่ไม่มี fireproximityprompt
        pcall(function() prompt.HoldDuration = 0 end)
        prompt:InputHoldBegin()
        task.wait(0.1)
        prompt:InputHoldEnd()
        return true
    end

    local function teleportToLever()
        local hrp = retryUntil("find HumanoidRootPart", function()
            local char = LocalPlayer.Character
            return char and char:FindFirstChild("HumanoidRootPart")
        end, 0.2)

        local pivot = retryUntil("find DailyQuest Lever", function()
            local lever = resolvePath(workspace, LEVER_PATH)
            if not lever then return nil end
            if lever:IsA("BasePart") then return lever.CFrame end
            if lever:IsA("Model") then return lever:GetPivot() end
            return nil
        end, 0.3)

        -- ยืนหน้า lever เยื้องขึ้นกันจมพื้น แล้วหันหน้าเข้าหา
        local standPos = pivot.Position + Vector3.new(0, 3, 5)
        hrp.CFrame = CFrame.lookAt(standPos, pivot.Position)
        task.wait(0.1)
        Log.dev("Teleported to lever")
    end

    local function rollDailyQuest()
        if not needsRoll() then
            Log.dev("Daily quests already rolled for today")
            return
        end

        Log.dev("Rolling daily quests...")
        teleportToLever()

        -- lever กับ prompt อยู่คนละ path เตือนถ้าหลุดระยะกด
        local prompt, promptPart = getRollPrompt()
        local hrp = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
        if prompt and hrp and promptPart and promptPart:IsA("BasePart") then
            local dist = (promptPart.Position - hrp.Position).Magnitude
            if dist > prompt.MaxActivationDistance then
                Log.err(("[DailyQuest] roll prompt out of range after teleport (%.1f > %d)"):format(dist, prompt.MaxActivationDistance), "trying to roll anyway")
            end
        end

        -- ยิงซ้ำจน QuestDay ตรงกับวันปัจจุบัน ไม่มีเพดาน
        retryUntil("roll daily quest", function()
            if not needsRoll() then return true end
            local p = getRollPrompt()
            if p then firePrompt(p) end
            return not needsRoll()
        end, 0.25)

        Log.dev("Roll complete")
    end

    local function claimAllDailyQuestRewards()
        Log.dev("Claiming Daily Quest rewards...")
        local DailyQuests = LocalPlayer:FindFirstChild("DailyQuests")
        if not DailyQuests then return end
        for _, quest in ipairs(DailyQuests:GetChildren()) do
            if quest:GetAttribute("Completed") and not quest:GetAttribute("Rewarded") then
                local slot = quest:GetAttribute("QuestNumber")
                if slot then
                    Client.Events.RequestClaimDailyRequestReward:InvokeServer(slot)
                    task.wait(0.1)
                end
            end
        end
    end

    local function claimAllBadges()
        Log.dev("Claiming Badges...")
        local Unclaimed = LocalPlayer:FindFirstChild("UnclaimedBadges")
        if not Unclaimed then return end
        local BadgeDB = Client.Databases and Client.Databases.BadgeDatabase
        if not BadgeDB then return end
        for _, badge in pairs(BadgeDB.Badges or {}) do
            if Unclaimed:GetAttribute(tostring(badge.ID)) == true then
                Client.Events.RequestClaimBadgeDiamonds:FireServer(badge.ID)
                task.wait(0.2)
            end
        end
    end

    updateStatus("Rolling Daily Quest...")
    rollDailyQuest()

    updateStatus("Claiming Quest Rewards...")
    claimAllDailyQuestRewards()

    updateStatus("Claiming Badges...")
    claimAllBadges()

    Log.dev("Daily Quests & Badges done")

    -- ============================================
    -- Redeem Codes (Config.Code = {"CODE1", "CODE2", ...} - ตั้งจากภายนอกได้หลายอัน)
    -- ส่งผ่าน remote RequestInputCode เหมือน UI EnterCode ในเกม (merch = false = โค้ดปกติ)
    -- ============================================
    do
        local redeemCodes = Config.Code or {}
        if type(redeemCodes) == "table" and #redeemCodes > 0 then
            local RequestInputCode = Client.Events.RequestInputCode
            if not RequestInputCode then
                Log.err("[CodeRedeem] RequestInputCode remote not found", "skipping code redemption")
            else
                local redeemed = 0
                for _, code in ipairs(redeemCodes) do
                    if type(code) ~= "string" or code == "" then continue end
                    local ok, result, status = pcall(function()
                        return RequestInputCode:InvokeServer(code, false)
                    end)
                    if ok then
                        local msg = tostring(result == nil and "Something went wrong" or result)
                        local kind = tostring(status or "Error")
                        Log.dev(string.format("[CodeRedeem] %s -> %s (%s)", code, msg, kind))
                        updateStatus("Redeem: " .. msg)
                        if kind == "Success" then redeemed += 1 end
                    else
                        Log.err("[CodeRedeem] redeeming " .. tostring(code) .. " failed: " .. tostring(result), "moving on to the next code")
                    end
                    task.wait(2) -- cooldown ระหว่างโค้ด เท่ากับ UI EnterCode ในเกม (DiamondsClient: wait(2) ก่อนปลดล็อกกรอกใหม่)
                end
                if redeemed > 0 then
                    Log.dev("[CodeRedeem] Successfully redeemed " .. redeemed .. " code(s)")
                end
            end
        end
    end

    -- ============================================
    -- Auto-Upgrade + Equip Class (Lobby only - ก่อน Auto-Buy)
    -- 1) Equip main class จาก UpgradeClass[1]
    -- 2) อัปเกรดทุก class ที่ CanLevelUp
    -- ============================================
    updateStatus("Upgrading Classes...")
    lobbyAutoLevelUp()

    -- ============================================
    -- Auto-Buy Class (ก่อนสร้างห้อง)
    -- ============================================
    if Config.BuyClass and #Config.BuyClass > 0 then
        local ClassProgress = LocalPlayer:FindFirstChild("ClassProgress")
        if ClassProgress then
            local ReplicatedStorage = game:GetService("ReplicatedStorage")
            local Shop = ReplicatedStorage:FindFirstChild("Shop")

            if Shop then
                local Classes = Shop:FindFirstChild("Classes")

                if Classes then
                    local Client = require(LocalPlayer.PlayerScripts.Client)

                    -- เช็ค stock แบบเดียวกับ UI (decompile ClassesClient): InStock<UserId> ทับ InStock
                    local function isInStock(clsFolder)
                        local s = clsFolder:GetAttribute("InStock")
                        local mine = clsFolder:GetAttribute("InStock" .. LocalPlayer.UserId)
                        if mine ~= nil then s = mine end
                        return s == true
                    end

                    updateStatus("Buying Classes...")

                    local totalClasses = #Config.BuyClass
                    local ownedCount = 0
                    local outOfStock = {}

                    for _, className in ipairs(Config.BuyClass) do
                        if not ClassProgress:FindFirstChild(className) then
                            local classFolder = Classes:FindFirstChild(className)
                            if classFolder then
                                local inStock = isInStock(classFolder)
                                if inStock then
                                    Log.dev(string.format("[Auto-Buy] Buying: %s", className))
                                    updateStatus(string.format("Buying: %s", className))
                                    Client.Events.RequestPurchaseClass:FireServer(className)
                                    task.wait(0.5)
                                    if ClassProgress:FindFirstChild(className) then
                                        Log.dev(string.format("[Auto-Buy] Bought: %s", className))
                                    else
                                        Log.err(string.format("[Auto-Buy] buying %s was not confirmed by the server", className), "continuing, ownership is checked again afterwards")
                                    end
                                else
                                    Log.dev(string.format("[Auto-Buy] %s out of stock", className))
                                    table.insert(outOfStock, className)
                                end
                            else
                                Log.err(string.format("[Auto-Buy] shop entry for %s not found", className), "skipping this class")
                            end
                        else
                            ownedCount = ownedCount + 1
                        end
                    end

                    task.wait(2)

                    -- Count owned classes after purchase
                    ownedCount = 0
                    for _, className in ipairs(Config.BuyClass) do
                        if ClassProgress:FindFirstChild(className) then
                            ownedCount = ownedCount + 1
                        end
                    end

                    updateStatus(string.format("Classes: %d/%d", ownedCount, totalClasses))

                    local allOwned = ownedCount == totalClasses

                    if allOwned then
                        updateStatus("All Classes Owned")
                        if CheckGoals() then
                            updateStatus("Goals Complete - DONE Sent")
                            return  -- หยุดทันที ไม่สร้างห้อง
                        end
                    elseif #outOfStock > 0 then
                        updateStatus("Out of Stock")
                        task.wait(2)
                    end
                else
                    Log.err("[Auto-Buy] ReplicatedStorage.Shop.Classes not found", "skipping class purchases")
                end
            else
                Log.err("[Auto-Buy] ReplicatedStorage.Shop not found", "skipping class purchases")
            end
        else
            Log.err("[Auto-Buy] LocalPlayer.ClassProgress not found", "skipping class purchases")
        end
    end

    -- Check if goals are already met before entering farm map
    if CheckGoals() then
        updateStatus("Goals Complete - DONE Sent")
        return  -- หยุดทันที ไม่สร้างห้อง
    end

    -- Solo Teleport Logic
    updateStatus("Entering Solo Map...")

    -- นับผู้เล่น "อื่น" ที่ยืนอยู่ในวง BeamPart ของ Teleporter หมายเลข num
    -- คืน math.huge ถ้าหา BeamPart ไม่เจอ = ถือว่าไม่ปลอดภัย (ไม่ใช้วงนั้น)
    local function countPlayersInBeam(num)
        local tp = workspace:FindFirstChild("Teleporter" .. num)
        local beamPart = tp and tp:FindFirstChild("BeamPart")
        if not beamPart then return math.huge end

        -- วงจริงเป็นสี่เหลี่ยม: เช็คเป็นกล่อง X, Z (ไม่สนความสูง) ย่นจากขอบเข้ามาด้านละ 1 stud
        -- ใช้พิกัดใน space ของ part เผื่อ part ถูกหมุน
        local BEAM_EDGE_INSET = 1
        local halfX = math.max(beamPart.Size.X / 2 - BEAM_EDGE_INSET, 0)
        local halfZ = math.max(beamPart.Size.Z / 2 - BEAM_EDGE_INSET, 0)

        local count = 0
        for _, player in pairs(Players:GetPlayers()) do
            if player ~= LocalPlayer and player.Character then
                local hrp = player.Character:FindFirstChild("HumanoidRootPart")
                if hrp then
                    local localPos = beamPart.CFrame:PointToObjectSpace(hrp.Position)
                    if math.abs(localPos.X) <= halfX and math.abs(localPos.Z) <= halfZ then
                        count += 1
                    end
                end
            end
        end
        return count
    end

    task.wait(1)
    makeInvisible()

    Client.Events.TeleportEvent:FireServer("Remove")
    task.wait(0.1)

    local teleporters = {
        {num = 1, obj = workspace:FindFirstChild("Teleporter1")},
        {num = 2, obj = workspace:FindFirstChild("Teleporter2")},
        {num = 3, obj = workspace:FindFirstChild("Teleporter3")},
    }

    -- วนลองหาห้องจนกว่าจะเข้าได้จริง (กันเคสมีคนเข้าพร้อมกันแล้ว teleport ล้มเหลว)
    while isLobby() do
        local selectedTeleporter = nil
        while not selectedTeleporter do
            for _, tp in ipairs(teleporters) do
                if tp.obj and countPlayersInBeam(tp.num) == 0 then
                    selectedTeleporter = tp.num
                    Log.dev("Found empty Teleporter:", selectedTeleporter)
                    break
                end
            end
            if not selectedTeleporter then
                Log.dev("All teleporters busy - waiting...")
                updateStatus("Waiting for Empty Teleporter...")
                task.wait(1)
            end
        end

        Client.Events.TeleportEvent:FireServer("Remove")
        task.wait(0.1)
        Client.Events.TeleportEvent:FireServer("Add", selectedTeleporter)
        task.wait(0.1)
        Client.Events.TeleportEvent:FireServer("Chosen", nil, 1, nil)
        Log.dev("Entering Solo map...")
        updateStatus("Loading Map...")

        -- รอสูงสุด 20 วิ - เฝ้าตลอดว่ามีคนอื่นเดินเข้าวง Teleporter ที่เราจองไหม
        -- ถ้ามี = Remove ทิ้งทันทีแล้วไปเลือกวงใหม่ (กันถูกรวมห้องกับคนอื่น)
        local waited = 0
        local TELEPORT_TIMEOUT = 20
        local someoneJoined = false
        while isLobby() and waited < TELEPORT_TIMEOUT do
            waited = waited + 0.1
            if countPlayersInBeam(selectedTeleporter) > 0 then
                someoneJoined = true
                break
            end
            if math.floor(waited) % 5 == 0 and math.abs(waited - math.floor(waited)) < 0.05 then
                Log.dev(("Still in Lobby... (%ds)"):format(math.floor(waited)))
            end
            updateStatus(("Loading Map... (%.0fs)"):format(waited))
            task.wait(0.1)
        end

        if someoneJoined and isLobby() then
            Log.dev(string.format("Someone entered OUR Teleporter%d (%d player) - re-picking",
                selectedTeleporter, countPlayersInBeam(selectedTeleporter)))
            updateStatus("Teleporter Occupied - Re-picking...")
            Client.Events.TeleportEvent:FireServer("Remove")
            task.wait(1)
        elseif isLobby() then
            Log.err("[Lobby] teleport failed or the room was taken", "retrying")
            updateStatus("Retrying Teleport...")
            task.wait(0.5)
        end
    end
    Log.dev("Successfully entered Farm map!")
    updateStatus("Map Loaded!")
else
    Log.dev("Already in Farm map - continuing...")
    updateStatus("Already in Map")
end

task.wait(0.3)

-- ============================================
-- Anti-Share: เช็คผู้เล่นอื่นในแมพฟาร์มตลอดเวลา
-- ถ้ามีคนอื่นอยู่แมพเดียวกับเรา = Teleport กลับ Lobby ทันที
-- (สคริปต์จะถูกรันใหม่ที่ Lobby แล้วสร้างห้องโซโล่ขึ้นมาเอง)
-- ============================================
if game.PlaceId ~= 79546208627805 then
    task.spawn(function()
        local TeleportService = game:GetService("TeleportService")
        task.wait(5) -- ให้แมพโหลดนิ่งๆ ก่อนเช็คครั้งแรก

        while true do
            local others = 0
            for _, plr in ipairs(Players:GetPlayers()) do
                if plr ~= LocalPlayer and plr.Character and plr.Character.Parent then
                    others += 1
                end
            end

            if others > 0 then
                Log.dev("[Anti-Share] " .. others .. " other player(s) in farm map - hopping back to lobby")
                updateStatus("Player Detected - Hopping...")
                pcall(function()
                    TeleportService:Teleport(79546208627805, LocalPlayer)
                end)
                task.wait(10) -- กันยิง teleport ซ้ำรัวๆ ตอนยังไม่ย้ายเซิร์ฟ
            end

            task.wait(3)
        end
    end)
end

-- ============================================
-- STEP 2: Start Auto-Eat Food (Continuous Background)
-- ============================================

Log.dev("\n[Step 2] Starting auto-func")

-- ============================================
-- FLAT FPS BOOSTER (รวมจาก FlatFPS.lua)
-- ตัด texture/decal/เอฟเฟ็กต์ + จัด lighting ให้แบน เพื่อดัน FPS
-- ห่อทั้งก้อนด้วย do...end เพราะชื่อ local (CFG/strip/roots/Lighting...) ชนกับ MainScript ได้
-- ไม่เก็บค่าเดิม = กู้คืนไม่ได้ (by design)
-- CFG.skipGUI = true -> ไม่แตะ game GUI เลย (กัน SugarHubGUI โดน pg:Clear())
-- CFG.killUI  = false -> กันเหมือนกัน ถ้าวันหลังเปิด skipGUI
-- ============================================
local isEventLandmark  -- HOTFIX: hoisted out of the Flat FPS do-block so the Map Purge block (~2289) sees this local, not a nil global
do
--[==[
	Flat + Max-FPS Booster   |   Roblox executor, client-side only
	Removes every texture/decal/material so parts render as flat BaseColor,
	and strips the heaviest renderers (shadows, post-FX, particles, scripts).
	Does not touch the server, gameplay state, or other players.
]==]

local CFG = {
	flat        = true,  -- textures -> none, parts render as flat BaseColor
	killFX      = true,  -- Atmosphere / Bloom / DOF / SunRays / ColorCorrection / Clouds
	killFog     = true,  -- ลบหมอกตลอดเวลา (ฟัง signal ดันซ้ำ เพราะเกมเขียน Fog* กลับเองทุก day/night cycle)
	killVFX     = true,  -- ParticleEmitter / Smoke / Fire / Sparkles / Beam / Trail
	killUI      = false, -- wipe PlayerGui (huge win, hides the whole HUD) — ปิดไว้ กัน SugarHubGUI ตาย
	killScripts = false, -- delete LocalScripts+ModuleScripts under workspace (huge win, may break features)
	muteAll     = true, -- silence every Sound
	plastic     = true,  -- force every surface to plastic + drop clothing textures (Step 3.5 blacklist เปลี่ยนไปเช็คชื่อแล้ว)
	plastifyBy  = 0,  -- blend BaseColor toward white by this much (toy-plastic look, 0 = keep as-is)
	skipCharacters = true, -- leave every character (ours + friends') completely untouched
	skipGUI      = true,  -- leave all game GUI completely untouched (no wiping, no image stripping)
}

local Lighting   = game:GetService("Lighting")
local LocalPlayer = game:GetService("Players").LocalPlayer

-- ไม่เก็บค่าเดิมไว้ กู้คืนไม่ได้ (by design) — แก้แล้วทับทิ้งเลย
-- ต้องเขียนใน pcall: TextureID/MaterialVariant มีแค่บางคลาส (MeshPart, WedgePart, TrussPart)
-- Part ธรรมดาไม่มี -> ถ้าไม่ pcall error ดันออกมาถึง strip() แล้ว scan ทั้งแมพพัง
local function setProp(obj, prop, value)
	pcall(function() obj[prop] = value end)
end

--=== stripper ============================================================
local function plastifyColor(c)
	if not c or CFG.plastifyBy <= 0 then return c end
	return c:Lerp(Color3.new(1, 1, 1), math.clamp(CFG.plastifyBy, 0, 1))
end

-- ข้ามตัวละครทั้งเราและเพื่อน: ขึ้นไปหา parent ที่เป็น Model ซึ่งมี Humanoid
local function isCharacter(o)
	local p = o
	while p and p ~= workspace do
		if p:IsA("Model") and p:FindFirstChildOfClass("Humanoid") then return true end
		p = p.Parent
	end
	return false
end

-- Event landmark test. Lives above strip() because strip()'s first pass over workspace runs right away.
do
    local NAMES = {
        ["Reindeer Ice Lake"] = true,
        ["Light Chain Test"] = true,
        ["Reindeer Tangled Lights"] = true,
        ["Reindeer Ice Race"] = true,
        ["Chubby Reindeer Shelter"] = true,
        ["Reindeer Food Shelter"] = true,
    }
    isEventLandmark = function(name)
        if NAMES[name] then return true end
        return string.find(name, "Reindeer", 1, true) ~= nil
            or string.find(name, "Light Chain", 1, true) ~= nil
            or string.find(name, "Tangled Lights", 1, true) ~= nil
    end
end

-- STEP 4 (F-07): true when o sits under an event landmark (workspace.Map.Landmarks.<root>).
-- Walks up once per part, but the answer is cached per landmark root.
local inEventLandmark
do
    local rootCache = setmetatable({}, {__mode = "k"})
    inEventLandmark = function(o)
        local p = o
        while p and p.Parent do
            local parent = p.Parent
            if parent.Name == "Landmarks" and parent.Parent and parent.Parent.Name == "Map"
                and parent.Parent.Parent == workspace then
                local cached = rootCache[p]
                if cached == nil then
                    cached = isEventLandmark(p.Name) == true
                    rootCache[p] = cached
                end
                return cached
            end
            p = parent
        end
        return false
    end
end

local function strip(o)
	if CFG.skipCharacters and isCharacter(o) then return end
	-- STEP 4 (F-07): leave event-landmark parts and Ice/Glacier/Snow surfaces alone
	-- (forcing Plastic on the Ice race floor changes its friction)
	if o:IsA("BasePart") and (o.Material == Enum.Material.Ice or o.Material == Enum.Material.Glacier
		or o.Material == Enum.Material.Snow or inEventLandmark(o)) then return end
	local cn = o.ClassName

	-- ลบเสื้อผ้า/หมวก ตรงนี้ตั้งใจไม่ทำแล้ว เพราะ Destroy แล้วกู้คืนไม่ได้
	-- และของในโมเดลที่ถือ/ที่ใส่อยู่จะหายไปเฉยๆ (เกราะในเกมนี้เป็น Part ไม่ใช่ CharacterMesh)
	if CFG.plastic and cn == "BodyColors" then
		-- BodyColors ไม่มี property ชื่อ Color3 (ใช้สีตัวเป็นตัวอ้างอิงแทน)
		local c = plastifyColor(o.TorsoColor3)
		setProp(o, "HeadColor3", c)
		setProp(o, "LeftArmColor3", c)
		setProp(o, "RightArmColor3", c)
		setProp(o, "LeftLegColor3", c)
		setProp(o, "RightLegColor3", c)
		setProp(o, "TorsoColor3", c)
	end

	if CFG.flat then
		if cn == "Decal" or cn == "Texture" then
			-- ซ่อนภาพที่ติดอยู่บนตัว เหลือสีของชิ้นส่วนล้วน
			setProp(o, "Transparency", 1)
		elseif cn == "SurfaceAppearance" then
			-- ตัวเดียวที่ยังต้อง Destroy: SurfaceAppearance ไม่มี Transparency
			-- ลบแล้ว MeshPart จะวาดด้วย Color/TextureID แทน (MeshPart ยังทำงานปกติ)
			-- แต่กู้คืนไม่ได้ ถ้าไม่อยากเสียให้ปิด CFG.flat
			o:Destroy(); return
		elseif o:IsA("SpecialMesh") then
			setProp(o, "TextureId", "")
		elseif o:IsA("BasePart") then
			setProp(o, "TextureID", "")
			setProp(o, "MaterialVariant", "")
			if CFG.plastic then
				setProp(o, "Material", Enum.Material.Plastic)
				setProp(o, "Color", plastifyColor(o.Color))
			end
		elseif o:IsA("ImageLabel") or o:IsA("ImageButton") or o:IsA("ImageRect") then
			setProp(o, "Image", "")
		elseif o:IsA("Sky") then
			setProp(o, "SkyboxBk", "")
			setProp(o, "SkyboxDn", "")
			setProp(o, "SkyboxFt", "")
			setProp(o, "SkyboxLf", "")
			setProp(o, "SkyboxRt", "")
			setProp(o, "SkyboxUp", "")
			setProp(o, "StarCount", 0)
		end
	end

	if CFG.killVFX then
		-- ParticleEmitter / Smoke / Fire / Sparkles / Beam / Trail มี Enabled
		-- ปิดแทน Destroy ได้ผลเดียวกันแต่กู้คืนได้
		if o:IsA("ParticleEmitter") or o:IsA("Smoke") or o:IsA("Fire")
			or o:IsA("Sparkles") or o:IsA("Beam") or o:IsA("Trail") then
			setProp(o, "Enabled", false)
		end
	end

	if CFG.muteAll and o:IsA("Sound") then
		setProp(o, "Volume", 0)
	end
end

--=== graphics floor =======================================================
local function isFX(c)
	return c:IsA("Atmosphere") or c:IsA("BloomEffect") or c:IsA("DepthOfFieldEffect")
		or c:IsA("SunRaysEffect") or c:IsA("ColorCorrectionEffect")
		or c:IsA("CloudsTexture")
end

--=== fog floor ============================================================
-- เกมมี day/night cycle เขียน Lighting.Fog* กลับเองทุกครั้งที่เปลี่ยนฉาก
-- เขียนค่าทีเดียวไม่พอ -> ฟัง GetPropertyChangedSignal แล้วดันกลับทันทีที่เกมแตะค่า
-- (แบบเดียวกับ toggle "ลบหมอก" ใน Modules/Other.lua)
local fogConns

local function removeFog()
	-- เขียนค่าเดิมซ้ำ = Roblox ไม่ยิง signal กลับ -> ไม่เกิด recursion
	-- FogEnd 1e9 (ไม่ใช่ 100000) ให้ไกลกว่าแผนที่ ไม่มีวันหมอกโผล่
	setProp(Lighting, "FogStart", 0)
	setProp(Lighting, "FogEnd", 1e9)
end

local function killFX()
	if CFG.killFog and not fogConns then
		removeFog()  -- ครั้งแรก: เขียนค่าเลย
		fogConns = {
			Lighting:GetPropertyChangedSignal("FogStart"):Connect(removeFog),
			Lighting:GetPropertyChangedSignal("FogEnd"):Connect(removeFog),
		}
	end

	if CFG.killFX then
		-- ปิดแทน Destroy: เกมนี้มี UndeadColorCorrection / BunnyChaseCorrection / CampfireEffect
		-- ซึ่งเป็นสัญญาณบอกเหตุการณ์ ลบทิ้งแล้วเล่นตามไม่ได้
		for _, e in ipairs(Lighting:GetChildren()) do
			if isFX(e) then setProp(e, "Enabled", false) end
		end
		-- ตัวที่เกมเพิ่งใส่มา (เปลี่ยนฉากตอนกลางคืน) ให้ปิดด้วย แต่ยังกู้คืนได้
		Lighting.ChildAdded:Connect(function(c)
			if isFX(c) then setProp(c, "Enabled", false) end
		end)
	end

	setProp(Lighting, "GlobalShadows", false)
	setProp(Lighting, "Brightness", 2)
	setProp(Lighting, "OutdoorAmbient", Color3.new(1, 1, 1))
	setProp(Lighting, "Ambient", Color3.new(1, 1, 1))
	setProp(Lighting, "EnvironmentDiffuseScale", 0)
	-- ยิ่งสูบไว้ยิ่งไม่เหมือนพลาสติก แต่ 0 ก็แพงสุด (เป็นสีแบนเป๊ะ)
	setProp(Lighting, "EnvironmentSpecularScale", CFG.plastic and 0.15 or 0)
	-- ชื่อเดิมคือ Forward แต่ Roblox เปลี่ยนเป็น Future แล้ว (อ้างอิงจากค่าเก่าจะ error)
	setProp(Lighting, "Technology", CFG.plastic and Enum.Technology.Future or Enum.Technology.ShadowMap)

	pcall(function() workspace.QualityLevel = Enum.QualityLevel.Level1 end)
	pcall(function() settings().Rendering.QualityLevel = Enum.QualityLevel.Level1 end)
	pcall(function() settings().Rendering.AntiAliasingQuality = 0 end)
	pcall(function() settings().Game.ShadowQuality        = Enum.ShadowQuality.ShadowQuality0 end)
	pcall(function() settings().Game.EffectsQuality       = Enum.EffectsQuality.EffectsQuality0 end)
	pcall(function() settings().Game.TransmissionQuality  = Enum.TransmissionQuality.TransmissionQuality0 end)
end

--=== sweep ================================================================
-- เดิมยก ReplicatedStorage + ReplicatedFirst มาด้วย แต่สองที่นั้นคือที่เกมเก็บ
-- โมเดลต้นแบบของที่คราฟต์/ซื้อ (Crafting Table, ArmourModels, Shops) และ TempStorage
-- ที่ของทุกชิ้นผ่านตอนหยิบเข้ากระเป๋า -> ต้นแบบเสียถาวรโดยไม่ต้องเสียสิ่งของตัวจริง
-- ของที่หยิบออกมาจะถูกวางใน workspace.Items อยู่แล้ว สแกนที่นั่นแทน
local roots = { workspace, Lighting }
if not CFG.skipGUI then
	pcall(function() table.insert(roots, game:GetService("StarterGui")) end)
end

for _, r in ipairs(roots) do
	for _, o in ipairs(r:GetDescendants()) do strip(o) end
	r.DescendantAdded:Connect(strip)  -- catches anything that streams in later
end

if not CFG.skipGUI then
	pcall(function()
		local pg = LocalPlayer:WaitForChild("PlayerGui")
		if CFG.killScripts then
			for _, o in ipairs(pg:GetDescendants()) do
				if o.ClassName == "LocalScript" or o.ClassName == "ModuleScript" then o:Destroy() end
			end
		end
		if CFG.killUI then
			pg:Clear()
			pg.ChildAdded:Connect(function(c) c:Destroy() end)
		else
			for _, o in ipairs(pg:GetDescendants()) do strip(o) end
			pg.DescendantAdded:Connect(strip)
		end
	end)
end

if CFG.killScripts then
	for _, o in ipairs(workspace:GetDescendants()) do
		if o.ClassName == "LocalScript" or o.ClassName == "ModuleScript" then o:Destroy() end
	end
	workspace.DescendantAdded:Connect(function(c)
		if c.ClassName == "LocalScript" or c.ClassName == "ModuleScript" then c:Destroy() end
	end)
end

killFX()
Log.dev("✅ FPS Booster applied")

--=== ตัวละครที่ respawn มาใหม่ =============================================
-- หมายเหตุ: ตอน skipCharacters = true (ค่าเริ่มต้น) ทั้งบล็อกนี้ไม่ทำอะไรเลย
-- เพราะ isCharacter() คืน true ให้ทุกชิ้นในตัวละคร strip() จึง return ทันที
-- บล็อกนี้มีผลเฉพาะตอนปิด skipCharacters
if CFG.plastic and not CFG.skipCharacters then
	local function dressUp(char)
		pcall(function() strip(char) end)
		for _, o in ipairs(char:GetDescendants()) do strip(o) end
		char.DescendantAdded:Connect(strip)
	end
	if LocalPlayer.Character then dressUp(LocalPlayer.Character) end
	LocalPlayer.CharacterAdded:Connect(dressUp)
end
end

-- ============================================
-- UNANCHOR AFTER DRAG
-- (ถูกลบแล้ว - ไม่ช่วย ตอนนี้ไม่มีการปลด Anchored ที่ไหนในสคริปต์)
-- ============================================

-- ============================================
-- MAP PURGE: ลบโมเดลใน workspace.Map ที่ไม่ได้ใช้ (ไม่มี Restore)
-- รันที่ Step 2 เพื่อดันตั้งแต่ตอนเข้าแมพ ช่วงฟาร์มหนักที่สุด
-- (Step 3.7 ทำอีกรอบตอนจบ Stronghold - ถ้ารอบนี้ล้างไปหมดแล้วจะเป็น no-op)
-- ============================================
-- whitelist: เก็บเฉพาะที่สคริปต์/Module อ่านจริง
--   Map.Campground                   ไม่แตะทั้งโฟลเดอร์ (เคยตัดแค่ 3 ชิ้นที่เหลือทิ้ง)
--   Map.Landmarks.Stronghold         Building.Floor + Functional.{FinalGate, Wave1.TriggerZone}
--   Map.Ground                       ตัวละครยืนพื้น (นอนเตียงให้ของเป็น Slept แล้วดึงได้)
--   Map.Foliage                      เฉพาะต้นไม้ที่ตีได้ (Step 3 + 3.5 เอาไม้ไปเผา)
--
-- ทำไม Campground ต้องไม่แตะเลย:
--   1) 803 instance = 1% ของ Map (80,559) ได้ผลลัพธ์แทบไม่มี แต่ความเสี่ยงมีจริง
--   2) พื้นใต้กองไฟอาจเป็นลูกของ Campground ที่ไม่ได้ชื่อ MainFire/CraftingBench/alecCircle
--      ลบทิ้ง = กองไฟลอยกลางอากาศ ของที่วาร์ปมาค้างลอย ไม่ตกลงไปเผา (อาการ Anchored)
--   3) เตียงที่ Step 3.5 ให้เซิร์ฟเวอร์วางอยู่ตรงนี้ ลบแล้วของเป็น Slept ไม่ได้ ดึงไม่ได้
--   4) MainFire คือ dependency หลักของสคริปต์ (firePos + BillboardGui เลข Level) อยู่ในนี้
--
-- ไม่แตะ: ReplicatedStorage, PlayerGui, Lighting, ชั้นบนสุด workspace, StreamingRadius
-- ============================================
-- ประกาศตรงนี้เพราะ Map Purge ใช้ร่วมกับ retryUntil("find Trees") ที่อยู่ทีหลัง
-- ถ้าลบต้นไม้ทิ้ง Step 4 จะค้างตรงนั้นตลอด ไม่ใช่แค่ไม้ไม่พอ
local CHOPPABLE_TREE_NAMES = {
    "Small Tree",
    "Fairy Small Tree",
    "Snowy Small Tree",
    "Birch Tree",
    "Dead Tree1",
    "Dead Tree2",
    "Dead Tree3",
}

-- พื้นจริงที่เกมวางไว้เป็นลูกของโมเดลสิ่งก่อสร้าง (ไม่ใช่พื้นล่องหน)
-- Map.Ground (40x40 tile) ไม่ได้ปูใต้ landmark ทุกตัว เช่น Pitfall Trap / Water Hole /
-- Snare Trap / Open Grave / Well -> ลบโมเดลทั้งชิ้น = พื้นเป็นรู ตัวละครกับมอนตกหลุม
-- พื้นอยู่ได้หลายที่: GrassFolder/Ground/Mud (ส่วนใหญ่) แต่ Volcano / Castle Tower /
-- Cave Entrance / Camp วางพื้นไว้ใน Models/Building/Tower/Tent/Model
-- -> เก็บ BasePart ที่ทึบ + ชนได้ + กว้างพอ ด้วย ไม่ใช่ดูแค่ชื่อโฟลเดอร์
local function destroyKeepGround(inst)
	if inst:IsA("BasePart") then
		-- เก็บเฉพาะแผ่นพื้น: ชนได้, ไม่โปร่งใส, กว้าง >= 12 ทั้ง 2 แกน
		local size = inst.Size
		if not (inst.CanCollide and inst.Transparency <= 0.85
			and size.X >= 12 and size.Z >= 12) then
			pcall(function() inst:Destroy() end)
		end
		return
	end
	if not (inst:IsA("Model") or inst:IsA("Folder")) then
		pcall(function() inst:Destroy() end)  -- Decal/Sound/ฯลฯ
		return
	end
	local n = inst.Name
	if n == "GrassFolder" or n == "Ground" or n == "Mud" then return end
	for _, sub in ipairs(inst:GetChildren()) do
		destroyKeepGround(sub)
	end
	-- ลูกถูกลบหมดแล้ว = เก็บ Model/Folder เปล่าไว้ก็ไม่มีประโยชน์
	if #inst:GetChildren() == 0 then
		pcall(function() inst:Destroy() end)
	end
end

do
local PURGE_KEEP = {
	-- ไม่มี "Map/Campground" = ไม่แตะโฟลเดอร์นั้นเลย (ดูเหตุผลด้านบน)
	["Map/Landmarks"] = { Stronghold = true },
	["Map/Landmarks/Stronghold"] = { Building = true, Functional = true },
}

local purgeMap = workspace:FindFirstChild("Map")
if not purgeMap then
	Log.err("[Purge] workspace.Map not found", "skipping the map cleanup")
	return
end

PURGE_KEEP["Map"] = {
	Campground = true,   -- เก็บทั้งโฟลเดอร์ ไม่ตัดลึก (พื้นใต้กองไฟอาจอยู่ตรงนี้)
	Landmarks  = true,
	Ground     = true,   -- ตัวละครต้องยืนพื้นจริง ไม่งั้นนอนเตียงไม่ได้
	Foliage    = true,   -- ต้องอยู่ใน keep มิฉะนั้น purgePrune ลบทั้งโฟลเดอร์ทิ้งก่อน
	                    -- แล้วลูปหลังหา Foliage ได้ nil (เคยเป็นบั๊กนี้มาแล้ว)
}

-- ต้นไม้ที่ตีได้ = ชื่ออยู่ในรายการ + มี attribute Health
-- เช็คลงไปใน subtree ด้วย เผื่อเกมซ้อนต้นไม้ไว้ใต้โฟลเดอร์ย่อย (เช่น Map.Foliage.Biome.Small Tree)
-- ponytail: เก็บทั้ง subtree ที่มีต้นไม้ข้างใน (ข้างในอาจมีหิน/หญ้าเหลือ) - ถ้า FPS ไม่พอ
-- ค่อยตัดลึกลงไปในโฟลเดอร์ย่อยทีละชั้น
local function purgeIsTree(inst)
	if table.find(CHOPPABLE_TREE_NAMES, inst.Name) and inst:GetAttribute("Health") then
		return true
	end
	for _, d in ipairs(inst:GetDescendants()) do
		if table.find(CHOPPABLE_TREE_NAMES, d.Name) and d:GetAttribute("Health") then
			return true
		end
	end
	return false
end

local function purgePathOf(inst)
	local parts, p = {}, inst
	while p and p ~= workspace do
		table.insert(parts, 1, p.Name)
		p = p.Parent
	end
	return table.concat(parts, "/")
end

local function purgePrune(inst)
	local keep = PURGE_KEEP[purgePathOf(inst)]
	if not keep then return end
	for _, child in ipairs(inst:GetChildren()) do
		if not keep[child.Name] and not isEventLandmark(child.Name) then
			-- Landmarks: เก็บพื้นจริงของ landmark ไว้ (Ground/GrassFolder/Mud) กันพื้นเป็นรู
			if inst == purgeMap:FindFirstChild("Landmarks") then
				destroyKeepGround(child)
			else
				pcall(function() child:Destroy() end)
			end
		end
	end
end

local function purgeSweep()
	purgePrune(purgeMap)
	-- Foliage: เก็บเฉพาะต้นไม้ที่ตีได้ ที่เหลือลบ (35k instance -> เฉพาะต้นไม้จริง)
	-- ต้องเก็บทุกคลาส ไม่ใช่แค่ Woodsman
	local foliage = purgeMap:FindFirstChild("Foliage")
	if foliage then
		for _, child in ipairs(foliage:GetChildren()) do
			if not purgeIsTree(child) then
				pcall(function() child:Destroy() end)
			end
		end
	end

	-- Campground: ไม่แต้ว (ไม่มีใน PURGE_KEEP = purgePrune จะ return ทันทีถ้าเรียก)
	local landmarks = purgeMap:FindFirstChild("Landmarks")
	if landmarks then
		purgePrune(landmarks)
		purgePrune(landmarks:FindFirstChild("Stronghold"))
	end
end

purgeSweep()   -- รอบแรกทันทีตอนเข้าแมพ ลบให้จบก่อนฟาร์ม

task.spawn(function()   -- แมพสตรีมเข้ามาเรื่อย ๆ ต้องตามลบต่อ
	-- ห่าง 30 วิ ไม่ใช่ 2: ลบถี่ = เซิร์ฟส่งของที่ลบกลับมาใหม่ = เกิด
	-- ลบ→โหลดวนทุก 2 วิตอนบิน กินเฟรมไป 50-65% (destroy + สร้าง physics body ใหม่คือคำสั่งแพงที่สุด)
	-- ระหว่างบิน StreamingRadius ดันของเก่าออกเองอยู่แล้ว ~0.5 วิ ไม่ต้องลบถี่เพื่อประหยัด RAM
	while purgeMap.Parent do
		task.wait(30)
		purgeSweep()
	end
end)
end

task.spawn(function()
    local Client = require(LocalPlayer.PlayerScripts.Client)
    local MAX_HUNGER = 200
    local MIN_HUNGER = 150

    local function getHunger()
        return LocalPlayer:GetAttribute("Hunger") or 100
    end

    local function getHRP()
        local char = LocalPlayer.Character
        return char and char:FindFirstChild("HumanoidRootPart")
    end

    local function getItemPos(item)
        if item:IsA("Model") then
            if item.PrimaryPart then return item.PrimaryPart.Position end
            local part = item:FindFirstChildWhichIsA("BasePart", true)
            return part and part.Position
        elseif item:IsA("BasePart") then
            return item.Position
        end
        return nil
    end

    -- เนื้อ/ปลาดิบ = กินแล้วเสียเลือด -> ห้ามกินถ้ามีของสุก
    -- รายชื่อดิบมาจาก Recipes.Types (index 1 ของแต่ละกลุ่ม คือของดิบ, index 2 = "Cooked ...")
    local function isRawFood(name)
        if name == "Morsel" or name == "Turkey Leg" then return true end
        local recipes = Client.Databases and Client.Databases.Recipes
        local types = recipes and recipes.Types
        if not types then return false end
        for _, group in pairs(types) do
            if group[1] == name then return true end
        end
        return false
    end

    local function findClosestFood()
        local hrp = getHRP()
        if not hrp then return nil end

        local closest, closestDist = nil, math.huge
        local rawFood, rawDist = nil, math.huge   -- ใช้เฉพาะเมื่อไม่มีของสุกเลย

        for _, item in ipairs(workspace.Items:GetChildren()) do
            local restore = item:GetAttribute("RestoreHunger")
            if restore and restore > 0 then
                local owner = item:GetAttribute("Owner")
                local interaction = item:GetAttribute("Interaction")
                local skip = false

                if owner and owner ~= LocalPlayer.UserId then skip = true end
                if interaction and interaction ~= "Item" and interaction ~= "Tool" then skip = true end
                if LocalPlayer:GetAttribute("Class") == "Bunny" and item:GetAttribute("HasMeat") then skip = true end

                if not skip then
                    local pos = getItemPos(item)
                    if pos then
                        local dist = (pos - hrp.Position).Magnitude
                        if isRawFood(item.Name) then
                            if dist < rawDist then
                                rawDist = dist
                                rawFood = item
                            end
                        elseif dist < closestDist then
                            closestDist = dist
                            closest = item
                        end
                    end
                end
            end
        end
        return closest or rawFood, closest and closestDist or rawDist
    end

    local function pullItem(item)
        local hrp = getHRP()
        if not hrp then return false end

        local success = false
        if _G.StrongholdWaitWindow == true then
            -- F-06: non-blocking. If another owner (e.g. a warp "Pull") holds DragLock, skip this item this tick.
            local owner = "Eat"
            if not DragLock.tryAcquire(owner) then
                return "BUSY"
            end
            do
                success = pcall(function()
                    local StartDrag = ReplicatedStorage.RemoteEvents.RequestStartDraggingItem
                    local StopDrag = ReplicatedStorage.RemoteEvents.StopDraggingItem

                    StartDrag:FireServer(item)
                    task.wait(0.1)

                    if item:IsA("Model") then
                        item:PivotTo(CFrame.new(hrp.Position))
                    else
                        item.CFrame = CFrame.new(hrp.Position)
                    end

                    task.wait(0.1)
                    StopDrag:FireServer(item)
                end)
                DragLock.release(owner)
            end
        else
            success = pcall(function()
                local StartDrag = ReplicatedStorage.RemoteEvents.RequestStartDraggingItem
                local StopDrag = ReplicatedStorage.RemoteEvents.StopDraggingItem

                StartDrag:FireServer(item)
                task.wait(0.1)

                if item:IsA("Model") then
                    item:PivotTo(CFrame.new(hrp.Position))
                else
                    item.CFrame = CFrame.new(hrp.Position)
                end

                task.wait(0.1)
                StopDrag:FireServer(item)
            end)
        end
        return success
    end
    -- C2: exported so the coin pass can reuse the game's pull (this function is defined inside the auto-eat task).
    _G.pullItem = pullItem

    local function consumeItem(item)
        if not Client.PlayerHandler.Alive then return false end

        local parent = item.Parent
        item.Parent = ReplicatedStorage.TempStorage

        -- pcall กัน invoke throw (ไอเทมหาย/ย้ายระหว่าง pull): เดิม error ฆ่า coroutine ของ auto-eat ถาวร
        -- และไอเทมค้างใน TempStorage - คืนกลับทุกกรณี
        local ok, result = pcall(function()
            return Client.Events.RequestConsumeItem:InvokeServer(item)
        end)
        if not ok or not (result and result.Success) then
            item.Parent = parent
            return false
        end

        return true
    end

    -- Continuous loop
    while true do
        local currentHunger = getHunger()

        if currentHunger < MIN_HUNGER then
            local food = findClosestFood()
            if food then
                -- F-06: consume only after a real pull. "BUSY" = DragLock held elsewhere; false = pull errored or no HRP.
                if pullItem(food) == true then
                    consumeItem(food)
                end
            end
        end

        task.wait(0.2)
    end
end)

Log.dev("✅ God Mode Running")
Log.dev("✅ Auto-Eat Running")

-- ============================================
-- DEATH WATCHER: ตายแล้วรอ 5 วิ กดเล่นใหม่
-- เดิมฟังแค่ Humanoid.Died ซึ่งตอนตาย "ระหว่าง Stronghold" ไม่ยอมฟิง
-- (เกมใช้ระบบเลือด custom - เหมือนมอนที่อ่านเลือดจาก attribute "Health")
-- จึงเช็คหลายสัญญาณพร้อมกันแบบ poll ตลอด:
--   1) Humanoid.Health <= 0          (ตายแบบปกติ)
--   2) attribute "Health" <= 0       บนโมเดลตัวละคร (ระบบเลือด custom)
--   3) attribute "Dead" == true      flag ตายของเกม
--   4) อยู่แมพฟาร์มแต่ Character หายค้าง > 2 วิ (ค้างหน้าจอเลือกเล่นใหม่)
-- ============================================

task.spawn(function()
    local AcceptPlayAgain = ReplicatedStorage:WaitForChild("RemoteEvents"):WaitForChild("AcceptPlayAgain")
    local handling = false

    -- รอ character แรกก่อน กัน false positive ตอนสคริปต์เพิ่งเริ่ม/เพิ่งเข้าแมพ
    if not (LocalPlayer.Character and LocalPlayer.Character.Parent) then
        LocalPlayer.CharacterAdded:Wait()
    end

    -- เช็คว่า "ตาย" จากหลายสัญญาณ (สัญญาณไหนเจอก่อนก็ถือว่าตาย)
    local function isDeadNow()
        local char = LocalPlayer.Character
        if not (char and char.Parent) then return false end -- เคสนี้จับใน loop หลักด้วย timer

        local hum = char:FindFirstChildOfClass("Humanoid")
        if hum and hum.Health <= 0 then return true end

        local attrHP = char:GetAttribute("Health")
        if type(attrHP) == "number" and attrHP <= 0 then return true end

        if char:GetAttribute("Dead") == true then return true end

        return false
    end

    local function clickPlayAgain()
        if handling then return end
        handling = true
        Log.dev("[DEATH] Character died - waiting 5s then respawning")
        pcall(updateStatus, "Died - Play Again in 5s...")
        task.wait(5)

        -- กดซ้ำจนกว่าจะเกิดใหม่จริง (กันกดครั้งเดียวแล้วหลุด)
        Log.dev("Clicking Play Again...")
        for _ = 1, 15 do
            local char = LocalPlayer.Character
            local hum = char and char:FindFirstChildOfClass("Humanoid")
            if char and char.Parent and hum and hum.Health > 0 then
                Log.dev("[DEATH] Respawned!")
                break
            end
            pcall(updateStatus, "Died - Clicking Play Again...")
            pcall(function() AcceptPlayAgain:FireServer() end)
            task.wait(1)
        end
        handling = false
    end

    -- poll เร็วๆ ตลอดเวลา - จับตายทุกรูปแบบ รวมตอนอยู่ Stronghold
    local missingSince = nil
    while true do
        local char = LocalPlayer.Character
        if char and char.Parent then
            missingSince = nil
            if not handling and isDeadNow() then
                clickPlayAgain()
            end
        elseif game.PlaceId ~= 79546208627805 then
            -- อยู่แมพฟาร์มแต่ Character หายไป = ตายค้างหน้าจอเล่นใหม่
            missingSince = missingSince or os.clock()
            if not handling and os.clock() - missingSince >= 2 then
                missingSince = nil
                Log.dev("[DEATH] Character missing in farm map - treating as death")
                clickPlayAgain()
            end
        end
        task.wait(0.25)
    end
end)

Log.dev("✅ Death Watcher Running")

-- ============================================
-- HP ZERO WATCHER: เซ็ตเลือดเป็น 0 เฉพาะ "มอน StrongholdEnemy" ตลอดเวลา
-- เช็คจาก attribute "StrongholdEnemy" บนตัวโมเดลใน workspace.Characters
-- (ไม่กรองด้วยชื่อ/ระยะแล้ว - Juggernaut Cultist ฯลฯ มี flag นี้ = true)
-- สำคัญ: บางตัวระบบอ่านเลือดจาก attribute "Health" บนโมเดลหลักเอง ไม่ใช่ Humanoid
-- เลือด 0 = ตายปลอม fight loop จะตีต่อ 1 รอบให้ตายจริง
-- ============================================

-- เช็คว่าโมเดลนี้เป็นมอน Stronghold หรือไม่ (จาก attribute บนโมเดลโดยตรง)
local function isStrongholdEnemy(model)
    if typeof(model) ~= "Instance" or not model.Parent then return false end
    if model:GetAttribute("StrongholdEnemy") ~= true then return false end
    -- Necromancer summons: ห้ามตี/ห้ามเซ็ตเลือด 0 (ยังติด StrongholdEnemy อยู่)
    if model:GetAttribute("Resurrected") == true then return false end
    if model:GetAttribute("NotAttackable") == true then return false end
    if Players:GetPlayerFromCharacter(model) then return false end
    return true
end

local function isAttackableModel(model)
    return typeof(model) == "Instance"
        and model.Parent
        and model:GetAttribute("NotAttackable") ~= true
        and model:GetAttribute("NotDamageable") ~= true
end

-- เคลียร์เลือดมอน 1 ตัว: เซ็ตทั้ง attribute "Health" บนโมเดลหลัก + Humanoid.Health
-- (Humanoid บางตัวอาจอยู่ลึกในโมเดล ใช้ recursive fallback) - คืน true ถ้าช่องทางไหนเป็น 0
-- ข้อยกเว้น: Deer = ห้ามลดเลือดเด็ดขาด (จัดการด้วย Deer Watcher แทน)
-- ข้อยกเว้น: Necromancer ที่ตั้ง UpgradeClass ไว้และยังไม่ Lv.3
--   มี pet + PetDamage ยังไม่ถึงเกณฑ์ = ห้ามลดเลือด (ปล่อยให้ pet ตีเก็บ PetDamageDealt)
--   ไม่มี pet, หรือ PetDamage ถึงเกณฑ์แล้ว = ลดเลือดเป็น 0 ได้
--     (ถึงเกณฑ์แล้ว pet ตีไปก็ไม่นับ ขาดแค่ soul -> ต้องรีบฆ่าให้เร็ว)
local function zeroEnemyHealth(model)
    if model.Name == "Deer" then return false end
    -- Witch with an unfinished HitPotion quest: potion only, never zero the cultists' HP
    local witchModule = _G.WSM_Witch
    if witchModule and witchModule.specialWeaponOnly and witchModule.specialWeaponOnly() then return false end
    -- Ghost Ranger with an unfinished GhostCrossbowHits quest: crossbow only, never zero the cultists' HP
    local ghostModule = _G.WSM_GhostRanger
    if ghostModule and ghostModule.specialWeaponOnly and ghostModule.specialWeaponOnly() then return false end
    -- Gunslinger in plain hit mode (a zeroed monster did not count for TrustyRevolverKills): never zero the HP
    local gunslingerModule = _G.WSM_Gunslinger
    if gunslingerModule and gunslingerModule.noZero and gunslingerModule.noZero() then return false end
    if LocalPlayer:GetAttribute("Class") == "Necromancer"
        and (LocalPlayer:GetAttribute("ClassLevel") or 1) < 3
        and (LocalPlayer:GetAttribute("CurrentPets") or 0) > 0
        and type(Config.UpgradeClass) == "table" then
        local lvl = LocalPlayer:GetAttribute("ClassLevel") or 1
        local reqs = CLASS_QUESTS.Necromancer and CLASS_QUESTS.Necromancer[lvl + 1]
        local goal = reqs and reqs.PetDamageDealt
        local cpf = LocalPlayer:FindFirstChild("ClassProgress")
        local cpc = cpf and cpf:FindFirstChild("Necromancer")
        local have = (classStatCache.Necromancer and classStatCache.Necromancer.PetDamageDealt)
            or (cpc and cpc:GetAttribute("PetDamageDealt"))
            or 0
        local petDone = not goal or have >= goal
        if not petDone then
            for _, name in ipairs(Config.UpgradeClass) do
                if name == "Necromancer" then return false end
            end
        end
    end
    pcall(function() model:SetAttribute("Health", 0) end)

    local zeroed = model:GetAttribute("Health") == 0
    local hum = model:FindFirstChildOfClass("Humanoid")
        or model:FindFirstChildWhichIsA("Humanoid", true)
    if hum then
        pcall(function() hum.Health = 0 end)
        if hum.Health == 0 then zeroed = true end
    end
    return zeroed
end

task.spawn(function()
    while true do
        local chars = workspace:FindFirstChild("Characters")
        if chars then
            for _, model in ipairs(chars:GetChildren()) do
                -- _G.WSM_StrongholdChaseMode (set by Module_Stronghold while its chase sweep runs):
                -- only zero the cultists that already chase us, the others are left alone until they do
                if isStrongholdEnemy(model)
                    and (_G.WSM_StrongholdChaseMode ~= true
                        or model:GetAttribute("ChasingPlayer") == LocalPlayer.UserId) then
                    local hum = model:FindFirstChildOfClass("Humanoid")
                    local attrHealth = model:GetAttribute("Health")
                    local needsZero = (hum ~= nil and hum.Health > 0)
                        or (attrHealth ~= nil and attrHealth > 0)
                    if needsZero then
                        zeroEnemyHealth(model)
                    end
                end
            end
        end
        task.wait(0.2)
    end
end)

Log.dev("✅ HP Zero Watcher Running")

-- ============================================
-- DEER WATCHER: เจอ workspace.Characters.Deer = วาร์ปมันไปไกลๆ แล้วลบโมเดลทิ้งทันที
-- ไม่ลดเลือด Deer (zeroEnemyHealth + findCultists ดักชื่อไว้แล้ว)
-- ถ้า server ส่งมันกลับมาใหม่ = เจอซ้ำ วาร์ป + ลบใหม่ วนแบบนี้ไปเรื่อยๆ
-- ============================================
task.spawn(function()
    while true do
        local chars = workspace:FindFirstChild("Characters")
        local deer = chars and chars:FindFirstChild("Deer")
        if deer then
            pcall(function()
                -- วาร์ปไปไกลๆ ก่อน (สุดยอดขึ้นไป 5000 studs จากตำแหน่งเดิม)
                local farPos
                if deer:IsA("Model") then
                    farPos = deer:GetPivot().Position + Vector3.new(0, 5000, 0)
                    deer:PivotTo(CFrame.new(farPos))
                else
                    local root = deer:FindFirstChild("HumanoidRootPart") or deer.PrimaryPart
                        or deer:FindFirstChildWhichIsA("BasePart")
                    if root then
                        farPos = root.Position + Vector3.new(0, 5000, 0)
                        root.CFrame = CFrame.new(farPos)
                    end
                end
            end)
            task.wait(0.1)
            pcall(function() deer:Destroy() end)
            Log.dev("[Deer] Found Deer - warped far away & destroyed")
        end
        task.wait(0.2)
    end
end)

Log.dev("✅ Deer Watcher Running")

-- ============================================
-- STEP 3: Farm Trees and Upgrade Fire
-- ============================================

Log.dev("\n[Step 3] Starting tree farming and fire upgrade...")
updateStatus("Finding Fire...")

local player = LocalPlayer
local character = player.Character or player.CharacterAdded:Wait()
local humanoidRootPart = character:WaitForChild("HumanoidRootPart")
local humanoid = character:WaitForChild("Humanoid")

-- respawn แล้วอัปเดตตัวแปรที่ warp ใช้ ให้เป็นของสดตลอด
player.CharacterAdded:Connect(function(char)
    character = char
    humanoidRootPart = char:WaitForChild("HumanoidRootPart", 10)
    humanoid = char:WaitForChild("Humanoid", 10)
end)

-- เปิดโล่รอบตัวตั้งแต่เริ่มฟาร์ม (weld ติดตัว ตามเราทันทีจนจบเกม)
buildShield()

-- รันซ้ำในแมพเดิมหลังจบ Stronghold ไม่ได้: Step 3.7 ลบ Map.Campground ทิ้งหมด (รวม MainFire)
-- retryUntil เดิมวนไม่รู้จบ (ไม่มี timeout) = ค้าง 40+ นาที ไม่บอกอะไร
-- แก้: รอ 15 วินาที ถ้ายังไม่มี MainFire = แมพนี้ถูกล้างจากรอบก่อน หรือไม่ใช่แมพฟาร์ม
--      เดิมเตะกลับ Lobby เอาห้องใหม่ -> เลิกแล้ว รอต่อ
--      เหตุผลที่รอไม่ได้: MainFire = จุดยึดทั้งสคริปต์ firePos ใช้วางแพลตฟอร์ม วาร์ปของ และวนเก็บทรัพยากร
local mainFire = nil
local firePos -- [locals-reduce P3-11] declared here, assigned inside the block below
do -- [locals-reduce P3-11] scoped block start
local waitedFire = 0
while not mainFire do
    local map = workspace:FindFirstChild("Map")
    local camp = map and map:FindFirstChild("Campground")
    mainFire = camp and camp:FindFirstChild("MainFire")

    if not mainFire then
        if waitedFire % 10 == 0 then
            Log.dev(("  ...find MainFire not yet (%.0fs)"):format(waitedFire))
        end
        updateStatus(("find MainFire... (%.0fs)"):format(waitedFire))
        task.wait(0.5)
        waitedFire += 0.5
    end
end

local firePart = retryUntil("find Fire part", function()
    return mainFire:FindFirstChildWhichIsA("BasePart", true)
end)

firePos = firePart.Position
end -- [locals-reduce P3-11] scoped block end
updateStatus("Finding Trees...")

-- บูตครบแล้ว (God mode/Anti-Share/Auto-Eat/shield/MainFire พร้อม) = ปลด watchdog
_G.KaitunExecuted = true


local trees = retryUntil("find Trees", function()
    local found = {}
    for _, item in ipairs(workspace:GetDescendants()) do
        if item:GetAttribute("Health") and table.find(CHOPPABLE_TREE_NAMES, item.Name) then
            table.insert(found, item)
        end
    end
    if #found > 0 then return found end
    return nil
end, 1)

-- collectTrees: function สำหรับ Woodsman module เรียกใช้ (คืน table เรียงตามระยะจาก firePos)
collectTrees = function()
    local found = {}
    for _, item in ipairs(workspace:GetDescendants()) do
        if item:GetAttribute("Health") and table.find(CHOPPABLE_TREE_NAMES, item.Name) then
            table.insert(found, item)
        end
    end
    table.sort(found, function(a, b)
        local posA = a:IsA("Model") and a:GetPivot().Position or a.Position
        local posB = b:IsA("Model") and b:GetPivot().Position or b.Position
        local distA = (posA - firePos).Magnitude
        local distB = (posB - firePos).Magnitude
        return distA < distB
    end)
    return found
end

updateStatus("Sorting Trees...")

table.sort(trees, function(a, b)
    local posA = a:IsA("Model") and a:GetPivot().Position or a.Position
    local posB = b:IsA("Model") and b:GetPivot().Position or b.Position
    local distA = (posA - firePos).Magnitude
    local distB = (posB - firePos).Magnitude
    return distA < distB
end)

updateStatus("Finding Best Axe...")

-- เลือกขวานสำหรับ "ตัดต้นไม้" → ใช้ WeaponResourceDamage สูงสุด
local bestAxeChop = nil
do
    local inv = player:FindFirstChild("Inventory")
    if inv then
        local best, bestDmg = nil, -1
        for _, tool in ipairs(inv:GetChildren()) do
            if tool:GetAttribute("ToolName") == "GenericAxe" then
                local dmg = tool:GetAttribute("WeaponResourceDamage") or 0
                if dmg > bestDmg then
                    bestDmg = dmg
                    best = tool
                end
            end
        end
        bestAxeChop = best  -- nil ได้ถ้าไม่มี GenericAxe (RequestEquipItem(nil) จะ throw ซึ่งดีกว่า silent bug)
    end
end

-- เลือกขวานสำหรับ "ตีมอน" → ใช้ WeaponDamage สูงสุด
local bestAxeCombat = nil
do
    local inv = player:FindFirstChild("Inventory")
    if inv then
        local best, bestDmg = nil, -1
        for _, tool in ipairs(inv:GetChildren()) do
            if tool:GetAttribute("ToolName") == "GenericAxe" then
                local dmg = tool:GetAttribute("WeaponDamage") or 0
                if dmg > bestDmg then
                    bestDmg = dmg
                    best = tool
                end
            end
        end
        bestAxeCombat = best
    end
end

updateStatus("Equipping Axe...")

local Client = require(player.PlayerScripts.Client)

-- Globals ที่ Woodsman module ต้องการ
local Event = ReplicatedStorage.RemoteEvents.ToolDamageObject
local ownerId = tostring(player.UserId) .. "_" .. player.UserId
_G.Event = Event  -- ponytail: expose for remote Woodsman InvokeServer; upgrade to scoped if audit needed
_G.ownerId = ownerId

-- Combat constants (shared กับ Vampire/Alien/BGH modules)
local HOVER_HEIGHT = 20
local function getToolCooldown(tool)
    local cooldown = tool and tool:GetAttribute("ToolCooldown")
    return type(cooldown) == "number" and cooldown > 0 and cooldown or 0.5
end
local ATTACK_INTERVAL = 0.1

-- Expose functions ให้ Module (local functions ไม่อยู่ใน _G โดย default)
_G.zeroEnemyHealth = zeroEnemyHealth
_G.forceTeleportLobby = forceTeleportLobby
_G.shouldSkipName = shouldSkipName
-- ponytail: basic skip names (Cultist + Deer) if real def missed; upgrade when full skip list available
if type(shouldSkipName) ~= "function" then
    shouldSkipName = function(n) return n == "Cultist" or n == "Deer" or n:find("Cultist") ~= nil or n:find("Deer") ~= nil or false end
    _G.shouldSkipName = shouldSkipName
end
_G.floatAP = floatAP
_G.floatAO = floatAO
_G.HOVER_HEIGHT = HOVER_HEIGHT
_G.ATTACK_INTERVAL = ATTACK_INTERVAL
_G.getToolCooldown = getToolCooldown
_G.bestAxeCombat = bestAxeCombat
_G.updateStatus = updateStatus
_G.bestAxeChop = bestAxeChop  -- ponytail: expose chop axe too; add if module needs tree-cut ref
_G.Client = Client -- ponytail: expose Client for remote Woodsman module equip; upgrade to scoped require if audit needed

-- Expose globals ที่ Module ใช้
_G.LocalPlayer = LocalPlayer
_G.CLASS_QUESTS = CLASS_QUESTS
_G.classStatCache = classStatCache

-- Expose Dissolve remote (ใช้ใน Module_Alien)
do -- [locals-reduce P3-01] scoped block start
local dissolveRemote_outer = game:GetService("ReplicatedStorage")
    :FindFirstChild("RemoteEvents")
    and game:GetService("ReplicatedStorage").RemoteEvents:FindFirstChild("RequestDissolveEnemy")
_G.dissolveRemote = dissolveRemote_outer
end -- [locals-reduce P3-01] scoped block end

-- Load class modules จาก GitHub (จะ obfuscator ทีหลัง)
local function loadClassModule(name, flagName)
    local mod
    do
        local success, result = pcall(function()
            return loadstring(game:HttpGet("https://raw.githubusercontent.com/SugarCreamPremium/99/refs/heads/main/" .. name))()
        end)
        if success and result then
            local classNames = {
                isWoodsman = "Woodsman",
                isVampire = "Vampire",
                isAlienScientist = "Alien Scientist",
                isBigGameHunter = "Big Game Hunter",
                isGhostRanger = "Ghost Ranger",
            }
            result[flagName] = (LocalPlayer:GetAttribute("Class") or "Unknown")
                == (classNames[flagName] or name:match("Module_(.+)%.lua"))
            mod = result
            Log.dev("[" .. name:match("Module_(.+)%.lua") .. "] Module loaded")
        else
            Log.err("[" .. name:match("Module_(.+)%.lua") .. "] module could not be loaded (GitHub unreachable or script error)", "continuing without that class logic")
            mod = { [flagName] = false }
        end
    end
    return mod
end

-- Set class flag ก่อน load module (เพราะ module อ่านจาก outer scope)
local __currentClass = LocalPlayer:GetAttribute("Class") or "Unknown"
_G.__WSM_currentClass = __currentClass

local Woodsman = loadClassModule("Module_Woodsman.lua", "isWoodsman")
_G.__WSM_currentClass = nil  -- cleanup

-- Set flag สำหรับ Vampire/Alien/BGH
_G.__WSM_currentClass = __currentClass
local Vampire = loadClassModule("Module_Vampire.lua", "isVampire")
local Alien = loadClassModule("Module_Alien.lua", "isAlienScientist")
local BGH = loadClassModule("Module_BGH.lua", "isBigGameHunter")
local Necromancer = loadClassModule("Module_Necromancer.lua", "isNecromancer")
_G.WSM_Witch = loadClassModule("Module_Witch.lua", "isWitch")  -- global on purpose: no free local slots left
_G.WSM_GhostRanger = loadClassModule("Module_GhostRanger.lua", "isGhostRanger")  -- global on purpose: no free local slots left
_G.WSM_Assassin = loadClassModule("Module_Assassin.lua", "isAssassin")  -- global on purpose: no free local slots left
_G.WSM_Pyromaniac = loadClassModule("Module_Pyromaniac.lua", "isPyromaniac")  -- global on purpose: no free local slots left
_G.WSM_Gunslinger = loadClassModule("Module_Gunslinger.lua", "isGunslinger")  -- global on purpose: no free local slots left
_G.__WSM_currentClass = nil  -- cleanup

-- Vampire state and helpers are owned by Module_Vampire.lua.
local isVampire = Vampire.isVampire == true
local isAlienScientist = Alien.isAlienScientist == true
local isNecromancer = Necromancer.isNecromancer == true
local isAlienScientistAllQuestDone = Alien.isAllQuestDone
local isVampireAllQuestDone = Vampire.isAllQuestDone
local vampireScythe = (LocalPlayer:FindFirstChild("Inventory")
    and LocalPlayer.Inventory:FindFirstChild("Vampire Scythe"))

retryUntil("equip axe", function()
    Client.InventoryHandler.RequestEquipItem(bestAxeChop)
    for _ = 1, 10 do
        local char = LocalPlayer.Character
        local th = char and char:FindFirstChild("ToolHandle")
        if th and th:FindFirstChild("OriginalItem") then return th end
        task.wait(0.1)
    end
    return nil
end, 0.5)

-- ค่าเริ่มต้นของ axe (combat = bestAxeCombat; chop loop จะ re-equip axeChop ก่อนตัดเอง)
local axe = bestAxeCombat

local currentClass = LocalPlayer:GetAttribute("Class")
local currentLevel = LocalPlayer:GetAttribute("ClassLevel") or 1
Log.dev(string.format("[Class] Using: %s (Level %d)", tostring(currentClass), currentLevel))
workspace:WaitForChild(LocalPlayer.Name)

-- ============================================
-- ALIEN SCIENTIST CLASS HELPERS  (โหลดจาก Module_Alien.lua)
-- ============================================

-- ============================================
-- Big Game Hunter helpers are provided by Module_BGH.lua.

do -- [locals-reduce P3-02] scoped block start
local HP_SKIP_THRESHOLD = 100  -- ข้าม NPC ที่ HP > 100 (Mossy Mammoth, etc.)

local function findNightMonsters()
    local list = {}
    local chars = workspace:FindFirstChild("Characters")
    if not chars then return list end

    for _, model in ipairs(chars:GetChildren()) do
        -- ข้ามชื่อที่ห้ามตี (exact + keywords)
        if isAttackableModel(model)
            and ((_G.shouldSkipName and not _G.shouldSkipName(model.Name)) or (not _G.shouldSkipName and true)) then
            -- ข้าม Cultist (StrongholdEnemy) / ก้อนน้ำแข็ง (Resource = IceBlock:
            -- ต้องใช้ที่เจาะ/ค้อนตีถึงแตก ตีด้วยขวาน = เสียเวลา)
            if model:GetAttribute("StrongholdEnemy") ~= true
                -- never hit tamed pets, lost children / bag-able NPCs or other players' characters
                and model:GetAttribute("Tamed") ~= true
                and model:GetAttribute("Lost") == nil
                and model:GetAttribute("Interaction") ~= "CanBeBagged"
                and not string.find(model.Name, "Lost Child", 1, true)
                and not Players:GetPlayerFromCharacter(model)
                and model:GetAttribute("NotAttackable") ~= true
                and model:GetAttribute("Resurrected") ~= true
                and model:GetAttribute("Resource") ~= "IceBlock"
                and not model:HasTag("IceBlock") then
                -- ข้าม Friendly/Pet tag
                local hasFactionTag = model:HasTag("Friendly")
                    or model:HasTag("Pet")
                    or model:HasTag("Ally")
                if not hasFactionTag then
                    local hum = model:FindFirstChildOfClass("Humanoid")
                        or model:FindFirstChildWhichIsA("Humanoid", true)
                    if hum and hum.Parent and hum.Health > 0 then
                        -- ข้าม NPC ที่ HP > threshold (Mossy Mammoth, Bear, Hellephant, etc.)
                        if hum.Health > HP_SKIP_THRESHOLD then
                            continue
                        end
                        table.insert(list, model)
                    end
                end
            end
        end
    end
    return list
end
_G.findNightMonsters = findNightMonsters  -- ponytail: expose after definition
end -- [locals-reduce P3-02] scoped block end

-- ============================================
-- MELEE KILL: zero the HP only AFTER the server starts the chase, then one hit
-- (replaces "zero -> wait 1s -> hit" in Woodsman / BGH / Assassin / Necromancer; adapted from KillMonster.lua)
--   * zeroing the HP only sticks when the server starts the chase (ChasingPlayer = our UserId) AFTER we zeroed
--   * the chase starts 0.2-1.2s after we arrive, so we wait for that event instead of a fixed 1s
--   * monsters that never chase (Bunny) or that refuse the zero (Deer, special-weapon modes) -> plain hits at the weapon cooldown
--   * the server answers nil while the weapon cooldown runs (no damage): the hit is retried in ~0.1s
--   * StrongholdEnemy models are already kept at 0 HP by the HP Zero Watcher: they keep the old "zero, wait 1s, hit"
--   * never touches what findNightMonsters already skips (NotAttackable / NotDamageable / IceBlock / Tamed / Lost / players)
-- opts: snap(m) = move above the monster | abort() = true stops now | cooldown | deadline (os.clock time, default +20s)
--       hit(m, weapon) = custom hit returning the remote result (nil = cooldown, "skip" = cannot be damaged)
-- returns dead (bool), how: "onehit" | "plain" | "timeout" | "abort" | "skip" | "gone"
-- ============================================
_G.WSM_MeleeKillMiss = _G.WSM_MeleeKillMiss or {} -- monster name -> consecutive no-chase misses
_G.WSM_MeleeKill = function(m, weapon, opts)
    opts = opts or {}
    local GATE_TIMEOUT, MAX_MISSES, SETTLE = 5.0, 3, 0.05
    local NEVER_CHASE = { Bunny = true } -- these flee instead of chasing
    local plrs = game:GetService("Players")
    local me = plrs.LocalPlayer
    local misses = _G.WSM_MeleeKillMiss

    if typeof(m) ~= "Instance" or not m.Parent then return true, "gone" end
    if m:GetAttribute("NotAttackable") == true or m:GetAttribute("NotDamageable") == true
        or m:GetAttribute("Resurrected") == true or m:GetAttribute("Tamed") == true
        or m:GetAttribute("Lost") ~= nil or m:GetAttribute("Resource") == "IceBlock"
        or m:HasTag("IceBlock") or plrs:GetPlayerFromCharacter(m) then
        return false, "skip"
    end

    local function isDead(x)
        return not x.Parent or x:GetAttribute("Dead") == true or x:HasTag("CultistCorpse")
    end
    local function stop()
        if type(opts.abort) ~= "function" then return false end
        local ok, r = pcall(opts.abort)
        return ok and r == true
    end
    local function snap()
        if type(opts.snap) == "function" then pcall(opts.snap, m) end
    end
    local function hit()
        if type(opts.hit) == "function" then
            local ok, res = pcall(opts.hit, m, weapon)
            return ok and res or nil
        end
        local char = me.Character
        local hrp = char and char:FindFirstChild("HumanoidRootPart")
        local ev, owner = _G.Event, _G.ownerId
        if not (hrp and ev and owner) then return nil end
        local ok, res = pcall(function() return ev:InvokeServer(m, weapon, owner, hrp.CFrame, false) end)
        return ok and res or nil
    end

    local cooldown = opts.cooldown or (weapon and weapon:GetAttribute("ToolCooldown")) or 0.5
    cooldown = math.max(tonumber(cooldown) or 0.5, 0.1)
    local deadline = opts.deadline or (os.clock() + 20)

    snap()
    if m:GetAttribute("StrongholdEnemy") == true then
        -- already zeroed by the watcher: old recipe
        pcall(_G.zeroEnemyHealth, m)
        task.wait(1)
        if hit() == "skip" then return false, "skip" end
    elseif not NEVER_CHASE[m.Name] and (misses[m.Name] or 0) < MAX_MISSES then
        local okZ, zeroed = pcall(_G.zeroEnemyHealth, m)
        if okZ and zeroed == true then
            local t0, chased, lastStop = os.clock(), false, os.clock()
            while os.clock() - t0 < GATE_TIMEOUT and not isDead(m) do
                if m:GetAttribute("ChasingPlayer") == me.UserId then chased = true break end
                if os.clock() - lastStop >= 0.25 then
                    lastStop = os.clock()
                    if stop() then return false, "abort" end
                end
                task.wait(0.03)
            end
            if isDead(m) then return true, "plain" end
            if chased then
                misses[m.Name] = 0
                task.wait(SETTLE) -- the zero must reach the server first
                for _ = 1, 3 do -- nil = weapon cooldown still running (no damage)
                    local r = hit()
                    if r == "skip" then return false, "skip" end
                    if r ~= nil then break end
                    task.wait(0.1)
                end
                local t1 = os.clock()
                while os.clock() - t1 < 0.6 and not isDead(m) do task.wait(0.05) end
                if isDead(m) then return true, "onehit" end
            else
                misses[m.Name] = (misses[m.Name] or 0) + 1
                local L = _G.WSM_Log
                if L and L.dev then
                    pcall(L.dev, string.format("[MeleeKill] %s did not chase (#%d, State=%s) - plain hits",
                        m.Name, misses[m.Name], tostring(m:GetAttribute("State"))))
                end
            end
        end
    end

    -- plain hits at the weapon cooldown
    while not isDead(m) and os.clock() < deadline do
        if stop() then return false, "abort" end
        snap()
        local r = hit()
        if r == "skip" then return false, "skip" end
        task.wait(r == nil and 0.1 or (cooldown + 0.05))
    end
    local dead = isDead(m)
    return dead, dead and "plain" or "timeout"
end

-- Inline check: มี Cultist เกิดใน Characters ไหม (แทน anyCultistSpawned ที่อยู่ใน local scope)
do -- [locals-reduce P3-03] scoped block start
local function checkAnyCultistSpawned()
    local chars = workspace:FindFirstChild("Characters")
    if not chars then return false end
    for _, c in ipairs(chars:GetChildren()) do
        if isStrongholdEnemy(c) and c:FindFirstChildOfClass("Humanoid") then
            return true
        end
    end
    return false
end
_G.checkAnyCultistSpawned = checkAnyCultistSpawned  -- ponytail: expose after definition; module uses _G
end -- [locals-reduce P3-03] scoped block end

local textLabel -- [locals-reduce P3-04] declared here, assigned inside the block below
do -- [locals-reduce P3-04] scoped block start
local fireFrame = retryUntil("find MainFire BillboardGui", function()
    local center = mainFire:FindFirstChild("Center")
    local gui = center and center:FindFirstChild("BillboardGui")
    local frame = gui and gui:FindFirstChild("Frame")
    if frame and frame:FindFirstChild("TextLabel") and frame:FindFirstChild("RealTimer") then
        return frame
    end
    return nil
end, 0.3)

textLabel = fireFrame.TextLabel
local _ = fireFrame.RealTimer
end -- [locals-reduce P3-04] scoped block end

local maxLevel = 7

local function getCurrentLevel()
    local fireText = textLabel.Text

    if fireText:find("FIRE FULLY UPGRADED") or fireText:find("MAP FULLY REVEALED") then
        return maxLevel
    end

    if fireText == "" or fireText:match("^%s*$") then
        return maxLevel
    end

    local levelMatch = string.match(fireText, "level (%d+)")
    return tonumber(levelMatch) or 1
end

-- weak table — Item object ถูก destroy → key หาย → ดึงใหม่ได้
local warpedItems = setmetatable({}, {__mode = "k"})
local collectedChildren = {}

local CRAFTING_BENCH_ITEMS = {
    ["Chair"] = true,
    -- Bolt/Broken Fan/Microwave/Log/Old Radio/Sheet Metal → ดึงเฉพาะตอน Step 3.5 Wood chopping (manual)
}
local function isCandyProtected(name)
    return Config.CandyFarm == true
        and (string.find(name, "Candy", 1, true) or string.find(name, "Present", 1, true)) ~= nil
end
-- ของที่ดึงไปกองไฟ (เฉพาะตอนบิน)
local FIRE_FUEL_ITEMS = {
    ["Fuel Canister"] = true,
    ["Oil Barrel"] = true,
    ["Coal"] = true,
    ["Log"] = true,  -- Log ดึงไปกองไฟ (ไม่ใช่ CraftingBench)
}
-- Pyromaniac (UpgradeClass, not Lv.3 yet): keep Fuel Canister / Oil Barrel for the Flamethrower, do not burn them
do
    if _G.WSM_Pyromaniac and _G.WSM_Pyromaniac.isPyromaniac
        and type(Config.UpgradeClass) == "table" and table.find(Config.UpgradeClass, "Pyromaniac") ~= nil
        and (LocalPlayer:GetAttribute("ClassLevel") or 1) < 3 then
        FIRE_FUEL_ITEMS["Fuel Canister"] = nil
        FIRE_FUEL_ITEMS["Oil Barrel"] = nil
        _G.WSM_PyroKeepFuel = true
    end
end

local function getCraftingTouchZone()
    local bench = workspace:FindFirstChild("Map")
        and workspace.Map:FindFirstChild("Campground")
        and workspace.Map.Campground:FindFirstChild("CraftingBench")
    return bench and bench:FindFirstChild("TouchZone")
end

-- No cap on simultaneous drags (the old limit of 8 was removed): every item found is dragged at once.
local function warpItemToTarget(item, targetPos)
    if warpedItems[item] then return end
    warpedItems[item] = true

    task.spawn(function()
        local useLock = _G.StrongholdWaitWindow == true
        local owner = {name = "Pull", item = item}
        if useLock and not DragLock.acquire(owner, 3) then
            warpedItems[item] = nil
            return
        end
        local ok = pcall(function()
            local StartDrag = ReplicatedStorage.RemoteEvents.RequestStartDraggingItem
            local StopDrag = ReplicatedStorage.RemoteEvents.StopDraggingItem

            StartDrag:FireServer(item)
            task.wait(0.1)

            if item:IsA("Model") then
                item:PivotTo(CFrame.new(targetPos))
            else
                item.CFrame = CFrame.new(targetPos)
            end

            task.wait(0.1)
            StopDrag:FireServer(item)
        end)
        if useLock then
            DragLock.release(owner)
            if not ok then warpedItems[item] = nil end
        end
    end)
end

-- ดึง item ทีละชิ้นไปยังตำแหน่งเป้าหมาย (sequential — รอ Drag เสร็จก่อนตัวถัดไป)
-- Pattern เดียวกับ pullBGHPelt: RequestStartDraggingItem → PivotTo → StopDraggingItem

local function warpItemToFire(item)
    warpItemToTarget(item, firePos + Vector3.new(0, 10, 0))
end

-- Resource goals (moved up from Step 3.5: the auto-pull loop below needs them)
local NEED_WOOD  = 50
local NEED_SCRAP = 26

-- AUTO PULL: scan workspace.Items every 0.5s (0.1s right after a pull) and drag a matching item the moment it
-- shows up, same idea as the auto-pull slots in Item.lua. Same rules as the flight pull: whitelist only
-- (the Slept attribute is NOT checked any more, items are pulled as soon as they appear). A goal that is reached is latched and its items are not pulled any more:
--   fire level 7   -> Fuel Canister / Oil Barrel / Coal / Log stop going to the fire
--   wood >= 50     -> Log / Chair stop going to the crafting bench (Log goes to the bench only once the fire is full)
--   scrap >= 26    -> Scrappable items stop going to the crafting bench
-- The loop ends when all three goals are reached. Names are matched without the _2, _3 suffix (Log_2 = Log).
task.spawn(function()
    local fireDone, woodDone, scrapDone = false, false, false
    while not (fireDone and woodDone and scrapDone) do
        local pulled = 0
        pcall(function()
            local items = workspace:FindFirstChild("Items")
            local map = workspace:FindFirstChild("Map")
            local camp = map and map:FindFirstChild("Campground")
            if not (items and camp) then return end

            if not fireDone and getCurrentLevel() >= maxLevel then fireDone = true end
            if not woodDone and (camp:GetAttribute("TotalWood") or 0) >= NEED_WOOD then woodDone = true end
            if not scrapDone and (camp:GetAttribute("TotalScrap") or 0) >= NEED_SCRAP then scrapDone = true end
            if fireDone and woodDone and scrapDone then return end

            local function toBench(item)
                local tz = getCraftingTouchZone()
                local tzPos = tz and tz:IsA("BasePart") and tz.Position
                    or (tz and tz:IsA("Model") and tz:GetPivot().Position)
                if tzPos then
                    warpItemToTarget(item, tzPos + Vector3.new(0, 2, 0))
                    pulled += 1
                end
            end

            for _, item in ipairs(items:GetChildren()) do
                if not warpedItems[item] then
                    local name = (item.Name:gsub("_%d+$", ""))
                    if name ~= "Sapling" then
                        if CRAFTING_BENCH_ITEMS[name] then
                            if not woodDone then toBench(item) end
                        elseif FIRE_FUEL_ITEMS[name] then
                            if not fireDone then
                                warpItemToFire(item)
                                pulled += 1
                            elseif name == "Log" and not woodDone then
                                toBench(item)
                            end
                        elseif not isCandyProtected(name) and item:GetAttribute("Scrappable")
                            and name ~= "Part" and name ~= "Cabin" and name ~= "Model" and name ~= "woodplanks" then
                            if not scrapDone then toBench(item) end
                        end
                    end
                end
            end
        end)
        task.wait(pulled > 0 and 0.1 or 0.5)
    end
end)

local LOST_CHILD_TOTAL, collectLostChildren, allChildrenCollected, dropAllLostChildren -- [locals-reduce P3-05] declared here, assigned inside the block below
do -- [locals-reduce P3-05] scoped block start
local LOST_CHILD_NAMES = {
    "Lost Child",
    "Lost Child2",
    "Lost Child3",
    "Lost Child4",
}
LOST_CHILD_TOTAL = #LOST_CHILD_NAMES

-- เช็คสถานะเด็กจาก attribute (อ้างอิงจาก decompile ของเกม: KidClueClient/_DinoKidQuestClient/GiveKidItemClient)
-- ยังไม่ช่วย = Lost=true + Interaction="CanBeBagged" / ช่วยแล้ว = Lost=false, Interaction="Befriend"..KidId (+Rescued/Friending)
-- สำคัญ: เด็กที่ช่วยแล้ว "โมเดลไม่หายไปไหน" แค่พลิก attribute - ยิง prompt ใส่ = กด "Ask for Clue" แล้วเกมเด้ง pop-up รัวๆ
local function kidAlreadyRescued(c)
    if c:GetAttribute("Lost") == false then return true end
    local interaction = c:GetAttribute("Interaction")
    if type(interaction) == "string" and string.sub(interaction, 1, 8) == "Befriend" then return true end
    return c:GetAttribute("Rescued") == true or c:GetAttribute("Friending") == true
end

local function kidStillLost(c)
    return c:GetAttribute("Lost") == true and c:GetAttribute("Interaction") == "CanBeBagged"
end

function collectLostChildren()
    local chars = workspace:FindFirstChild("Characters")
    if not chars then return end

    for _, name in ipairs(LOST_CHILD_NAMES) do
        if not collectedChildren[name] then
            local c = chars:FindFirstChild(name)
            if c then
                if kidAlreadyRescued(c) then
                    -- mark ว่าจบแล้ว (ปลอดภัย: ตัวที่ช่วยแล้วไม่มีวันอยู่ใน ItemBag) - ห้ามยิง prompt
                    collectedChildren[name] = true
                elseif kidStillLost(c) then
                    local head = c:FindFirstChild("Head")
                    local attachment = head and head:FindFirstChild("ProximityAttachment")
                    local prompt = attachment and attachment:FindFirstChild("ProximityInteraction")
                    if prompt then
                        -- วาร์ปเราไปหาเด็ก แล้วยิง prompt ซ้ำจนกว่าเด็กจะหาย หรือสถานะเปลี่ยน (ถูกช่วยแล้ว)
                        local attempts = 0
                        while chars:FindFirstChild(name) and kidStillLost(c) and attempts < 10 do
                            -- ดึง hrp ใหม่ทุก iteration กันตาย/เกิดใหม่กลางลูป (part เก่าถูกทำลาย = วาร์ปเงียบ)
                            local hrp = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
                            local root2 = c:FindFirstChild("HumanoidRootPart") or c.PrimaryPart
                            if hrp and root2 then
                                hrp.CFrame = CFrame.new(root2.Position + Vector3.new(0, 2, 0))
                                task.wait(0.1)
                                if prompt.Enabled then
                                    pcall(function()
                                        if typeof(fireproximityprompt) == "function" then
                                            fireproximityprompt(prompt, 0, true)
                                        else
                                            prompt.HoldDuration = 0
                                            prompt:InputHoldBegin()
                                            task.wait(0.05)
                                            prompt:InputHoldEnd()
                                        end
                                    end)
                                end
                            end
                            attempts += 1
                            task.wait(0.2)
                        end
                        if not chars:FindFirstChild(name) then
                            collectedChildren[name] = true
                            local count = 0
                            for _ in pairs(collectedChildren) do count += 1 end
                            Log.dev(string.format("[LostChild] Collected %d/%d (%s)", count, LOST_CHILD_TOTAL, name))
                            updateStatus(string.format("Lost Children: %d/%d", count, LOST_CHILD_TOTAL))
                        end
                    end
                end
                -- attribute ยังไม่ยืนยันทั้งสองทาง (ยังไม่ sync) = ข้ามรอบนี้ ไม่ mark ไม่กด
            end
        end
    end
end

function allChildrenCollected()
    for _, name in ipairs(LOST_CHILD_NAMES) do
        if not collectedChildren[name] then return false end
    end
    return true
end

function dropAllLostChildren(retryDepth)
    retryDepth = retryDepth or 0 -- เพดานความลึกของ retry: เดิมเรียกซ้ำไม่จำกัด (ลิมิต 5 รอบใน for ไม่มีวันทำงานจริง)

    -- Inner function: ปล่อยเด็ก 1 รอบ (เรียกซ้ำได้โดยไม่ recursive ทั้งฟังก์ชัน)
    local function dropOneRound()
        local inv = LocalPlayer:FindFirstChild("Inventory")
        local oldSack = inv and inv:FindFirstChild("Old Sack")
        if not oldSack then
            Log.err("[LostChild] Old Sack not found in inventory, cannot drop children", "skipping this drop round")
            return 0, {}
        end

        -- วาร์ปไปบนกองไฟ 10 studs (มุมเดียว — ตรงบน)
        local targetPos = firePos + Vector3.new(0, 10, 0)
        local warped = false
        -- Warp + check วนจนกว่าใกล้กองไฟ ≤ 20 studs
        for attempt = 1, 10 do
            for _ = 1, 5 do
                pcall(function()
                    humanoidRootPart.CFrame = CFrame.new(targetPos)
                end)
                task.wait(0.3)
                if (humanoidRootPart.Position - targetPos).Magnitude < 10 then
                    warped = true
                    break
                end
            end
            if warped then
                if (humanoidRootPart.Position - firePos).Magnitude <= 20 then
                    break  -- ใกล้พอแล้ว → drop ได้
                end
                warped = false  -- ไกลเกิน 20 → ลองใหม่
            end
            task.wait(1)  -- รอ BodyVelocity settle
        end

        if not warped then
            Log.err(string.format("[LostChild] could not get close to the campfire (distance %.1f)", (humanoidRootPart.Position - firePos).Magnitude), "skipping this drop round")
            return 0, {}
        end

        task.wait(1.5)

        -- equip sack ก่อนปล่อย
        Client.InventoryHandler.RequestEquipItem(oldSack)
        task.wait(0.3)
        inv = LocalPlayer:FindFirstChild("Inventory")
        oldSack = inv and inv:FindFirstChild("Old Sack")
        if not oldSack then
            Log.err("[LostChild] Old Sack disappeared after the equip attempt", "skipping this drop round")
            return 0, {}
        end

        local BagDrop = ReplicatedStorage.RemoteEvents.RequestBagDropItem
        local droppedCount = 0
        local droppedNames = {}
        for name in pairs(collectedChildren) do
            table.insert(droppedNames, name)
        end

        -- ปล่อยเด็กทีละตัวด้วยดีเลย์
        for name in pairs(collectedChildren) do
            local bag = LocalPlayer:FindFirstChild("ItemBag")
            local bagChild = bag and bag:FindFirstChild(name)
            if bagChild then
                pcall(function()
                    BagDrop:FireServer(oldSack, bagChild, false)
                end)
                droppedCount = droppedCount + 1
                task.wait(0.2)
            end
        end

        task.wait(1)

        -- ตรวจสอบว่ากระเป๋าว่างจริงก่อนล้างตาราง
        local bag = LocalPlayer:FindFirstChild("ItemBag")
        local remainingChildren = 0
        if bag then
            for _, child in pairs(bag:GetChildren()) do
                if child:IsA("Model") and table.find(LOST_CHILD_NAMES, child.Name) then
                    remainingChildren = remainingChildren + 1
                end
            end
        end

        if remainingChildren == 0 then
            collectedChildren = {}
        else
            Log.err("[LostChild] " .. tostring(remainingChildren) .. " of " .. tostring(droppedCount) .. " children failed to drop", "checking Lost status and re-dropping")
        end

        return droppedCount, droppedNames
    end

    -- ปล่อยรอบแรก
    local droppedCount, droppedNames = dropOneRound()

    -- เช็คสถานะ Lost หลังปล่อย: รอ 5 วิ ถ้าเด็กตัวไหนยังขึ้น Lost = เกมไม่ยอมรับการปล่อย
    -- ให้ไปเก็บใหม่แล้วปล่อยรอบใหม่ที่กองไฟ (สูงสุด 5 รอบ กันวนไม่รู้จบ)
    if droppedCount > 0 and #droppedNames > 0 then
        for attempt = 1, 5 do
            task.wait(5)

            local charsNow = workspace:FindFirstChild("Characters")
            local stillLost = {}
            if charsNow then
                for _, name in ipairs(droppedNames) do
                    local c = charsNow:FindFirstChild(name)
                    if c and c:GetAttribute("Lost") == true then
                        table.insert(stillLost, name)
                    end
                end
            end

            if #stillLost == 0 then
                if attempt > 1 then
                    Log.dev("[LostChild] All dropped children saved (Lost cleared)")
                end
                break
            end

            Log.err("[LostChild] children still Lost after 5s: " .. table.concat(stillLost, ", "),
                "recollecting and re-dropping (attempt " .. attempt .. "/5)")
            updateStatus("Lost Child still Lost - recollecting...")

            -- เคลียร์รายชื่อที่ยัง Lost ออกจากตาราง เพื่อให้ collectLostChildren เก็บใหม่ได้
            for _, name in ipairs(stillLost) do
                collectedChildren[name] = nil
            end

            -- เช็ค retryDepth ก่อนวนรอบใหม่
            if retryDepth >= 5 then
                Log.err("[LostChild] retry limit (5) reached", "giving up for this round")
                break
            end

            -- เก็บเด็กกลับเข้า Inventory (ไม่ return — ปล่อยอีกรอบใน loop นี้)
            collectLostChildren()

            -- ปล่อยอีกรอบ (อยู่ใน loop เดิม ไม่ recursive)
            local redroppedCount, redroppedNames = dropOneRound()
            if redroppedCount == 0 or #redroppedNames == 0 then
                Log.err("[LostChild] re-drop failed", "trying again next iteration")
                -- ใช้ droppedNames เดิมสำหรับเช็ครอบหน้า
            else
                droppedNames = redroppedNames
            end
        end
    end

    -- re-equip axe หลังปล่อย
    Client.InventoryHandler.RequestEquipItem(bestAxeChop)
end
end -- [locals-reduce P3-05] scoped block end

local platform = Instance.new("Part")
platform.Size = Vector3.new(10, 1, 10)
platform.Anchored = true
platform.CanCollide = true
platform.Transparency = 1
platform.Parent = workspace

-- พื้นกันตก: ค้างนิ่ง 50 studs ใต้กองไฟ กว้างยาวพอครอบทั้งแมพ
-- platform ข้างบนตามตัวแค่ 10x10 ถ้าตัวเร็วกว่ามันก็หลุด = ตกไปใต้โลก
-- มอนที่ตกจาก Stronghold/ที่สูงจะได้ลงบนพื้นนี้ ไม่ตกไปแบบไม่สิ้นสุด
-- 6000 = รัศมี 3000 ที่กลางกองไฟ ครอบวงบินที่ไกลสุด (radius 1500) เหลือ 2 เท่า
-- CanQuery = false: ตั้งใจให้เกม raycast มองไม่เห็น (getFloorInfo/ระบบเล็ง) แต่ตัวละคร/มอนชนได้
-- CanTouch = false: ไม่ต้องยิง Touched ให้มอนเดินตาม
do -- [locals-reduce P3-06] scoped block start
local FALL_FLOOR_SIZE = 6000
local FALL_FLOOR_DROP = 50
local fallFloor = Instance.new("Part")
fallFloor.Name = "FallFloor"
fallFloor.Size = Vector3.new(FALL_FLOOR_SIZE, 1, FALL_FLOOR_SIZE)
fallFloor.Anchored = true
fallFloor.CanCollide = true
fallFloor.CanTouch = false
fallFloor.CanQuery = false
fallFloor.Material = Enum.Material.SmoothPlastic
fallFloor.Transparency = 1
fallFloor.Position = firePos - Vector3.new(0, FALL_FLOOR_DROP, 0)
fallFloor.Parent = workspace
end -- [locals-reduce P3-06] scoped block end

-- (กำแพงป้องกันเดิมถูกแทนด้วย GLOBAL SHIELD แบบ weld ติดตัวด้านบนแล้ว)
local airHeight = 20
local treeIndex = 1

local function flyAndWarpItems()
    updateStatus("Flying & Warping Items...")

    -- ลดงานต่อเฟรม: ลูปนี้ยาว ~2,900 step (radius 20..1000 step 40)
    --   - Items อ่าน 1 ครั้งต่อ radius แทนทุก step เดิมสร้างตารางใหม่ ~1.5M entries/รอบ -> GC กร่อน -> FPS กระตกเป็นจังหวะ
    --     (attribute ยังอ่านสดทุก step เพราะเก็บ instance เดิมในตาราง ของใหม่ที่เกิดระหว่างวงไปตัว sweep ท้ายลูปจับได้)
    --   - collectLostChildren 1 ครั้งต่อ radius: มันวาร์ปเราไปกด prompt หาเด็ก = บินชะงักกลางวง
    --   - getCurrentLevel/allChildrenCollected ทั้งคู่อ่านข้าม boundary (BillboardGui .Text / attribute) เก็บ 0.2s = 5 ครั้ง/วิ แทน 60
    local levelCache, levelCacheAt, kidsDoneCache = 0, 0, false
    local function freshExitCheck()
        if tick() - levelCacheAt >= 0.2 then
            levelCache = getCurrentLevel()
            kidsDoneCache = allChildrenCollected()
            levelCacheAt = tick()
        end
        return levelCache >= maxLevel and kidsDoneCache
    end

    -- Gunslinger (UpgradeClass, not Lv.3 yet): search radius 1500 instead of the default 1000
    local maxSearchRadius = 1000
    if _G.WSM_Gunslinger.isGunslinger
        and type(Config.UpgradeClass) == "table"
        and table.find(Config.UpgradeClass, "Gunslinger") ~= nil
        and (LocalPlayer:GetAttribute("ClassLevel") or 1) < 3 then
        maxSearchRadius = 1500
    end

    for radius = 20, maxSearchRadius, 40 do
        local steps = 50 + math.floor(radius / 40) * 5
        local circumference = 2 * math.pi * radius
        local speed = 1000
        local duration = circumference / speed

        local items = workspace.Items:GetChildren()
        collectLostChildren()

        for i = 0, steps do
            -- ถ้า Level ถึง 7 และเก็บเด็กครบแล้ว → หยุดบิน
            if freshExitCheck() then
                humanoidRootPart.CFrame = CFrame.new(firePos + Vector3.new(5, 3, 0))
                return true
            end
            -- ถ้า Level ถึง 7 แต่เด็กยังไม่ครบ → บินต่อ radius ถัดไป

            local alpha = i / steps
            local angle = alpha * math.pi * 2
            local offsetX = math.cos(angle) * radius
            local offsetZ = math.sin(angle) * radius
            local circlePos = firePos + Vector3.new(offsetX, airHeight, offsetZ)

            humanoidRootPart.CFrame = CFrame.new(circlePos)
            platform.Position = circlePos - Vector3.new(0, 3, 0)

            for _, item in ipairs(items) do
                if not warpedItems[item] and item.Name ~= "Sapling" then
                    local name = item.Name
                    -- Whitelist: ดึงเฉพาะที่อนุญาต (กัน Structure parts จาก Cabin/Model/Part)
                    local isAllowed = not isCandyProtected(name) and (CRAFTING_BENCH_ITEMS[name]
                        or FIRE_FUEL_ITEMS[name]
                        or (item:GetAttribute("Scrappable")
                            and name ~= "Part" and name ~= "Cabin" and name ~= "Model"
                            and name ~= "woodplanks"))
                    -- ไม่เช็ค Slept แล้ว: ของที่อยู่ใน whitelist ดึงได้เลย
                    local canPull = isAllowed
                    if canPull then
                        -- CraftingBench
                        if CRAFTING_BENCH_ITEMS[name] then
                            local tz = getCraftingTouchZone()
                            local tzPos = tz and tz:IsA("BasePart") and tz.Position
                                or (tz and tz:IsA("Model") and tz:GetPivot().Position)
                            if tzPos then
                                warpItemToTarget(item, tzPos + Vector3.new(0, 2, 0))
                            end
                        -- กองไฟ
                        elseif FIRE_FUEL_ITEMS[name] then
                            warpItemToFire(item)
                        -- Scrappable (Scrap) แต่ไม่ใช่ Structure
                        else
                            local tz = getCraftingTouchZone()
                            local tzPos = tz and tz:IsA("BasePart") and tz.Position
                                or (tz and tz:IsA("Model") and tz:GetPivot().Position)
                            if tzPos then
                                warpItemToTarget(item, tzPos + Vector3.new(0, 2, 0))
                            end
                        end
                    end
                end
            end

            task.wait(duration / steps)
        end
    end

    -- (silent — ไม่ print Flight complete เพราะถี่เกินไป)

    -- Warp back to fire after flight
    humanoidRootPart.CFrame = CFrame.new(firePos + Vector3.new(5, 3, 0))
    platform.Position = firePos + Vector3.new(5, 0, 0)
    task.wait(0.1)

    -- ดึงของทุก item ใน workspace.Items (ไม่จำกัดระยะ) — กันเคส item เกิดหลัง fly scan
    for _, item in ipairs(workspace.Items:GetChildren()) do
        if not warpedItems[item] and item.Name ~= "Sapling" then
            local name = item.Name
            -- Whitelist: ดึงเฉพาะที่อนุญาต (กัน Structure parts จาก Cabin/Model/Part)
            local isAllowed = not isCandyProtected(name) and (CRAFTING_BENCH_ITEMS[name]
                or FIRE_FUEL_ITEMS[name]
                or (item:GetAttribute("Scrappable")
                    and name ~= "Part" and name ~= "Cabin" and name ~= "Model"
                    and name ~= "woodplanks"))
            -- ไม่เช็ค Slept แล้ว: ของที่อยู่ใน whitelist ดึงได้เลย
            local canPull = isAllowed
            if canPull then
                -- CraftingBench
                if CRAFTING_BENCH_ITEMS[name] then
                    local tz = getCraftingTouchZone()
                    local tzPos = tz and tz:IsA("BasePart") and tz.Position
                        or (tz and tz:IsA("Model") and tz:GetPivot().Position)
                    if tzPos then
                        warpItemToTarget(item, tzPos + Vector3.new(0, 2, 0))
                    end
                -- กองไฟ
                elseif FIRE_FUEL_ITEMS[name] then
                    warpItemToFire(item)
                -- Scrappable (Scrap) แต่ไม่ใช่ Structure
                else
                    local tz = getCraftingTouchZone()
                    local tzPos = tz and tz:IsA("BasePart") and tz.Position
                        or (tz and tz:IsA("Model") and tz:GetPivot().Position)
                    if tzPos then
                        warpItemToTarget(item, tzPos + Vector3.new(0, 2, 0))
                    end
                end
            end
        end
    end

    -- ถ้าเก็บเด็กไม่ครบ ให้บินวนหาใหม่อีกรอบก่อน drop
    if not allChildrenCollected() then
        Log.dev("[LostChild] Not all found (" .. LOST_CHILD_TOTAL .. " needed) - searching again with extended range...")
        updateStatus("Searching Lost Children (extended)...")
        for radius = 20, 1500, 40 do
            -- ต้องบินครบรอบก่อน ไม่หยุดกลางคัน
            local steps = 60
            local circumference = 2 * math.pi * radius
            local speed = 1000
            local duration = circumference / speed
            collectLostChildren()   -- 1 ครั้งต่อ radius ไม่ใช่ทุก step (มันดึงตัวละครไปหาเด็ก = บินชะงัก)
            for i = 0, steps do
                local angle = (i / steps) * math.pi * 2
                local circlePos = firePos + Vector3.new(math.cos(angle) * radius, airHeight, math.sin(angle) * radius)
                humanoidRootPart.CFrame = CFrame.new(circlePos)
                platform.Position = circlePos - Vector3.new(0, 3, 0)
                task.wait(duration / steps)
            end
            -- เช็คหลังครบรอบเท่านั้น
            if allChildrenCollected() then break end
        end
    end

    dropAllLostChildren()

    -- Timer check ถูกลบออกแล้ว — ทำจนถึง level 7 เท่านั้น
    return true
end

updateStatus("Initial Flight...")
flyAndWarpItems()

----------------------------------------------------------------
-- FLOATING: ลอย 30 studs เหนือต้นไม้ (เหมือน BGH pattern)
-- ใช้ AlignPosition + AlignOrientation แทนการ CFrame.warp
-- ลอยค้างตลอดการตัดต้นไม้ Step 3 + 3.5
----------------------------------------------------------------
local floatAP = nil
local floatAO = nil
local followThread = nil
-- C3: pin state on top of the floating objects. nil = no pin. {owner, pos, cf, created}. Set by pinCharacter only.
local pinState = nil

local function ensureFloating(targetPos)
    local char = LocalPlayer.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    if not (char and hrp) then return end

    if not hrp:FindFirstChild("FloatAttachment") then
        local att = Instance.new("Attachment")
        att.Name = "FloatAttachment"
        att.Parent = hrp
    end

    if not hrp:FindFirstChild("FloatAlignPosition") then
        floatAP = Instance.new("AlignPosition")
        floatAP.Name = "FloatAlignPosition"
        floatAP.Mode = Enum.PositionAlignmentMode.OneAttachment
        floatAP.Attachment0 = hrp.FloatAttachment
        floatAP.MaxForce = 5000
        floatAP.Responsiveness = 50
        floatAP.Position = targetPos or hrp.Position
        floatAP.Parent = hrp
    elseif targetPos then
        floatAP.Position = targetPos
    end

    if not hrp:FindFirstChild("FloatAlignOrientation") then
        floatAO = Instance.new("AlignOrientation")
        floatAO.Name = "FloatAlignOrientation"
        floatAO.Mode = Enum.OrientationAlignmentMode.OneAttachment
        floatAO.Attachment0 = hrp.FloatAttachment
        floatAO.MaxTorque = 5000
        floatAO.Responsiveness = 50
        floatAO.CFrame = hrp.CFrame
        floatAO.Parent = hrp
    end

    if not followThread then
        followThread = task.spawn(function()
            while floatAP and floatAP.Parent do
                local c = LocalPlayer.Character
                local h = c and c:FindFirstChild("HumanoidRootPart")
                local hum = c and c:FindFirstChildOfClass("Humanoid")
                if not h or not hum or hum.Health <= 0 then
                    break
                end
                if not pinState then floatAP.Position = h.Position end  -- C3: a pin keeps its own target
                task.wait(0.1)
            end
            followThread = nil
        end)
    end
end
_G.ensureFloating = ensureFloating  -- ponytail: expose after definition

-- C3a: puts back the hold properties that applyPinHold changed, then clears the record.
local function restorePinHold(st)
    if not (st and st.prev) then return end
    for i = #st.prev, 1, -1 do
        local e = st.prev[i]
        pcall(function() e[1][e[2]] = e[3] end)
    end
    st.prev = nil
end

local function disableFloating()
    restorePinHold(pinState)  -- C3a: exact prior values come back before the objects are destroyed
    pinState = nil  -- C3: death, removal and tree-flight cleanup also drop any pin
    if followThread then
        pcall(function() task.cancel(followThread) end)
        followThread = nil
    end
    pcall(function() if floatAP then floatAP:Destroy() end end)
    pcall(function() if floatAO then floatAO:Destroy() end end)
    floatAP = nil
    floatAO = nil
end

-- C3a: saves the prior values, then makes the existing constraints hold firmly.
-- RigidityEnabled is used when the setup supports it; otherwise the force/torque limit is raised to math.huge.
-- Nothing here touches Anchored.
local function applyPinHold(st)
    st.prev = {}
    local function setKeep(obj, key, value)
        local readOk, old = pcall(function() return obj[key] end)
        if readOk and old ~= nil then table.insert(st.prev, {obj, key, old}) end
        return (pcall(function() obj[key] = value end))
    end
    local ap, ao = floatAP, floatAO
    if ap and not setKeep(ap, "RigidityEnabled", true) then setKeep(ap, "MaxForce", math.huge) end
    if ao and not setKeep(ao, "RigidityEnabled", true) then setKeep(ao, "MaxTorque", math.huge) end
end

-- C3: pin mode built on the floating objects. Holds the character at cf (position and orientation).
-- owner is "Candy" or "Coin". A pin is refused while tree flight (or other floating) is active, so tree flight is not touched.
-- Calling pinCharacter again with the same owner moves the pin to the new cf.
local function pinCharacter(cf, owner)
    if not cf or not owner then return false end
    local st = pinState
    if st then
        if st.owner ~= owner then return false end
    else
        if floatAP and floatAP.Parent then
            Log.dev("[Candy] pin skipped: floating busy")
            return false
        end
        st = {owner = owner, created = true}
    end
    ensureFloating(cf.Position)
    if not (floatAP and floatAP.Parent) then return false end
    if not st.prev then applyPinHold(st) end  -- C3a: first pin saves prior values
    st.pos, st.cf = cf.Position, cf
    pinState = st  -- set in the same synchronous block as ensureFloating, so the follow thread never sees a gap
    floatAP.Position = cf.Position
    if floatAO then floatAO.CFrame = cf end
    return true
end

-- C3: unpins only when owner matches. Restores the hold properties first (C3a), then removes the
-- floating objects if the pin created them.
local function unpinCharacter(owner)
    local st = pinState
    if not st or st.owner ~= owner then return false end
    pinState = nil
    restorePinHold(st)
    if st.created then disableFloating() end
    return true
end

-- Stop physics constraints before character teardown can invalidate their attachments.
local function bindFloatingDeathCleanup(char)
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if hum then
        hum.Died:Connect(disableFloating)
    end
end

if LocalPlayer.Character then
    bindFloatingDeathCleanup(LocalPlayer.Character)
end
LocalPlayer.CharacterAdded:Connect(bindFloatingDeathCleanup)
LocalPlayer.CharacterRemoving:Connect(disableFloating)

local currentLevel = getCurrentLevel()
task.wait(0.3)
Log.dev(string.format("📊 Current Level: %d — flying to gather more items", currentLevel))
updateStatus("Upgrading Fire...")

local levelChanged = false
task.spawn(function()
    while currentLevel < maxLevel do
        task.wait(0.1)
        local newLevel = getCurrentLevel()
        if newLevel ~= currentLevel then
            currentLevel = newLevel
            levelChanged = true

            if currentLevel >= maxLevel then
                Log.dev("🎉 Max level reached!")
                updateStatus("🎉 Fire Complete!")
            else
                Log.dev(string.format("🎉 Level changed to %d!", currentLevel))
                updateStatus("Upgrading Fire...")
                humanoidRootPart.CFrame = CFrame.new(firePos + Vector3.new(5, 3, 0))
                platform.Position = firePos + Vector3.new(5, 0, 0)
            end

            if currentLevel >= maxLevel then
                break
            end
        end

        -- Timer check ถูกลบออก — ทำจนถึง level 7 เท่านั้น
    end

    -- Timer check ถูกลบออก

end)

local treesSinceFlight = 0

while currentLevel < maxLevel do
    currentLevel = getCurrentLevel()
    if currentLevel >= maxLevel then
        Log.dev("✅ Max level reached")
        updateStatus("✅ Fire Complete!")
        humanoidRootPart.CFrame = CFrame.new(firePos + Vector3.new(5, 3, 0))
        break
    end

    task.wait(0.2)

    if levelChanged then
        levelChanged = false
        treesSinceFlight = 0

        currentLevel = getCurrentLevel()
        if currentLevel >= maxLevel then
            Log.dev("✅ Max level reached")
            updateStatus("✅ Fire Complete!")
            humanoidRootPart.CFrame = CFrame.new(firePos + Vector3.new(5, 3, 0))
            break
        end

        Log.dev(string.format("🎉 Level increased to %d!", currentLevel))
        updateStatus("Upgrading Fire...")

        flyAndWarpItems()

        if getCurrentLevel() >= maxLevel then
            Log.dev("✅ Max level reached")
            updateStatus("✅ Fire Complete!")
            humanoidRootPart.CFrame = CFrame.new(firePos + Vector3.new(5, 3, 0))
            break
        end
    else
        updateStatus("Cutting Trees...")

        if treeIndex > #trees then
            Log.dev("⚠️ No more trees, flying...")
            updateStatus("Finding Trees...")
            flyAndWarpItems()

            if getCurrentLevel() >= maxLevel then
                Log.dev("✅ Max level reached")
                updateStatus("✅ Fire Complete!")
                humanoidRootPart.CFrame = CFrame.new(firePos + Vector3.new(5, 3, 0))
                break
            end
        else
            if getCurrentLevel() >= maxLevel then
                Log.dev("✅ Max level reached")
                updateStatus("✅ Fire Complete!")
                humanoidRootPart.CFrame = CFrame.new(firePos + Vector3.new(5, 3, 0))
                break
            end

            -- ตัดต้นไม้หลายต้น: for loop วนจนกว่า level 7 หรือต้นหมด
            for treeIndex = treeIndex, #trees do
                if getCurrentLevel() >= maxLevel then break end

                local tree = trees[treeIndex]
                if not (tree and tree.Parent) then continue end

                -- เช็คว่า tree ยังอยู่ที่ parent เดิม (workspace.Map.Foliage) มั้ย
                -- ถ้า tree เคยอยู่ใน Foliage แต่ตอนนี้ย้ายไปที่อื่น (เช่น fallen log / debris)
                -- = ถูกโค่นแล้ว ข้ามไปต้นถัดไปได้เลย
                if tree:IsDescendantOf(workspace.Map.Foliage) == false then
                    continue
                end
                local treePos = tree:IsA("Model") and tree:GetPivot().Position or tree.Position

                -- ลอย 30 studs เหนือต้นไม้ (เหมือน BGH pattern - ไม่ตกพื้น)
                local cutPos = treePos + Vector3.new(0, 30, 0)
                if not floatAP or not floatAP.Parent then
                    humanoidRootPart.CFrame = CFrame.new(cutPos)
                    task.wait(0.2)
                    ensureFloating(cutPos)
                else
                    floatAP.Position = cutPos
                    humanoidRootPart.CFrame = CFrame.new(cutPos)
                end
                platform.Position = cutPos - Vector3.new(0, 33, 0)  -- platform ห้อยต่ำกว่า player 30+3
                task.wait(0.1)

                -- ตีต้นไม้จนกว่า Parent ของต้นไม้จะเปลี่ยน
                local treeParent = tree.Parent
                local hitCount = 0
                local failStreak = 0
                while tree.Parent == treeParent do
                    if getCurrentLevel() >= maxLevel then break end

                    -- อัพเดท axe ทุกครั้งก่อนตี
                    local char = LocalPlayer.Character
                    local th = char and char:FindFirstChild("ToolHandle")
                    local currentAxe = th and th:FindFirstChild("OriginalItem") and th.OriginalItem.Value

                    if not currentAxe then
                        Log.err("[Chop] axe lost while chopping", "re-equipping the axe")
                        Client.InventoryHandler.RequestEquipItem(bestAxeChop)
                        task.wait(0.3)
                        char = LocalPlayer.Character
                        th = char and char:FindFirstChild("ToolHandle")
                        currentAxe = th and th:FindFirstChild("OriginalItem") and th.OriginalItem.Value
                        if not currentAxe then break end
                    end

                    humanoidRootPart = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
                    if not humanoidRootPart then break end

                    -- WASD-style random walk รอบ ๆ ต้นไม้ (floatAP ล็อคไม่ให้ตก)
                    local treePos2 = tree:IsA("Model") and tree:GetPivot().Position or tree.Position
                    local dir = math.random(1, 4)  -- 1=W, 2=A, 3=S, 4=D
                    local offset
                    if dir == 1 then offset = Vector3.new(-3, 0, 0)  -- W
                    elseif dir == 2 then offset = Vector3.new(0, 0, -3)  -- A
                    elseif dir == 3 then offset = Vector3.new(3, 0, 0)   -- S
                    else offset = Vector3.new(0, 0, 3)                    -- D
                    end
                    local walkPos = treePos2 + Vector3.new(0, 30, 0) + offset
                    if floatAP and floatAP.Parent then
                        floatAP.Position = walkPos
                    end
                    humanoidRootPart.CFrame = CFrame.new(walkPos)

                    local success, err = pcall(function()
                        Event:InvokeServer(tree, currentAxe, ownerId, humanoidRootPart.CFrame, false)
                    end)

                    if success then
                        failStreak = 0
                    else
                        failStreak = failStreak + 1
                        if hitCount == 0 then
                            Log.err("[Chop] first tree hit failed: " .. tostring(err), "retrying the hit")
                        end
                        if failStreak >= 5 then
                            Log.err("[Chop] tree is not taking damage after 5 consecutive failed hits", "skipping this tree")
                            break
                        end
                    end

                    task.wait(0.1)
                    hitCount = hitCount + 1
                end

                if tree.Parent and hitCount >= 500 then
                    Log.err("[Chop] hit cap (500) reached on one tree", "skipping this tree")
                end

                -- รอให้ Log โผล่จริงก่อนแล้วค่อยดึง
                -- เซิร์ฟเวอร์ spawn Log หลังต้นตาย ไม่ได้ทันทีที่ InvokeServer คืน
                -- เดิมดึงทันทีหลัง wait(0.1) รอบเดียว = ของที่ช้ากว่านั้นถูกมองข้าม
                task.wait(0.5)

                -- ดึง Log ไปกองไฟ
                -- ต้องอยู่ก่อนเช็ค fire เต็ม: เดิม break ที่ 3116 ออกจาก for ไปก่อนถึงบรรทัดนี้
                -- = ต้นที่ทำให้ fire เต็มพอดีไม่เคยถูกดึงเลย ไม้ค้างที่ต้นทุก level (7 ครั้ง/รอบ)
                for _, item in ipairs(workspace.Items:GetChildren()) do
                    if item.Name == "Log" and item.Parent == workspace.Items and not warpedItems[item] then
                        warpItemToFire(item)
                    elseif (item:GetAttribute("BurnFuel") or 0) > 0 and item.Parent == workspace.Items and not warpedItems[item]
                        and not (_G.WSM_PyroKeepFuel and (item.Name:find("^Fuel Canister") or item.Name:find("^Oil Barrel"))) then
                        warpItemToFire(item)
                    end
                end

                treesSinceFlight = treesSinceFlight + 1

                if getCurrentLevel() >= maxLevel then
                    break
                end

                -- ตัดครบ 3 ต้น → fly + ออก for loop
                if treesSinceFlight >= 3 then
                    break
                end

                task.wait(0.1)
            end
        end
    end
end

disableFloating()  -- cleanup floating หลังตัดต้นไม้เสร็จ

Log.dev("🎉 Fire reached max level!")
updateStatus("✅ Fire Complete!")

-- ปล่อยเด็กทั้งหมดก่อนไป Stronghold (กรณีบินรอบสุดท้ายไม่ได้ drop)
dropAllLostChildren()

-- ============================================
-- STEP 3.5: Check Wood/Scrap, craft bench upgrade + beds
-- ============================================

Log.dev("\n[Step 3.5] Checking resources for crafting...")

local CraftEvent = ReplicatedStorage.RemoteEvents.CraftItem
local getTotalScrap, getTotalWood -- [locals-reduce P3-07] declared here, assigned inside the block below
do -- [locals-reduce P3-07] scoped block start
local campground = workspace.Map.Campground

function getTotalScrap() return campground:GetAttribute("TotalScrap") or 0 end
function getTotalWood()  return campground:GetAttribute("TotalWood")  or 0 end
end -- [locals-reduce P3-07] scoped block end

-- หา Wood ที่ขาด: ตัดต้นไม้แล้วดึงไม้ไปโต๊ะคราฟ
if getTotalWood() < NEED_WOOD then
    Log.dev("[Step 3.5] Wood insufficient - chopping trees...")
    updateStatus("Chopping trees for Wood...")
    Client.InventoryHandler.RequestEquipItem(bestAxeChop)
    task.wait(0.3)
    local craftTZ = getCraftingTouchZone()
    local craftPos = craftTZ and (craftTZ:IsA("BasePart") and craftTZ.Position or craftTZ:GetPivot().Position)
    local tIdx = 1
    while getTotalWood() < NEED_WOOD do
        local tree = trees[tIdx]
        if not tree or not tree.Parent or not tree:IsDescendantOf(workspace.Map.Foliage) then
            tIdx += 1
            -- ต้นหมด (ตาย/Play Again แล้วแมพ rebuild) = break ทันที
            -- ไม่งั้นลูปนี้วนไม่รู้จบแบบไม่ yield → thread หลักค้าง → เกมฟรีจต้อง End Task
            if tIdx > #trees then break end
            continue
        end
        local treePos = tree:IsA("Model") and tree:GetPivot().Position or tree.Position

        local hrp = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
        if not hrp then
            Log.err("[Step 3.5] HumanoidRootPart not found", "waiting 1s and retrying")
            task.wait(1)
            continue
        end

        Client.InventoryHandler.RequestEquipItem(bestAxeChop)
        task.wait(0.3)

        -- ลอย 30 studs เหนือต้นไม้ (เหมือน BGH pattern - ไม่ตกพื้น)
        local cutPos = treePos + Vector3.new(0, 30, 0)
        if not floatAP or not floatAP.Parent then
            hrp.CFrame = CFrame.new(cutPos)
            task.wait(0.2)
            ensureFloating(cutPos)
        else
            floatAP.Position = cutPos
            hrp.CFrame = CFrame.new(cutPos)
        end
        platform.Position = cutPos - Vector3.new(0, 33, 0)

        task.wait(0.1)

        local treeDestroyed = false
        local treeParent = tree.Parent
        while tree.Parent == treeParent do
            local char = LocalPlayer.Character
            local th = char and char:FindFirstChild("ToolHandle")
            local currentAxe = th and th:FindFirstChild("OriginalItem") and th.OriginalItem.Value
            if not currentAxe then
                Log.dev("[Step 3.5] Axe lost - re-equipping...")
                Client.InventoryHandler.RequestEquipItem(bestAxeChop)
                task.wait(0.3)
                char = LocalPlayer.Character
                th = char and char:FindFirstChild("ToolHandle")
                currentAxe = th and th:FindFirstChild("OriginalItem") and th.OriginalItem.Value
                if not currentAxe then break end
            end

            hrp = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
            if not hrp then break end

            -- WASD-style random walk รอบ ๆ ต้นไม้ (floatAP ล็อคไม่ให้ตก)
            local treePos3 = tree:IsA("Model") and tree:GetPivot().Position or tree.Position
            local dir3 = math.random(1, 4)  -- 1=W, 2=A, 3=S, 4=D
            local offset3
            if dir3 == 1 then offset3 = Vector3.new(-3, 0, 0)
            elseif dir3 == 2 then offset3 = Vector3.new(0, 0, -3)
            elseif dir3 == 3 then offset3 = Vector3.new(3, 0, 0)
            else offset3 = Vector3.new(0, 0, 3)
            end
            local walkPos3 = treePos3 + Vector3.new(0, 30, 0) + offset3
            if floatAP and floatAP.Parent then
                floatAP.Position = walkPos3
            end
            hrp.CFrame = CFrame.new(walkPos3)

            local success = pcall(function()
                Event:InvokeServer(tree, currentAxe, ownerId, hrp.CFrame, false)
            end)

            if not success then
                Log.err("[Step 3.5] tree hit failed (tree may be invalid)", "continuing with the next hit")
            end

            pcall(updateStatus, string.format("Chopping Wood: %d/%d", getTotalWood(), NEED_WOOD))
            task.wait(0.2)

            if not tree.Parent then
                treeDestroyed = true
                break
            end
        end

        hrp = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
        -- ดึงของจาก workspace.Items ทันที (async ไม่ block — ไปต้นต่อไปได้เลย)
        -- Wood chopping (Step 3.5): Log → CraftingBench (เพิ่ม TotalWood), Chair → CraftingBench
        for _, item in ipairs(workspace.Items:GetChildren()) do
            if item.Name == "Log" and item.Parent == workspace.Items and craftPos and not warpedItems[item] then
                warpItemToTarget(item, craftPos + Vector3.new(0, 2, 0))  -- Log → CraftingBench
            elseif item.Name == "Chair" and craftPos and not warpedItems[item] then
                warpItemToTarget(item, craftPos + Vector3.new(0, 2, 0))
            end
        end
        updateStatus(string.format("Chopping Wood: %d/%d", getTotalWood(), NEED_WOOD))
        -- ถ้า Wood ถึง NEED_WOOD แล้ว → ออก loop ทันที
        if getTotalWood() >= NEED_WOOD then
            break
        end
        tIdx += 1
        if tIdx > #trees then break end
    end
    disableFloating()
    Client.InventoryHandler.RequestEquipItem(bestAxeChop)
    task.wait(0.3)

    -- วาร์ปกลับไปยืนที่กองไฟ (จุดยืนมาตรฐานข้างกองไฟ) หลังตัดไม้เสร็จ
    local backHrp = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    if backHrp then
        backHrp.CFrame = CFrame.new(firePos + Vector3.new(5, 3, 0))
        platform.Position = firePos + Vector3.new(5, 0, 0)
    end
end

-- หา Scrap ที่ขาด: บินวนหา items แล้วดึงไปโต๊ะคราฟ
if getTotalScrap() < NEED_SCRAP then
    Log.dev("[Step 3.5] Scrap insufficient - searching items...")
    updateStatus("Searching Scrap items...")
    local craftTZ2 = getCraftingTouchZone()
    local craftPos2 = craftTZ2 and (craftTZ2:IsA("BasePart") and craftTZ2.Position or craftTZ2:GetPivot().Position)
    for radius = 20, 200, 40 do
        if getTotalScrap() >= NEED_SCRAP then break end
        local steps = 20
        for i = 0, steps do
            if getTotalScrap() >= NEED_SCRAP then break end
            local angle = (i / steps) * math.pi * 2
            local pos = firePos + Vector3.new(math.cos(angle)*radius, airHeight, math.sin(angle)*radius)
            humanoidRootPart.CFrame = CFrame.new(pos)
            if craftPos2 then
                for _, item in ipairs(workspace.Items:GetChildren()) do
                    if not warpedItems[item] and item:GetAttribute("Scrappable") then
                        -- Blacklist: skip Structure parts (พื้น/กำแพง/โครงสร้าง/โมเดลที่ server recycle)
                        local name = item.Name
                        local isStructure = name == "Part" or name == "woodplanks"
                            or name:find("Floor") or name:find("Framework") or name:find("Wedge")
                            or name:find("[Ww]all") or name:find("[Pp]lank")
                            or name == "Cabin" or name == "Model" or name == "Shelter"
                            or name:find("Note") or name:find("Desk") or name:find("Hardhat")
                            or name:find("Door") or name:find("Window") or name:find("Table")
                            or name:find("Roof") or name:find("Cabinet") or name:find("Box")
                        -- เคยเช็ค item.Material == WoodPlanks ตรงนี้ แต่ FlatFPS เขียน Material ทับทุก part
                        -- (CFG.plastic) -> เปลี่ยนมาเช็คชื่อแทน ผลเดิมคือพื้น/ผนังที่ชื่อมีคำว่า Wall/Plank/Floor
                        if isStructure then
                            -- skip
                        else
                            warpItemToTarget(item, craftPos2 + Vector3.new(0, 2, 0))
                        end
                    end
                end
            end
            -- เก็บ Scrappable ไว้เฉพาะ Scrap search (Step 3.5) — CraftingBench filter ใช้ exact name แล้ว
            task.wait(0.1)
        end
    end

    -- วาร์ปกลับไปยืนที่กองไฟหลังค้นหา Scrap เสร็จ (จุดยืนมาตรฐานเหมือนตอนตัดไม้)
    local backHrp = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    if backHrp then
        backHrp.CFrame = CFrame.new(firePos + Vector3.new(5, 3, 0))
        platform.Position = firePos + Vector3.new(5, 0, 0)
    end
end

-- รอจนครบ
local waitCraft = 0
while (getTotalWood() < NEED_WOOD or getTotalScrap() < NEED_SCRAP) and waitCraft < 30 do
    updateStatus(string.format("Waiting resources... Wood:%d/%d Scrap:%d/%d",
        getTotalWood(), NEED_WOOD, getTotalScrap(), NEED_SCRAP))
    task.wait(1)
    waitCraft += 1
end
Log.dev(string.format("[Step 3.5] Resources ready: Wood=%d Scrap=%d", getTotalWood(), getTotalScrap()))

-- อัพโต๊ะคราฟ 2 และ 3
updateStatus("Upgrading Crafting Bench 2...")
pcall(function() CraftEvent:InvokeServer("Crafting Bench 2") end)
task.wait(0.5)
updateStatus("Upgrading Crafting Bench 3...")
pcall(function() CraftEvent:InvokeServer("Crafting Bench 3") end)
task.wait(0.5)

-- วางเตียง: หา blueprint nil แล้ว InvokeServer RequestPlaceStructure
do -- [locals-reduce P3-08] scoped block start
local PlaceEvent = ReplicatedStorage.RemoteEvents.RequestPlaceStructure
local alecCircle = workspace.Map.Campground:FindFirstChild("alecCircle")

local function getCirclePositions()
    return {
        Vector3.new(-20, 4, 10),
        Vector3.new(-20, 4, 5),
        Vector3.new(-20, 4, 0),
    }
end

local function findBlueprint(name)
    local inv = LocalPlayer:FindFirstChild("Inventory")
    local bpInv = inv and inv:FindFirstChild(name .. " Blueprint")
    if bpInv then return bpInv end
    if typeof(getnilinstances) ~= "function" then return nil end
    for _, obj in ipairs(getnilinstances()) do
        if obj.Name == name .. " Blueprint" then return obj end
    end
end

local BED_ITEMS = {"Old Bed", "Regular Bed", "Good Bed"}
local usedPositions = {}

for _, bedName in ipairs(BED_ITEMS) do
    updateStatus("Crafting " .. bedName .. "...")
    pcall(function() CraftEvent:InvokeServer(bedName) end)
    task.wait(0.5)

    local bp = nil
    local waited = 0
    while not bp and waited < 5 do
        bp = findBlueprint(bedName)
        task.wait(0.2)
        waited += 0.2
    end

    if bp then
        local placed = false
        local attempts = 0
        -- เพดาน 10 ครั้ง: เดิม while not placed ไม่มีเพดาน = วางไม่สำเร็จถาวรแล้วสคริปต์ค้างที่ Step 3.5 ตลอด
        while not placed and attempts < 10 do
            attempts += 1
            -- re-equip ทุกรอบเผื่อหลุด
            Client.InventoryHandler.RequestEquipItem(bp)
            task.wait(0.3)

            -- เช็คว่า BP หายจาก Inventory = วางสำเร็จแล้ว
            local inv2 = LocalPlayer:FindFirstChild("Inventory")
            if not (inv2 and inv2:FindFirstChild(bedName .. " Blueprint")) then
                placed = true
                Log.dev("[Step 3.5] Placed " .. bedName .. " (BP gone)")
                break
            end

            local positions = getCirclePositions()
            for _, pos in ipairs(positions) do
                local alreadyUsed = false
                for _, used in ipairs(usedPositions) do
                    if (pos - used).Magnitude < 3 then alreadyUsed = true break end
                end
                if not alreadyUsed then
                    -- ไม่ต้องวาร์ปตัวเองไปหน้ากองไฟก่อนวางแล้ว - PlaceEvent ส่งพิกัด CFrame ไปเอง
                    pcall(function()
                        local center = alecCircle and select(1, alecCircle:GetBoundingBox()).Position or pos
                        -- ถ้า center อยู่ตรง pos (ระยะแบนระนาบ ~ 0) CFrame.lookAt จะได้ NaN = เซิร์ฟปัดทุกครั้ง วางไม่เคยสำเร็จ
                        local placeCF
                        if (center.X - pos.X) ^ 2 + (center.Z - pos.Z) ^ 2 < 0.05 ^ 2 then
                            placeCF = CFrame.new(pos)
                        else
                            placeCF = CFrame.lookAt(pos, Vector3.new(center.X, pos.Y, center.Z))
                        end
                        PlaceEvent:InvokeServer(bp, {
                            Valid = true,
                            CFrame = placeCF,
                            Position = pos,
                        }, placeCF, nil)
                    end)
                    task.wait(0.3)
                    -- เช็ค BP หายไหม
                    inv2 = LocalPlayer:FindFirstChild("Inventory")
                    if not (inv2 and inv2:FindFirstChild(bedName .. " Blueprint")) then
                        table.insert(usedPositions, pos)
                        placed = true
                        Log.dev("[Step 3.5] Placed " .. bedName .. " (BP gone)")
                        break
                    end
                end
            end

            if not placed then
                Log.dev(string.format("[Step 3.5] Attempt %d failed for %s - retrying...", attempts, bedName))
                task.wait(0.2)
            end
        end

        if not placed then
            Log.err("[Step 3.5] could not place " .. bedName .. " after " .. attempts .. " attempts", "skipping it")
        end
    else
        Log.err("[Step 3.5] blueprint not found for " .. bedName, "skipping it")
    end
    task.wait(0.3)
end
end -- [locals-reduce P3-08] scoped block end

Log.dev("[Step 3.5] Crafting complete!")
updateStatus("Crafting done!")

-- platform ต้องอยู่ต่อ เพราะ STEP 3.6/4/5/6 ยังบินและต้องมีแท่นรองใต้เท้า

-- ============================================
-- Shared: Stronghold helpers
-- ============================================

local getStrongholdFunctional, getFloorInfo, strongholdFloorPos, warpToStrongholdFloor, getStrongholdTimeRemaining -- [locals-reduce P3-12] declared here, assigned inside the block below
do -- [locals-reduce P3-12] scoped block start
local function getStrongholdRoot()
    local map = workspace:FindFirstChild("Map")
    local landmarks = map and map:FindFirstChild("Landmarks")
    return landmarks and landmarks:FindFirstChild("Stronghold")
end

local function getStrongholdBuilding()
    local sh = getStrongholdRoot()
    return sh and sh:FindFirstChild("Building")
end

function getStrongholdFunctional()
    local sh = getStrongholdRoot()
    return sh and sh:FindFirstChild("Functional")
end

-- คืน center + size ของ Floor (ใช้ GetBoundingBox เพราะ pivot อาจไม่อยู่กลางจริง)
function getFloorInfo()
    local building = getStrongholdBuilding()
    if not building then return nil end

    local floor = building:FindFirstChild("Floor") or building:FindFirstChild("Floor", true)
    if not floor then return nil end

    if floor:IsA("Model") then
        local cf, size = floor:GetBoundingBox()
        return cf.Position, size
    elseif floor:IsA("BasePart") then
        return floor.Position, floor.Size
    end
    return nil
end

-- บินวนหา Stronghold ถ้ายังไม่ stream เข้ามา
local function flySearchStronghold()
    local searchRadius = 800
    local searchSteps = 100
    local searchDuration = (2 * math.pi * searchRadius) / 1000

    for i = 0, searchSteps do
        local angle = (i / searchSteps) * math.pi * 2
        local searchPos = firePos + Vector3.new(
            math.cos(angle) * searchRadius,
            airHeight,
            math.sin(angle) * searchRadius
        )
        humanoidRootPart.CFrame = CFrame.new(searchPos)
        platform.Position = searchPos - Vector3.new(0, 3, 0)

        if getStrongholdBuilding() then return true end
        task.wait(searchDuration / searchSteps)
    end
    return getStrongholdBuilding() ~= nil
end

strongholdFloorPos = nil

function warpToStrongholdFloor(holdSeconds)
    local center, size = getFloorInfo()

    if not center then
        local building = getStrongholdBuilding()
        if not building then
            Log.err("[Stronghold] Building not found", "skipping the warp to the floor")
            return false
        end
        Log.err("[Stronghold] floor not found", "warping to the Building pivot instead")
        for _, child in ipairs(building:GetChildren()) do
            Log.dev("   -", child.Name, "(" .. child.ClassName .. ")")
        end
        center, size = building:GetPivot().Position, Vector3.new(0, 0, 0)
    end

    local target = center + Vector3.new(0, size.Y / 2 + 5, 0)
    strongholdFloorPos = target

    if platform and platform.Parent then
        platform.Size = Vector3.new(16, 1, 16)
        platform.Position = target - Vector3.new(0, 4, 0)
    end

    local reps = math.max(1, math.floor((holdSeconds or 1) / 0.1))
    for _ = 1, reps do
        humanoidRootPart.CFrame = CFrame.new(target)
        task.wait(0.1)
    end

    Log.dev(string.format("✅ Warped to Stronghold Floor: %.1f, %.1f, %.1f", target.X, target.Y, target.Z))
    return true
end

function getStrongholdTimeRemaining()
    for _, sh in ipairs(CollectionService:GetTagged("Stronghold")) do
        if sh.Name ~= "AlienMothership" then
            local f = sh:FindFirstChild("Functional")
            if f and f:GetAttribute("OpenTime") then
                return f:GetAttribute("OpenTime") - workspace:GetServerTimeNow()
            end
        end
    end
    return nil
end

-- ============================================
-- STEP 3.6: Warp to Stronghold Floor ทันที (ไม่ต้องรอ Stronghold เปิด)
-- ============================================

Log.dev("\n[Step 3.6] Warping to Stronghold Floor...")
updateStatus("Warping to Stronghold Floor...")

-- เข้า Stronghold แล้ว = สลับโล่เป็นโหมดโปร่ง (ไม่ชนมอน/พื้น) กันโล่ติดพื้นห้อง/ขวาง TriggerZone
setShieldSolid(false)

retryUntil("find Stronghold Building", function()
    if getStrongholdBuilding() then return true end
    updateStatus("Flying to Find Stronghold...")
    flySearchStronghold()
    return getStrongholdBuilding()
end, 1)

retryUntil("warp to Stronghold Floor", function()
    return warpToStrongholdFloor(2)
end, 1)

-- Gunslinger (UpgradeClass, not Lv.3 yet): open every chest in the map and collect all ammo before hunting starts.
-- Module_Gunslinger.prepare() does not move the character; a failure is logged and the boot continues.
if _G.WSM_Gunslinger.isGunslinger
    and type(Config.UpgradeClass) == "table"
    and table.find(Config.UpgradeClass, "Gunslinger") ~= nil
    and (LocalPlayer:GetAttribute("ClassLevel") or 1) < 3
    and not _G.WSM_Gunslinger.isAllQuestDone() then
    local okPrepare, errPrepare = pcall(_G.WSM_Gunslinger.prepare)
    if not okPrepare then
        Log.err("[Gunslinger] prepare failed: " .. tostring(errPrepare), "continuing without it")
    end
end
end -- [locals-reduce P3-12] scoped block end

----------------------------------------------------------------
-- STEP 3.6b: Equip Laser Cannon + ยิงแทนตี
-- ทำเฉพาะเมื่อ equipped class ตรงกับ Config.UpgradeClass[1]
-- (ตอนนี้ Cyborg ใช้ Laser Cannon, ฆ่า Stronghold enemy ด้วยกระสุน Energy)
-- ตรวจ Energy เต็ม 100 ก่อนยิง, ยิงหลายตัวพร้อมกัน (multi-target ใน 1 นัด)
-- ถ้าไม่มี class ตาม UpgradeClass → ฟาร์มปกติ (ไม่ทำอะไร)
----------------------------------------------------------------
-- Quest table (ฝังในไฟล์ - ไม่เรียก database) ใช้เช็คว่า quest เสร็จหรือยัง
-- Format: [className] = { [level] = { statKey = goal, ... } }
-- (merge เข้ากับ CLASS_QUESTS ที่ hoist ไว้ข้างบน)
do
local _questKeys = {
    Ranger = {
        [2] = { EnemyKills = 80, KidRescues = 10 },
        [3] = { EnemyKills = 200, KidRescues = 35 },
    },
    Medic = {
        [2] = { RevivePlayers = 25, FindMeds = 30 },
        [3] = { RevivePlayers = 40, FindMeds = 50 },
    },
    Assassin = {
        [2] = { TravelStuds = 2500, PerfectKills = 100 },
        [3] = { TravelStuds = 10000, PerfectKills = 250 },
    },
    Camper = {
        [2] = { FoodCooked = 75, LogsBurned = 200 },
        [3] = { FoodCooked = 150, LogsBurned = 350 },
    },
    Scavenger = {
        [2] = { ScrapScrap = 450, TravelStuds = 2500 },
        [3] = { ScrapScrap = 1000, TravelStuds = 10000 },
    },
    Cook = {
        [2] = { CookMeat = 200, CookStew = 50 },
        [3] = { CookMeat = 400, CookStew = 200 },
    },
    ["Escape Artist"] = {
        [2] = { EnemiesEscaped = 20 },
        [3] = { EnemiesEscaped = 50 },
    },
    Lumberjack = {
        [2] = { CutTree = 200, PlantSapling = 70 },
        [3] = { CutTree = 500, PlantSapling = 200 },
    },
    Brawler = {
        [2] = { MeleeHit = 350, TakeMeleeHit = 200 },
        [3] = { MeleeHit = 600, Regenerate = 5000 },
    },
    Hunter = {
        [2] = { WolfKills = 120, BunnyKills = 120 },
        [3] = { WolfKills = 250, AlphaWolfKills = 120 },
    },
    Alien = {
        [2] = { AlienTechKills = 150 },
        [3] = { AlienTechKills = 300 },
    },
    Farmer = {
        [2] = { WaterFarmPlots = 40, PickCrops = 200 },
        [3] = { WaterFarmPlots = 80, PickCrops = 500 },
    },
    Blacksmith = {
        [2] = { BuildStructures = 80, UpgradeCraftingBench = 20 },
        [3] = { BuildStructures = 250, UpgradeCraftingBench = 40 },
    },
    ["Base Defender"] = {
        [2] = { BuildDefense = 60, DefenseKills = 80 },
        [3] = { BuildDefense = 150, DefenseKills = 200 },
    },
    Berserker = {
        [2] = { EnemyKillsWhileLow = 50 },
        [3] = { EnemyKillsWhileLow = 150 },
    },
    Fisherman = {
        [2] = { CatchFish = 350, CatchSharks = 5 },
        [3] = { CatchFish = 500, CatchSharks = 15 },
    },
    Pyromaniac = {
        [2] = { EnemyKillsWithFire = 150 },
        [3] = { EnemyKillsWithFire = 400 },
    },
    ["Poison Master"] = {
        [2] = { EnemyKillsWithPoison = 100 },
        [3] = { EnemyKillsWithPoison = 250 },
    },
    ["Big Game Hunter"] = {
        [2] = { ConsumePelt = 50, WolfKills = 70 },
        [3] = { ConsumePelt = 100, WolfKills = 150 },
    },
    Chef = {
        [2] = { FoodCooked = 200, CookSpecialDish = 50 },
        [3] = { FoodCooked = 400, CookSpecialDish = 100 },
    },
    Gambler = {
        [2] = { ChestOpened = 70 },
        [3] = { ChestOpened = 150, RubyChestOpened = 10 },
    },
    Support = {
        [2] = { SupportDamageAbsorbed = 500, SupportBonusDamageDealt = 200 },
        [3] = { SupportDamageAbsorbed = 1500, SupportBonusDamageDealt = 500 },
    },
    ["Fire Bandit"] = {
        [2] = { EnemyKillsWithFire = 100, SetEnemiesOnFire = 200 },
        [3] = { EnemyKillsWithFire = 250, SetEnemiesOnFire = 500 },
    },
    Zookeeper = {
        [2] = { PetsTamed = 30 },
        [3] = { PetsTamed = 60 },
    },
    Beastmaster = {
        [2] = { WolvesSummoned = 50, PetDamageDealt = 5000 },
        [3] = { WolvesSummoned = 100, PetDamageDealt = 15000 },
    },
    Undead = {
        [2] = { Revived = 30 },
        [3] = { Revived = 60 },
    },
    Necromancer = {
        [2] = { CultistsResurrected = 100, PetDamageDealt = 5000 },
        [3] = { CultistsResurrected = 200, PetDamageDealt = 5000 },
    },
    Witch = {
        [2] = { HitPotion = 100 },
        [3] = { HitPotion = 300 },
    },
    Woodsman = {
        [2] = { CutTree = 250, WoodsmanAxeKills = 50 },
        [3] = { CutTree = 500, WoodsmanAxeKills = 100 },
    },
    Vampire = {
        [2] = { LifestealHealing = 450, DealDamage = 5000 },
        [3] = { LifestealHealing = 1000, DealDamage = 15000 },
    },
    Brute = {
        [2] = { Taunts = 100, DamageBlocked = 800 },
        [3] = { Taunts = 250, DamageBlocked = 2000 },
    },
    Explorer = {
        [2] = { TravelStuds = 2500, ChestOpened = 80 },
        [3] = { TravelStuds = 10000, ChestOpened = 200 },
    },
    ["Gifting Elf"] = {
        [2] = { GivePresent = 40 },
        [3] = { GivePresent = 90 },
    },
    Snowman = {
        [2] = { HitSnowball = 500 },
        [3] = { HitSnowball = 1000 },
    },
    Elemental = {
        [2] = { OpenBiomeChest = 20, KillsInBiome = 80 },
        [3] = { OpenBiomeChest = 50, KillsInBiome = 200 },
    },
    Engineer = {
        [2] = { BuildTurret = 15, TurretKill = 300 },
        [3] = { BuildTurret = 40, TurretKill = 600 },
    },
    Feaster = {
        [2] = { EatStew = 50, TimeOverfed = 1000 },
        [3] = { EatStew = 150, TimeOverfed = 3000 },
    },
    Nightcrawler = {
        [2] = { EnemiesDefeatedInDark = 50 },
        [3] = { EnemiesDefeatedInDark = 150 },
    },
    Grenadier = {
        [2] = { ExplosiveKills = 50 },
        [3] = { ExplosiveKills = 150 },
    },
    Gunslinger = {
        [2] = { TrustyRevolverKills = 250 },
        [3] = { TrustyRevolverKills = 500 },
    },
    Bunny = {
        [2] = { EatCarrots = 200 },
        [3] = { EatCarrots = 400 },
    },
    ["Alien Scientist"] = {
        [2] = { Dissolves = 50 },
        [3] = { Dissolves = 150 },
    },
}
for k, v in pairs(_questKeys) do
    CLASS_QUESTS[k] = v
end
end  -- end of do block (CLASS_QUESTS merge)

local useCannon = false
local cannonTool = nil
local cannonEnergyCost = 75  -- EnergyCost ต่อนัด (จาก CheckEnergy.lua)
-- เกมเก็บ Energy คงเหลือที่ LocalPlayer:GetAttribute("EnergyAmmo")
-- Logic ยิง: 1 นัดใช้ 75 Energy → ต้องมี Energy > 75 ก่อนยิง (เช็ค >= 76)

if type(Config.UpgradeClass) == "table" and type(Config.UpgradeClass[1]) == "string" then
    local equippedClass = LocalPlayer:GetAttribute("Class")
    -- Cannon ใช้ได้เฉพาะ Cyborg (Energy weapon → AlienTechKills quest)
    if equippedClass == "Cyborg" then
        -- เช็ค level: ถ้า Lv.3 แล้ว = เควสครบแล้ว → ฟาร์มปกติด้วยขวาน (no cannon)
        local equippedLevel = LocalPlayer:GetAttribute("ClassLevel") or 1
        if equippedLevel >= 3 then
            Log.dev(string.format("[Cannon] %s Lv.%d done, using axe", equippedClass, equippedLevel))
        else
            local inv = LocalPlayer:FindFirstChild("Inventory")
            if inv then
                cannonTool = inv:FindFirstChild("Laser Cannon")
                if cannonTool then
                    useCannon = true
                    updateStatus("Equipping Laser Cannon...")
                    pcall(function()
                        Client.InventoryHandler.RequestEquipItem(cannonTool)
                    end)
                    task.wait(1.0)
                    local char = LocalPlayer.Character
                    local th = char and char:FindFirstChild("ToolHandle")
                    local origItem = th and th:FindFirstChild("OriginalItem") and th.OriginalItem.Value
                    if origItem and origItem.Name == "Laser Cannon" then
                        Log.dev("[Cannon] equipped")
                        cannonTool = origItem
                    else
                        Log.err("[Cannon] Laser Cannon equip failed (got " .. tostring(origItem and origItem.Name) .. ")", "falling back to the axe")
                        useCannon = false
                    end
                else
                    Log.err("[Cannon] Laser Cannon not found in Inventory", "falling back to the axe")
                end
            end
        end
    end
end

-- ฟังก์ชันยิงเฉพาะเมื่อ useCannon=true
-- คืน true ถ้ายิงสำเร็จ (Energy เต็ม + มีเป้า)
local function cannonTryShoot(energyThreshold)
    energyThreshold = energyThreshold or 100
    if not useCannon or not cannonTool then return false end

    local char = LocalPlayer.Character
    if not char then return false end
    local hrp = char:FindFirstChild("HumanoidRootPart")
    if not hrp then return false end
    local head = char:FindFirstChild("Head")
    if not head then return false end

    -- เช็ค EnergyAmmo คงเหลือ (เกมเก็บที่ LocalPlayer)
    local energy = LocalPlayer:GetAttribute("EnergyAmmo")
    if type(energy) == "number" and energy <= cannonEnergyCost then
        return false  -- Energy ไม่พอ → รอ refill
    end

    -- หา enemy ในรัศมี 200 studs (เฉพาะ Stronghold enemy ที่ยังไม่ตาย)
    local enemies = {}
    local chars = workspace:FindFirstChild("Characters")
    if not chars then return false end
    for _, m in ipairs(chars:GetChildren()) do
        if m:IsA("Model")
            and not Players:GetPlayerFromCharacter(m)
            and m:GetAttribute("Dead") ~= true
            and m:GetAttribute("StrongholdEnemy") == true
            and m:GetAttribute("Tamed") ~= true then
            local pos = m:GetPivot().Position
            if (pos - hrp.Position).Magnitude <= 200 then
                table.insert(enemies, m)
            end
        end
    end

    if #enemies == 0 then return false end

    -- Cluster enemies: จัดกลุ่มตัวที่อยู่ใกล้กัน (<= ExplosionRadius * 1.2)
    -- ถ้ากลุ่มใหญ่เกินไปจนกระจายเกิน AOE → แยกยิงทีละ cluster
    local cannonExplosionRadius = cannonTool:GetAttribute("ExplosionRadius") or 16
    local clusterRadius = cannonExplosionRadius * 1.2
    local clusters = {}

    local function getPos(inst)
        if inst:IsA("Model") then return inst:GetPivot().Position end
        if inst:IsA("BasePart") then return inst.Position end
        return nil
    end

    for _, e in ipairs(enemies) do
        local pos = getPos(e)
        if pos then
            local placed = false
            for _, cluster in ipairs(clusters) do
                if (cluster.center - pos).Magnitude <= clusterRadius then
                    table.insert(cluster.members, e)
                    -- อัปเดต center เป็นค่าเฉลี่ย
                    local sum = cluster.center * cluster.count
                    sum = sum + pos
                    cluster.count = cluster.count + 1
                    cluster.center = sum / cluster.count
                    placed = true
                    break
                end
            end
            if not placed then
                table.insert(clusters, { center = pos, members = { e }, count = 1 })
            end
        end
    end

    -- เอา cluster แรก (ใกล้สุด) — เพื่อให้ยิงทีละกลุ่ม ไม่ใช่ยิงหมดใน 1 นัด
    table.sort(clusters, function(a, b)
        return (a.center - head.Position).Magnitude < (b.center - head.Position).Magnitude
    end)
    local targetCluster = clusters[1]
    local targetEnemies = targetCluster.members

    -- avgPos + dir จาก cluster นี้
    local avgPos = targetCluster.center
    local dir = (avgPos - head.Position).Unit
    -- ป้องกัน NaN + zero vector: ถ้า dir = 0 หรือ NaN ใช้ LookVector แทน
    if dir ~= dir or dir == Vector3.zero then
        dir = head.CFrame.LookVector
        if dir == Vector3.zero then dir = Vector3.new(0, 0, -1) end
    end

    local target = enemies[1]
    local targetPart = target:FindFirstChild("HumanoidRootPart")
        or target:FindFirstChild("Head")
        or target.PrimaryPart
    if not targetPart then return false end

    local pcallOk, pcallErr, serverResult = pcall(function()
        -- ยิง 3 remotes ตรงๆ (ตาม Cobalt log - ไม่ผ่าน ProjectileClass)
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        local Remotes = ReplicatedStorage:FindFirstChild("RemoteEvents")
        local RegisterProjectile = Remotes and Remotes:FindFirstChild("RegisterProjectile")
        local ReplicateBullet = Remotes and Remotes:FindFirstChild("ReplicateBullet")
        local ExplosiveDamage = Remotes and Remotes:FindFirstChild("ExplosiveProjectileDamageEnemy")

        if not (RegisterProjectile and ReplicateBullet and ExplosiveDamage) then
            Log.err("[Cannon] cannon remote(s) missing", "skipping this shot")
            return
        end

        local speed = cannonTool:GetAttribute("ProjectileSpeed") or 700
        local gravity = cannonTool:GetAttribute("ProjectileGravity") or 0
        local velocity = dir * speed
        local pid = math.floor((tick() * 1000) % 1000000)

        -- 1) RegisterProjectile
        RegisterProjectile:InvokeServer(cannonTool, pid, false)

        -- 2) ReplicateBullet
        ReplicateBullet:FireServer("FireAllClients", pid, {
            ProjectileGravity = gravity,
            HeadPos = head.Position,
            Origin = head.Position,
            Velocity = velocity,
            ProjectileName = "LaserMissile",
        })

        -- 3) ExplosiveProjectileDamageEnemy (AOE) - ใช้ avgPos เป็นจุดระเบิด
        local hitList = {}
        for _, e in ipairs(targetEnemies) do
            if e:IsA("Model") then
                local d = (e:GetPivot().Position - avgPos).Magnitude
                table.insert(hitList, { Model = e, Distance = d })
            elseif e:IsA("BasePart") then
                local d = (e.Position - avgPos).Magnitude
                table.insert(hitList, { Model = e, Distance = d })
            end
        end
        local ownerId = tostring(pid) .. "_" .. tostring(LocalPlayer.UserId)
        local result = ExplosiveDamage:InvokeServer(hitList, pid, ownerId, avgPos)
        return result
    end)
    if not pcallOk then
        Log.err("[Cannon] shot failed: " .. tostring(pcallErr), "skipping this shot")
        return false
    end

    -- เช็คผล: server คืน table {Success=true,...} ถ้าสำเร็จ
    local result = serverResult
    if type(result) == "table" then
        if result.Success == false then
            Log.err("[Cannon] the server refused the cannon damage", "skipping this shot")
            return false
        end
        -- สำเร็จ → นับ enemy ที่ตาย (HP <= 0 หรือ Destroyed)
        local killed = 0
        for _, e in ipairs(targetEnemies) do
            if not e or not e.Parent then
                killed += 1
            elseif e:IsA("Model") then
                local hum = e:FindFirstChildOfClass("Humanoid")
                    or e:FindFirstChildWhichIsA("Humanoid", true)
                if hum and hum.Health <= 0 then
                    killed += 1
                end
            end
        end
        if killed > 0 then
            Log.dev(string.format("[Cannon] killed %d/%d", killed, #enemies))
        end
        return true
    end
    return true
end

-- Background: ยิง cannon ตลอดเวลาตอนอยู่ Stronghold (ทำงานขนานกับ main loop)
-- EnergyCost = 75 ต่อนัด (จาก CheckEnergy.lua) - server จะ validate Energy คงเหลือ
if useCannon then
    task.spawn(function()
        while useCannon do
            local shot = cannonTryShoot()
            if not shot then
                task.wait(0.5)  -- ไม่มีเป้า / Energy ไม่พอ → รอ
            else
                task.wait(0.2)  -- ยิงสำเร็จ → cooldown
            end
        end
    end)
end

-- ============================================
-- STEP 3.7: FPS Boost - ลบของที่ไม่ใช้แล้วทิ้ง หลัง Teleport มา Stronghold
-- ============================================
Log.dev("\n[Step 3.7] Boosting FPS (cleaning up map/lighting)...")
updateStatus("Boosting FPS...")

do
    -- Lighting / MaterialService: ไม่ลบแล้ว
    -- เหตุผล: Lighting มี day/night cycle เขียนค่าอยู่ -> ลบแล้วฉากค้างกลางวัน/กลางคืน
    --         MaterialService คือสีวัสดุประจำตัวของ UI ทั้งเกม
    -- ถ้าอยากได้ FPS คืนโดยไม่ทำลายอะไร ใช้ Enabled=false แทนการ Destroy (แบบ FlatFPS.lua)

    -- ลบของในโฟลเดอร์แมพที่ไม่จำเป็นแล้ว (ยกเว้น Landmarks.Stronghold)
    -- ถ้าเป็น Vampire + Quest LifestealHealing ยังไม่เสร็จ → ไม่ลบ "Ground" + "Characters" (ต้องวาร์ปตีมอนตอนกลางคืน)
    -- ถ้าเป็น Alien Scientist + Quest Dissolves ยังไม่เสร็จ → เช่นเดียวกัน (NightLoop ต้อง scan monsters ใน Characters)
    -- ถ้าเป็น Witch/Ghost Ranger ที่อยู่ใน UpgradeClass และยังไม่ Lv.3 → ไม่ลบ Landmarks + Characters (ต้องยิง/ขว้างใส่มอน)
    -- ถ้าเป็น Big Game Hunter + Quest ConsumePelt/WolfKills ยังไม่เสร็จ → เก็บ Campground + Ground + Landmarks (MainFire/CraftingBench/Items)
    local keepWoodsmanResources = Woodsman.isWoodsman
        and not Woodsman.isAllQuestDone()
    local keepMap = (isVampire and not isVampireAllQuestDone())
        or (isAlienScientist and not isAlienScientistAllQuestDone())
        or (BGH.isBigGameHunter and not BGH.isBigGameHunterAllQuestDone())
        or (isNecromancer and not Necromancer.isAllQuestDone())
        -- Witch / Ghost Ranger in UpgradeClass and not Lv.3 yet: keep monsters + Landmarks (they shoot / throw at monsters)
        or (type(Config.UpgradeClass) == "table"
            and (LocalPlayer:GetAttribute("ClassLevel") or 1) < 3
            and ((_G.WSM_Witch.isWitch and table.find(Config.UpgradeClass, "Witch") ~= nil)
                or (_G.WSM_GhostRanger.isGhostRanger and table.find(Config.UpgradeClass, "Ghost Ranger") ~= nil)
                or (_G.WSM_Assassin.isAssassin and table.find(Config.UpgradeClass, "Assassin") ~= nil)
                or (_G.WSM_Pyromaniac.isPyromaniac and table.find(Config.UpgradeClass, "Pyromaniac") ~= nil)
                or (_G.WSM_Gunslinger.isGunslinger and table.find(Config.UpgradeClass, "Gunslinger") ~= nil)))
        or keepWoodsmanResources
    local map = workspace:FindFirstChild("Map")
    if map then
        -- "Ground" ออกจากรายการแล้ว - เก็บไว้เสมอเหมือน Step 2 (Map Purge)
        -- ลบตอนนี้ทำให้ตัวละครตกหลังจบ Stronghold แล้วไปเกิดที่จุดเกิดบนแมพที่ล้างแล้ว
        local mapFolderNames = {
            "Biomes", "Blockers", "Boundaries", "Campground", "Caves",
            "ExplodableModels", "FishingSpots", "Foliage",
            "Landmarks", "MapLandmarks", "MissingKids", "Snow", "Testing", "Water",
        }
        for _, folderName in ipairs(mapFolderNames) do
            -- ข้าม "Landmarks" ถ้า Vampire/AlienScientist ยังทำ Quest อยู่ (ต้องวาร์ปกลับ Stronghold ตอนเสร็จ)
            -- ข้าม "Campground" + "Landmarks" ถ้า Big Game Hunter ยังทำ Quest (ต้องใช้ MainFire/CraftingBench/Items)
            if keepMap then
                if folderName == "Landmarks" then
                    continue
                end
                if keepWoodsmanResources and folderName == "Foliage" then
                    continue
                end
                if BGH.isBigGameHunter
                    and not BGH.isBigGameHunterAllQuestDone()
                    and folderName == "Campground" then
                    continue
                end
            end
            local folder = map:FindFirstChild(folderName)
            if folder then
                pcall(function()
                    for _, child in ipairs(folder:GetChildren()) do
                        -- ห้ามลบ workspace.Map.Landmarks.Stronghold
                        if not (folderName == "Landmarks"
                            and (child.Name == "Stronghold" or isEventLandmark(child.Name))) then
                            -- Landmarks: เก็บพื้นจริงของ landmark ไว้ กันพื้นเป็นรูหลังลบแมพ
                            if folderName == "Landmarks" then
                                destroyKeepGround(child)
                            else
                                pcall(function() child:Destroy() end)
                            end
                        end
                    end
                end)
            end
        end
    end

    -- ลบทุกอย่างใต้ workspace.Characters (เก็บไว้สำหรับ Class ที่ยังทำ Quest)
    -- Necromancer: ห้ามลบ Cultist (ตัวที่ทิ้งศพให้ชุบ) แม้ keepMap จะเป็น false
    if not keepMap and not keepWoodsmanResources then
        local chars = workspace:FindFirstChild("Characters")
        if chars then
            pcall(function()
                for _, child in ipairs(chars:GetChildren()) do
                    if isNecromancer and string.find(child.Name, "Cultist") then continue end
                    pcall(function() child:Destroy() end)
                end
            end)
        end
    end

    Log.dev("[OK] FPS boost cleanup done")
end

-- พื้นล่องหนใต้ Stronghold 30 studs: หลังลบแมพแล้วไม่มีพื้นรองรับ ตัวละคร/มอนจะตกไม่สิ้นสุด
-- Part ใหญ่สุดที่ engine ยอมให้ = 2048 ต่อแกน (ค่ามากกว่านี้ถูก clamp) -> ปู 3x3 = ครอบ 6144x6144
-- CanQuery/CanTouch = false: เกม raycast/ระบบเดินไม่เห็น แต่ตัวละครกับมอนชนได้ (แบบเดียวกับ FallFloor)
do
    local shFloorPos = getFloorInfo()
    if shFloorPos then
        for gx = -1, 1 do
            for gz = -1, 1 do
                local p = Instance.new("Part")
                p.Name = "StrongholdFallFloor"
                p.Size = Vector3.new(2048, 1, 2048)
                p.Anchored = true
                p.CanCollide = true
                p.CanTouch = false
                p.CanQuery = false
                p.Material = Enum.Material.SmoothPlastic
                p.Transparency = 1
                p.Position = Vector3.new(
                    shFloorPos.X + gx * 2048,
                    shFloorPos.Y - 30,
                    shFloorPos.Z + gz * 2048
                )
                p.Parent = workspace
            end
        end
        Log.dev("[OK] Stronghold fall floor created (30 studs below floor)")
    else
        Log.err("[Stronghold] floor not found", "skipping the fall-floor platform")
    end
end

-- จับตำแหน่ง FinalGate ตอนเข้า Stronghold ครั้งแรก ถ้าค่าเปลี่ยน = เคลียร์แล้ว
local finalGateBasePos -- [locals-reduce P3-09] declared here, assigned inside the block below
do -- [locals-reduce P3-09] scoped block start
local function getFinalGatePos()
    local map = workspace:FindFirstChild("Map")
    local landmarks = map and map:FindFirstChild("Landmarks")
    local sh = landmarks and landmarks:FindFirstChild("Stronghold")
    local func = sh and sh:FindFirstChild("Functional")
    local gate = func and func:FindFirstChild("FinalGate")
    if not gate then return nil end

    if gate:IsA("BasePart") then
        return gate.Position
    elseif gate:IsA("Model") then
        return gate:GetPivot().Position
    end

    local part = gate:FindFirstChildWhichIsA("BasePart", true)
    return part and part.Position or nil
end

finalGateBasePos = retryUntil("find FinalGate", getFinalGatePos, 0.2)
end -- [locals-reduce P3-09] scoped block end
_G.airHeight = airHeight
_G.finalGateBasePos = finalGateBasePos

Log.dev(string.format("📌 FinalGate base pos: %.2f, %.2f, %.2f",
    finalGateBasePos.X, finalGateBasePos.Y, finalGateBasePos.Z))

local CandyFarm = {running = false, stopRequested = false}
do
    local kindFail = {}
    local disabledKinds = {}
    local lastTry = setmetatable({}, {__mode = "k"})
    local skippedCanes = setmetatable({}, {__mode = "k"})
    local doneLandmarks = {}
    local leftSince = {}            -- R2: landmark name -> os.clock() of its last ReindeerLeaving
    local jobRunning = false        -- R5: true only while doOneCandyJob is executing a job
    local pineCache = setmetatable({}, {__mode = "k"})
    local CONNECTIONS = {}          -- F-09: keeps the ReindeerLeaving connection; connected only once
    local currentDeadline = nil     -- F-02: deadline of the job that is running (nil = no job)
    local currentJobStart = nil     -- R2: os.clock() taken in doOneCandyJob; leftSince must be >= this

    local function candyHRP()
        local character = LocalPlayer.Character
        local hrp = character and character:FindFirstChild("HumanoidRootPart")
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        if hrp and humanoid and humanoid.Health > 0 then return hrp, humanoid end
        return nil
    end

    -- F-02 / F-19: checked between every step. True when stop was requested, the gate closed,
    -- or the job deadline (min(jobStart + kindBudget, gateOpenTime - CandyStopMargin)) has passed.
    local function candyShouldAbort()
        if CandyFarm.stopRequested or _G.StrongholdWaitWindow ~= true then return true end
        return currentDeadline ~= nil and os.clock() >= currentDeadline
    end

    -- F-18: a job returns "ABORT" when this is true (abort flag, deadline, or character death).
    local function stepStop()
        return candyShouldAbort() or candyHRP() == nil
    end

    local function findPath(root, names)
        local current = root
        for _, name in ipairs(names) do
            if not current then return nil end
            current = current:FindFirstChild(name)
        end
        return current
    end

    local function getPivotPosition(instance)
        if not instance then return nil end
        if instance:IsA("Model") then return instance:GetPivot().Position end
        if instance:IsA("BasePart") then return instance.Position end
        return nil
    end

    local function candyCanesCount()
        return tonumber(LocalPlayer:GetAttribute("CandyCanes")) or 0
    end

    -- Warps ~3 studs above the prompt, fires it, and waits for expectFn (up to timeout s).
    -- F-04: the InputHold fallback runs only when the prompt still exists, is Enabled and expectFn is
    -- still false; at most once per call. Returns true only when expectFn became true.
    local function candyFirePrompt(prompt, expectFn, timeout)
        local ok, result = pcall(function()
            if not prompt or prompt.ClassName ~= "ProximityPrompt" or not prompt.Enabled then
                return false
            end
            local parent = prompt.Parent
            local pos
            if parent and parent.ClassName == "Attachment" then
                pos = parent.WorldPosition
            elseif parent and parent:IsA("BasePart") then
                pos = parent.Position
            else
                return false
            end
            local hrp = candyHRP()
            if not hrp or candyShouldAbort() then return false end
            hrp.CFrame = CFrame.new(pos + Vector3.new(0, 3, 0))
            pinCharacter(hrp.CFrame, "Candy")  -- C3
            task.wait(0.2)
            if candyShouldAbort() then return false end

            local function pollExpected()
                local started = os.clock()
                repeat
                    if candyShouldAbort() then return false end
                    local expectOk, expected = pcall(expectFn)
                    if expectOk and expected then return true end
                    task.wait(0.1)
                until os.clock() - started >= (timeout or 3)
                return false
            end

            local fired = false
            if type(fireproximityprompt) == "function" then
                fired = pcall(fireproximityprompt, prompt)
            end
            if fired and pollExpected() then return true end
            if candyShouldAbort() or not prompt.Parent or not prompt.Enabled then return false end
            local nowOk, nowExpected = pcall(expectFn)
            if nowOk and nowExpected then return true end

            local began = false
            local beginOk = pcall(function()
                prompt:InputHoldBegin()
                began = true
            end)
            if not beginOk or not began then return false end
            task.wait((tonumber(prompt.HoldDuration) or 0) + 0.25)
            pcall(function() prompt:InputHoldEnd() end)
            if candyShouldAbort() then return false end
            return pollExpected()
        end)
        unpinCharacter("Candy")  -- C3: runs on every path, including errors
        return ok and result == true
    end

    local function resolveLandmarkName(model)
        local landmarks = findPath(workspace, {"Map", "Landmarks"})
        local current = model
        while current and current.Parent and current.Parent ~= landmarks do
            current = current.Parent
        end
        if landmarks and current and current.Parent == landmarks then
            return current.Name
        end
        return nil
    end

    local function landmarkReindeerPosition(landmarkName)
        local landmark = findPath(workspace, {"Map", "Landmarks", landmarkName})
        if not landmark then return nil end
        for _, descendant in ipairs(landmark:GetDescendants()) do
            if string.find(descendant.Name, "Reindeer", 1, true) then
                local ok, pos = pcall(getPivotPosition, descendant)
                if ok and pos then return pos end
            end
        end
        return nil
    end

    -- R2: per-landmark. A success check reads leftSince[landmarkName] >= jobStart.
    -- Fallback when the model is not under Map.Landmarks: match the leaving position to an event landmark's reindeer (<= 20 studs).
    pcall(function()
        local remote = findPath(ReplicatedStorage, {"RemoteEvents", "ReindeerLeaving"})
        if remote and remote.ClassName == "RemoteEvent" and CONNECTIONS.reindeerLeaving == nil then
            CONNECTIONS.reindeerLeaving = remote.OnClientEvent:Connect(function(model, _, pos)
                local name = resolveLandmarkName(model)
                if not name and typeof(pos) == "Vector3" then
                    local landmarks = findPath(workspace, {"Map", "Landmarks"})
                    if landmarks then
                        for _, lm in ipairs(landmarks:GetChildren()) do
                            if isEventLandmark(lm.Name) then
                                local rp = landmarkReindeerPosition(lm.Name)
                                if rp and (pos - rp).Magnitude <= 20 then
                                    name = lm.Name
                                    break
                                end
                            end
                        end
                    end
                end
                if name then
                    leftSince[name] = os.clock()
                    doneLandmarks[name] = true
                end
            end)
        end
    end)
    local classFreeSince = nil
    local lastClassCheck = nil
    local lastClassBusy = true
    local function classActive(isClass, doneFn)
        if not isClass then return false end
        local ok, done = pcall(doneFn)
        return not (ok and done == true) -- selected class: error/unknown = busy
    end
    -- F-17: same instance the lobby watcher reads (ClassProgress[Class].CanLevelUp)
    local function classCanLevelUp()
        local equipped = LocalPlayer:GetAttribute("Class")
        local cpf = LocalPlayer:FindFirstChild("ClassProgress")
        local folder = cpf and equipped and cpf:FindFirstChild(equipped)
        if not folder then return false end
        return folder:GetAttribute("CanLevelUp") and true or false
    end
    local function classQuestActive()
        local now = os.clock()
        if lastClassCheck and now - lastClassCheck < 2 then
            return lastClassBusy
        end
        lastClassCheck = now
        local ok, busy = pcall(function()
            local Witch = _G.WSM_Witch
            local GhostRanger = _G.WSM_GhostRanger
            local Assassin = _G.WSM_Assassin
            local Pyromaniac = _G.WSM_Pyromaniac
            local Gunslinger = _G.WSM_Gunslinger
            return classActive(isVampire, function() return Vampire.isAllQuestDone() end)
                or classActive(isAlienScientist, function() return isAlienScientistAllQuestDone() end)
                or classActive(BGH and BGH.isBigGameHunter, function() return BGH.isBigGameHunterAllQuestDone() end)
                or classActive(Woodsman and Woodsman.isWoodsman, function() return Woodsman.isAllQuestDone() end)
                or classActive(Necromancer and Necromancer.isNecromancer, function() return Necromancer.isAllQuestDone() end)
                or classActive(Witch and Witch.isWitch, function() return Witch.isAllQuestDone() end)
                or classActive(GhostRanger and GhostRanger.isGhostRanger, function() return GhostRanger.isAllQuestDone() end)
                or classActive(Assassin and Assassin.isAssassin, function() return Assassin.isAllQuestDone() end)
                or classActive(Pyromaniac and Pyromaniac.isPyromaniac, function() return Pyromaniac.isAllQuestDone() end)
                or classActive(Gunslinger and Gunslinger.isGunslinger, function() return Gunslinger.isAllQuestDone() end)
                or classCanLevelUp() -- F-17: a level-up waiting in the lobby counts as busy
        end)
        lastClassBusy = not ok or busy == true -- unknown = busy (conservative)
        return lastClassBusy
    end
    local function classBackgroundBusy()
        if _G.ClassBgBusy == true then return true end -- manual override still honored
        if classQuestActive() then classFreeSince = nil return true end
        classFreeSince = classFreeSince or os.clock()
        return os.clock() - classFreeSince < 5 -- 5 s grace so the module can warp back/unequip
    end
    local function candyCanWork()
        local r = getStrongholdTimeRemaining()
        local hrp = candyHRP()
        return Config.CandyFarm == true
            and _G.StrongholdWaitWindow == true
            and not CandyFarm.stopRequested
            and type(r) == "number"
            and r > (Config.CandyStopMargin or 25)
            and hrp ~= nil
            and TaskLock.isFree()
            and not classBackgroundBusy()
    end

    local function findOwnSled()
        local sleds = workspace:FindFirstChild("Structures")
        if not sleds then return nil end
        for _, sled in ipairs(sleds:GetChildren()) do
            if sled.Name == "Sled" and tostring(sled:GetAttribute("BuiltBy")) == tostring(LocalPlayer.UserId) then
                return sled
            end
        end
        return nil
    end

    -- ===== STEP 4 / STEP 7: Snowblower shared helpers (balance, lava, snow-stuck) =====
    -- Kept in one table (SNOW) so the do-block adds few locals.
    local SNOW = {}
    local SNOWBLOWER_NAME = "Snowblower"
    local HANDLED_LANDMARKS = {
        ["Reindeer Balance Scales"] = true, ["Reindeer Lava Moat"] = true, ["Reindeer Ice Race"] = true,
        ["Chubby Reindeer Shelter"] = true, ["Reindeer Food Shelter"] = true,
    }
    -- STEP 8 fallback path: HRP X/Z of the 14 samples at 21:48:00-21:48:13 in the earlier race log (pasted-text-5.txt)
    local RACE_WAYPOINTS = {
        {-557.9, -263.9}, {-559.3, -234.0}, {-574.4, -207.4}, {-578.6, -177.4}, {-599.2, -158.6},
        {-629.1, -164.4}, {-659.2, -169.3}, {-682.1, -187.3}, {-678.2, -217.5}, {-659.2, -241.6},
        {-636.4, -261.7}, {-612.3, -281.5}, {-582.3, -283.1}, {-557.2, -265.7},
    }
    SNOW.cache = setmetatable({}, {__mode = "k"})
    SNOW.logged = setmetatable({}, {__mode = "k"})
    SNOW.raceLogged = false

    -- Returns the equipped Snowblower's RealModel (or the tool). nil = snowblower unavailable.
    -- F1: if not equipped, first the game's own equip call with the Inventory item, the same form as the
    -- axe equip (Client.InventoryHandler.RequestEquipItem(item)). Then wait up to 1.5 s for the tool on the
    -- character. Humanoid:EquipTool from the Backpack is only a fallback. A failure is logged and retried after 10 s.
    SNOW.equipRetryAt = 0
    SNOW.getSnowblower = function()
        local character = LocalPlayer.Character
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        if not character or not humanoid or humanoid.Health <= 0 then return nil end
        local tool = character:FindFirstChild(SNOWBLOWER_NAME)
        if not tool then
            local function unavailable()
                if not stepStop() then
                    SNOW.equipRetryAt = os.clock() + 10
                    Log.dev("[Candy] snowblower unavailable")
                end
                return nil
            end
            if os.clock() < SNOW.equipRetryAt then return nil end
            local inventory = LocalPlayer:FindFirstChild("Inventory")
            local invItem = inventory and inventory:FindFirstChild(SNOWBLOWER_NAME)
            local backpack = LocalPlayer:FindFirstChildOfClass("Backpack")
            local inBag = backpack and backpack:FindFirstChild(SNOWBLOWER_NAME)
            if not invItem and not inBag then return unavailable() end
            if invItem then
                pcall(function()
                    local Client = require(LocalPlayer.PlayerScripts.Client)
                    Client.InventoryHandler.RequestEquipItem(invItem)
                end)
            end
            local t0 = os.clock()
            repeat
                task.wait(0.1)
                tool = character:FindFirstChild(SNOWBLOWER_NAME)
            until tool or os.clock() - t0 >= 1.5 or stepStop()
            if not tool and inBag and not stepStop() then
                pcall(function() humanoid:EquipTool(inBag) end)
                t0 = os.clock()
                repeat
                    task.wait(0.1)
                    tool = character:FindFirstChild(SNOWBLOWER_NAME)
                until tool or os.clock() - t0 >= 0.5 or stepStop()
            end
            if not tool then
                -- F7: a stop during the equip wait returns nil silently (no log, no cooldown), so the next attempt is not suppressed.
                if stepStop() then return nil end
                return unavailable()
            end
        end
        return tool:FindFirstChild("RealModel", true) or tool
    end

    SNOW.snowOf = function()
        local real = SNOW.getSnowblower()
        return real and tonumber(real:GetAttribute("Snow")) or 0
    end

    SNOW.deadline = function()
        return currentDeadline ~= nil and os.clock() >= currentDeadline
    end

    SNOW.settle = function(seconds)
        local t0 = os.clock()
        repeat task.wait(0.1) until stepStop() or os.clock() - t0 >= seconds
    end

    -- Sets Mode ("Vacuum" or "Shoot") by tapping R (the game's ToggleMode key). Up to 3 taps, 0.5 s wait each.
    -- Every key down is followed by its release in the same call.
    SNOW.setMode = function(mode)
        local real = SNOW.getSnowblower()
        if not real then return false end
        local VIM = game:GetService("VirtualInputManager")
        for _ = 1, 3 do
            if real:GetAttribute("Mode") == mode then return true end
            if stepStop() then return false end
            pcall(function() VIM:SendKeyEvent(true, Enum.KeyCode.R, false, game) end)
            task.wait(0.05)
            pcall(function() VIM:SendKeyEvent(false, Enum.KeyCode.R, false, game) end)
            local t0 = os.clock()
            repeat task.wait(0.05) until real:GetAttribute("Mode") == mode or os.clock() - t0 >= 0.5 or stepStop()
        end
        return real:GetAttribute("Mode") == mode
    end

    -- F4: returns world X/Z of a point outside the footprint of `part` (box, local X/Z), or nil.
    -- A point inside the footprint or within 2 studs of it is pushed out past its nearest edge by 8 studs
    -- (along that edge's normal). If the first edge still leaves it inside, the next edge is tried.
    SNOW.footprintSafe = function(part, px, pz)
        local rel = part.CFrame:PointToObjectSpace(Vector3.new(px, part.Position.Y, pz))
        local hx, hz = part.Size.X / 2, part.Size.Z / 2
        local x, z = rel.X, rel.Z
        local cands = {{x = x, z = z, gap = 0}}
        if math.abs(x) <= hx + 2 and math.abs(z) <= hz + 2 then
            local sx = x >= 0 and 1 or -1
            local sz = z >= 0 and 1 or -1
            cands = {
                {x = sx * (hx + 8), z = z, gap = math.abs(hx - math.abs(x))},
                {x = x, z = sz * (hz + 8), gap = math.abs(hz - math.abs(z))},
            }
            table.sort(cands, function(a, b) return a.gap < b.gap end)
        end
        for _, c in ipairs(cands) do
            if math.abs(c.x) > hx or math.abs(c.z) > hz then
                local w = part.CFrame:PointToWorldSpace(Vector3.new(c.x, 0, c.z))
                return w.X, w.Z
            end
            Log.dev("[Candy] lava standoff unsafe")
        end
        return nil
    end

    -- Warps the HRP `dist` studs (max 18, inside the 25-stud aim range) from targetPos, on the ground,
    -- facing the target. awayDir (optional) picks the side; default is the side the HRP is on.
    -- excludeInst (optional) is ignored by the ground ray, so it is never stood on.
    SNOW.standoff = function(targetPos, dist, excludeInst, awayDir)
        local hrp = candyHRP()
        if not hrp or not targetPos then return false end
        local character = LocalPlayer.Character
        local away = awayDir or Vector3.new(hrp.Position.X - targetPos.X, 0, hrp.Position.Z - targetPos.Z)
        if away.Magnitude < 0.1 then away = Vector3.new(0, 0, 1) end
        away = Vector3.new(away.X, 0, away.Z)
        if away.Magnitude < 0.1 then away = Vector3.new(0, 0, 1) end
        away = away.Unit * math.min(dist, 18)
        local px, pz = targetPos.X + away.X, targetPos.Z + away.Z
        -- F4: when excludeInst is a BasePart (the lava Surface), the stand point must end outside its footprint
        if excludeInst and excludeInst:IsA("BasePart") then
            local sx, sz = SNOW.footprintSafe(excludeInst, px, pz)
            if not sx then return false end
            px, pz = sx, sz
        end
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        local ex = {}
        if character then table.insert(ex, character) end
        if excludeInst then table.insert(ex, excludeInst) end
        params.FilterDescendantsInstances = ex
        local hit = workspace:Raycast(Vector3.new(px, targetPos.Y + 60, pz), Vector3.new(0, -200, 0), params)
        local groundY = hit and hit.Position.Y or targetPos.Y
        local stand = Vector3.new(px, groundY + 3, pz)
        hrp.CFrame = CFrame.lookAt(stand, Vector3.new(targetPos.X, stand.Y, targetPos.Z))
        hrp.AssemblyLinearVelocity = Vector3.zero
        pinCharacter(hrp.CFrame, "Candy")  -- C3: hold the standoff spot for aimHold / the job
        return true
    end

    -- Aims the camera at getPoint() from the HRP side, centers the mouse, holds MouseButton1 for `seconds`.
    -- stopFn() (optional) ends it early. The button is released and the camera restored on every path.
    SNOW.aimHold = function(getPoint, seconds, stopFn)
        local cam = workspace.CurrentCamera
        if not cam then return false end
        local VIM = game:GetService("VirtualInputManager")
        local savedType, savedCF = cam.CameraType, cam.CFrame
        local vs = cam.ViewportSize
        local cx, cy = vs.X / 2, vs.Y / 2
        local down = false
        local ok = pcall(function()
            cam.CameraType = Enum.CameraType.Scriptable
            pcall(function() VIM:SendMouseMoveEvent(cx, cy, game) end)
            down = pcall(function() VIM:SendMouseButtonEvent(cx, cy, 0, true, game, 0) end)
            if not down then error("mouse press failed") end
            local t0 = os.clock()
            repeat
                if stepStop() or (stopFn and stopFn()) then break end
                local hrp = candyHRP()
                local p = getPoint()
                if hrp and p then
                    local eye = hrp.Position + Vector3.new(0, 2, 0)
                    if (p - eye).Magnitude > 1 then cam.CFrame = CFrame.lookAt(eye, p) end
                end
                task.wait(0.1)
            until os.clock() - t0 >= seconds
        end)
        if down then pcall(function() VIM:SendMouseButtonEvent(cx, cy, 0, false, game, 0) end) end
        pcall(function() cam.CameraType = savedType; cam.CFrame = savedCF end)
        return ok
    end

    -- Walks the character to wp (within 4 studs on XZ). MoveTo for `timeout` s, then warps in steps.
    -- Steps are <= 6 studs every 0.1 s, or <= 4 studs every 0.15 s when fine is true (sled driving, F2).
    -- extraStop() (optional) is checked before every step. Returns true when it arrived.
    SNOW.walkTo = function(wp, timeout, extraStop, fine)
        local stepSize, stepWait = 6, 0.1
        if fine then stepSize, stepWait = 4, 0.15 end
        local function arrived()
            local hrp = candyHRP()
            return hrp ~= nil and Vector3.new(wp.X - hrp.Position.X, 0, wp.Z - hrp.Position.Z).Magnitude <= 4
        end
        unpinCharacter("Candy")  -- C3: walking (sled, race laps) must not be pinned
        local hrp, humanoid = candyHRP()
        if not hrp then return false end
        humanoid:MoveTo(wp)
        local t0 = os.clock()
        repeat
            if stepStop() or (extraStop and extraStop()) or arrived() then return arrived() end
            task.wait(0.1)
        until os.clock() - t0 >= timeout
        for _ = 1, 60 do
            if stepStop() or (extraStop and extraStop()) then return false end
            if arrived() then return true end
            local h = candyHRP()
            if not h then return false end
            local flat = Vector3.new(wp.X - h.Position.X, 0, wp.Z - h.Position.Z)
            h.CFrame = CFrame.new(h.Position + flat.Unit * math.min(stepSize, flat.Magnitude))
            h.AssemblyLinearVelocity = Vector3.zero
            task.wait(stepWait)
        end
        return arrived()
    end

    -- STEP 7: snow-stuck candidate = not handled, not rescued, no Christmas Pine (lights), and either
    -- its name has "snow" plus "stuck"/"buried"/"drift", or it has SnowPile descendants. Cached for 10 s.
    SNOW.isCandidate = function(lm)
        if HANDLED_LANDMARKS[lm.Name] then return false end
        local now = os.clock()
        local cached = SNOW.cache[lm]
        if cached and now - cached.t < 10 then return cached.v end
        local lower = string.lower(lm.Name)
        local byName = string.find(lower, "snow", 1, true) ~= nil and (string.find(lower, "stuck", 1, true) ~= nil
            or string.find(lower, "buried", 1, true) ~= nil or string.find(lower, "drift", 1, true) ~= nil)
        local hasPile = false
        for _, pile in ipairs(CollectionService:GetTagged("SnowPile")) do
            if pile:IsDescendantOf(lm) then hasPile = true break end
        end
        local hasPine = false
        for _, d in ipairs(lm:GetDescendants()) do
            if d:IsA("Model") and string.sub(d.Name, 1, 14) == "Christmas Pine" then hasPine = true break end
        end
        local v = (byName or hasPile) and not hasPine
        SNOW.cache[lm] = {v = v, t = now}
        if v and not SNOW.logged[lm] then
            SNOW.logged[lm] = true
            Log.dev("[Candy] snowstuck candidate " .. lm.Name)
        end
        return v
    end

    -- STEP 3-9 feed helper: leave the sled with one Space tap, then log the occupied attribute.
    local function leaveSled(sled)
        local VIM = game:GetService("VirtualInputManager")
        pcall(function() VIM:SendKeyEvent(true, Enum.KeyCode.Space, false, game) end)
        task.wait(0.1)
        pcall(function() VIM:SendKeyEvent(false, Enum.KeyCode.Space, false, game) end)
        Log.dev("[Candy] feed: left sled occupied=" .. tostring(sled:GetAttribute("occupied")))
    end

    local function findCandyJobs()
        local jobs = {}
        local now = os.clock()
        if not disabledKinds.candy then
            local folder = findPath(workspace, {"Christmas", "CandyCanes"})
            if folder then
                local canes = {}
                for _, cane in ipairs(folder:GetChildren()) do
                    local skipUntil = skippedCanes[cane] or 0
                    if cane:GetAttribute("Interaction") == "ChristmasCandyCane"
                        and cane:GetAttribute("Taken") ~= true
                        and cane:GetAttribute("QueuedToTake") ~= true
                        and skipUntil <= now then
                        table.insert(canes, cane)
                        if #canes >= 6 then break end
                    end
                end
                if #canes > 0 then table.insert(jobs, {kind = "candy", target = "Candy Canes", items = canes}) end
            end
        end

        if not disabledKinds.present then
            local items = workspace:FindFirstChild("Items")
            if items then
                for _, item in ipairs(items:GetChildren()) do
                    local userOpened = item:GetAttribute(tostring(LocalPlayer.UserId) .. "Opened")
                    local isPresent = item.Name == "ChristmasPresent2" or item:GetAttribute("ChristmasPresent") == true
                    if isPresent and item:GetAttribute("LocalOpened") ~= true and userOpened ~= true
                        and (lastTry[item] or 0) + 120 <= now then
                        table.insert(jobs, {kind = "present", target = item.Name, item = item})
                        break
                    end
                end
            end
        end

        -- STEP 3: the feed job checks for its own sled itself (logs "no own sled" and returns NONE)
        local landmarks = findPath(workspace, {"Map", "Landmarks"})
        if Config.CandyFeed ~= false and not disabledKinds.feed and landmarks then
            local chubby = landmarks:FindFirstChild("Chubby Reindeer Shelter")
            local food = landmarks:FindFirstChild("Reindeer Food Shelter")
            if chubby and food and not doneLandmarks["Chubby Reindeer Shelter"]
                and (lastTry["Chubby Reindeer Shelter"] or 0) + 120 <= now then
                table.insert(jobs, {kind = "feed", target = "Chubby Reindeer Shelter", chubby = chubby, food = food})
            end
        end

        if Config.CandyLights ~= false and not disabledKinds.lights and landmarks then
            for _, landmark in ipairs(landmarks:GetChildren()) do
                if isEventLandmark(landmark.Name) and not doneLandmarks[landmark.Name]
                    and (lastTry[landmark.Name] or 0) + 120 <= now then
                    local cache = pineCache[landmark]
                    if not cache or now - cache.t > 10 then
                        local pines = {}
                        local lit, tangled
                        for _, descendant in ipairs(landmark:GetDescendants()) do
                            if descendant:IsA("Model") and string.sub(descendant.Name, 1, 14) == "Christmas Pine" then
                                table.insert(pines, descendant)
                                if descendant.Name == "Christmas Pine (lit)" then lit = descendant end
                                if descendant.Name == "Christmas Pine (tangled)" then tangled = descendant end
                            end
                        end
                        cache = {pines = pines, lit = lit, tangled = tangled, t = now}
                        pineCache[landmark] = cache
                    end
                    if cache.lit and cache.tangled then
                        table.insert(jobs, {kind = "lights", target = landmark.Name,
                            landmark = landmark, pines = cache.pines, lit = cache.lit, tangled = cache.tangled})
                        break
                    end
                end
            end
        end

        -- Phase 5B-1: balance, lava, race and snow-stuck jobs. Each needs its landmark, not rescued, not done.
        if landmarks then
            local balance = landmarks:FindFirstChild("Reindeer Balance Scales")
            if Config.CandyBalance ~= false and not disabledKinds.balance and balance
                and balance:GetAttribute("Rescued") ~= true and not doneLandmarks[balance.Name]
                and (lastTry[balance.Name] or 0) + 120 <= now then
                table.insert(jobs, {kind = "balance", target = balance.Name, landmark = balance})
            end
            local lava = landmarks:FindFirstChild("Reindeer Lava Moat")
            if Config.CandyLava ~= false and not disabledKinds.lava and lava
                and lava:GetAttribute("Rescued") ~= true and not doneLandmarks[lava.Name]
                and (lastTry[lava.Name] or 0) + 120 <= now then
                table.insert(jobs, {kind = "lava", target = lava.Name, landmark = lava})
            end
            local race = landmarks:FindFirstChild("Reindeer Ice Race")
            if Config.CandyRace ~= false and not disabledKinds.race and race
                and race:GetAttribute("Rescued") ~= true and not doneLandmarks[race.Name]
                and (lastTry[race.Name] or 0) + 120 <= now then
                table.insert(jobs, {kind = "race", target = race.Name, landmark = race})
            end
            if Config.CandySnowstuck ~= false and not disabledKinds.snowstuck then
                for _, lm in ipairs(landmarks:GetChildren()) do
                    if lm:GetAttribute("Rescued") ~= true and not doneLandmarks[lm.Name]
                        and (lastTry[lm.Name] or 0) + 120 <= now and SNOW.isCandidate(lm) then
                        table.insert(jobs, {kind = "snowstuck", target = lm.Name, landmark = lm})
                        break
                    end
                end
            end
        end
        return jobs
    end

    -- Returns "OK" (any cane taken), "NONE" (none left to try), "FAIL", or "ABORT".
    local function collectCandy(job)
        local folder = findPath(workspace, {"Christmas", "CandyCanes"})
        if not folder then return "NONE" end
        local collectedAny = false
        local attempted = 0
        for _, cane in ipairs(job.items or {}) do
            if stepStop() then return "ABORT" end
            if cane.Parent == folder and cane:GetAttribute("Taken") ~= true
                and cane:GetAttribute("QueuedToTake") ~= true then
                local hrp = candyHRP()
                local pos = getPivotPosition(cane)
                if not hrp then return "ABORT" end
                if not pos then return "FAIL" end
                local before = candyCanesCount()
                hrp.CFrame = CFrame.new(pos + Vector3.new(0, 3, 0))
                pinCharacter(hrp.CFrame, "Candy")  -- C3c: hold the cane spot while waiting for the take
                attempted += 1
                local started = os.clock()
                local taken = false
                repeat
                    if stepStop() then unpinCharacter("Candy") return "ABORT" end
                    if cane.Parent ~= folder or cane:GetAttribute("Taken") == true
                        or cane:GetAttribute("QueuedToTake") == true
                        or candyCanesCount() > before then
                        taken = true
                        break
                    end
                    task.wait(0.1)
                until os.clock() - started >= 1.5
                unpinCharacter("Candy")  -- C3c: unpin before the next movement (next cane warp or return)
                if taken then
                    collectedAny = true
                    skippedCanes[cane] = nil
                else
                    skippedCanes[cane] = os.clock() + 30
                end
            end
        end
        if attempted == 0 then return "NONE" end
        return collectedAny and "OK" or "FAIL"
    end

    -- Returns "OK" (opened), "NONE" (item already gone), "FAIL", or "ABORT".
    local function presentJob(job)
        local item = job.item
        local items = workspace:FindFirstChild("Items")
        if not item or not items or item.Parent ~= items then return "NONE" end
        if stepStop() then return "ABORT" end
        lastTry[item] = os.clock()
        local prompt = findPath(item, {"Main", "ProximityAttachment", "ProximityInteraction"})
        if not prompt then return "FAIL" end
        local opened = candyFirePrompt(prompt, function()
            return item.Parent ~= items or item:GetAttribute("LocalOpened") == true
                or item:GetAttribute(tostring(LocalPlayer.UserId) .. "Opened") == true
        end, 4)
        if opened then return "OK" end
        if stepStop() then return "ABORT" end
        return "FAIL"
    end

    -- STEP 3 feed job. Returns "OK" | "FAIL" | "NONE" | "ABORT".
    local function feedJob(job)
        local sled = findOwnSled()
        if not sled then
            Log.dev("[Candy] feed: no sled")
            lastTry["Chubby Reindeer Shelter"] = os.clock() -- 120 s cooldown before the next look
            return "NONE"
        end
        lastTry["Chubby Reindeer Shelter"] = os.clock()

        local foodMain = findPath(job.food, {"Functional", "Reindeer Food", "Main"})
        local takePrompt = findPath(job.food,
            {"Functional", "Reindeer Food", "Main", "ProximityAttachment", "ProximityInteraction"})
        local chubbyHRP = findPath(job.chubby, {"Functional", "Chubby Reindeer", "HumanoidRootPart"})
        local givePrompt = findPath(job.chubby,
            {"Functional", "Chubby Reindeer", "HumanoidRootPart", "ProximityAttachment", "ProximityInteraction"})
        if not foodMain or not takePrompt or not chubbyHRP or not givePrompt then return "FAIL" end

        local function sledDistTo(pos)
            local sledPos = getPivotPosition(sled)
            if not sledPos or not pos then return -1 end
            return (sledPos - pos).Magnitude
        end
        local function cargoVisible()
            local cargo = findPath(sled, {"Cargo", "Reindeer Food"})
            return cargo ~= nil and cargo:GetAttribute("CargoVisible") == true
        end

        -- STEP 9: sled push/drive. pushed = we are driving the sled (Push sled prompt succeeded).
        -- The push and the walk are only done when the sled is not already within 12 studs of the target.
        local pushed = false
        local function leaveIfPushed()
            if pushed then
                pushed = false
                leaveSled(sled)
            end
        end
        local function sledAttached()
            local hrp = candyHRP()
            local sledPos = getPivotPosition(sled)
            return hrp ~= nil and sledPos ~= nil and (sledPos - hrp.Position).Magnitude <= 12
        end
        local function driveSledTo(targetPos)
            if sledDistTo(targetPos) <= 12 then return "OK" end
            if not pushed then
                local pushPrompt = findPath(sled, {"Engine", "ProximityAttachment", "ProximityInteraction"})
                if not pushPrompt then
                    Log.dev("[Candy] feed: push prompt missing")
                    return "FAIL"
                end
                if stepStop() then return "ABORT" end
                pushed = candyFirePrompt(pushPrompt, function()
                    return sled:GetAttribute("LocalDriver") == true or sled:GetAttribute("occupied") == true
                end, 2)
                Log.dev(string.format("[Candy] feed: push sled ok=%s", tostring(pushed)))
                if not pushed then return stepStop() and "ABORT" or "FAIL" end
            end
            SNOW.walkTo(targetPos, 3, function() return not sledAttached() end, true)
            if stepStop() then return "ABORT" end
            if not sledAttached() then
                Log.dev("[Candy] feed: sled detached")
                return "FAIL"
            end
            return "OK"
        end

        -- a. push the sled to the food shelter if it is not close yet
        local r = driveSledTo(getPivotPosition(foodMain))
        if r ~= "OK" then
            leaveIfPushed()
            return r
        end

        -- b. take the crate at the food shelter; it must appear on the own sled within 3 s
        if stepStop() then leaveIfPushed() return "ABORT" end
        local loaded = candyFirePrompt(takePrompt, cargoVisible, 3)
        if stepStop() then leaveIfPushed() return "ABORT" end
        if not loaded then
            Log.dev(string.format("[Candy] feed: crate not loaded, sledDist=%.1f",
                sledDistTo(getPivotPosition(foodMain))))
            disabledKinds.feed = true -- for this match; not a FAIL, no retry
            leaveIfPushed()
            return "NONE"
        end

        -- c. drive the loaded sled to Chubby, then give the food; success = shelter food visible, Rescued, or ReindeerLeaving within 5 s
        local chubbyPos = getPivotPosition(chubbyHRP)
        r = driveSledTo(chubbyPos)
        if r ~= "OK" then
            leaveIfPushed()
            return r
        end
        if stepStop() then leaveIfPushed() return "ABORT" end
        local sledDist = sledDistTo(chubbyPos)
        local started = os.clock()
        local given = candyFirePrompt(givePrompt, function()
            local shelterFood = findPath(job.chubby, {"Functional", "Reindeer Food"})
            return (shelterFood ~= nil and shelterFood:GetAttribute("CargoVisible") == true)
                or job.chubby:GetAttribute("Rescued") == true
                or (leftSince["Chubby Reindeer Shelter"] or 0) >= (currentJobStart or started)
        end, 5)
        Log.dev(string.format("[Candy] feed: give food ok=%s sledDist=%.1f", tostring(given), sledDist))
        leaveIfPushed()
        if given then return "OK" end
        if stepStop() then return "ABORT" end
        return "FAIL"
    end

    -- STEP 2: number of "Light Bundle" items in Players.LocalPlayer.Inventory.
    local lightLogAt = 0
    local function lightBundleCount()
        local inventory = LocalPlayer:FindFirstChild("Inventory")
        if not inventory then return 0 end
        local n = 0
        for _, child in ipairs(inventory:GetChildren()) do
            if child.Name == "Light Bundle" then n += 1 end
        end
        return n
    end

    -- STEP 2 lights job. Returns "OK" | "FAIL" | "ABORT" | "NONE" (no Light Bundle = not a FAIL).
    local function lightsJob(job)
        local landmarkName = job.target
        local landmark = job.landmark
        local pines = job.pines
        local started = currentJobStart or os.clock()   -- R2: jobStart of this job
        if lightBundleCount() == 0 then
            -- lastTry set 60 s back, so findCandyJobs retries this landmark after 60 s (120 s cooldown minus 60)
            lastTry[landmarkName] = os.clock() - 60
            if os.clock() - lightLogAt >= 60 then
                lightLogAt = os.clock()
                Log.dev("[Candy] lights skipped: no Light Bundle")
            end
            return "NONE"
        end
        lastTry[landmarkName] = os.clock()

        -- R1: every FAIL path goes through here. A landmark that was already rescued, or whose
        -- ReindeerLeaving arrived since jobStart, is a success even if a hang prompt was missing.
        local function lightsFail(why)
            local rescued = landmark:GetAttribute("Rescued") == true
            local left = (leftSince[landmarkName] or 0) >= started
            Log.dev(string.format("[Candy] lights %s %s rescued=%s", landmarkName, why, tostring(rescued)))
            if rescued or left then return "OK" end
            return "FAIL"
        end

        local function indexOf(model)
            for i, v in ipairs(pines) do
                if v == model then return i end
            end
            return 0
        end
        local function distFromHRP(model)
            local hrp = candyHRP()
            local pos = getPivotPosition(model)
            if not hrp or not pos then return -1 end
            return (hrp.Position - pos).Magnitude
        end
        -- No per-pine "hung" signal was found in the logs (step 0), so the expectation is a short wait.
        -- The timer starts on the first poll, i.e. right after the fire.
        local function waitSeconds(seconds)
            local t0
            return function()
                t0 = t0 or os.clock()
                return os.clock() - t0 >= seconds
            end
        end

        -- a. Connect ONCE (about 3 studs from the LightPlug, line of sight true). Step 0 found no signal: wait 1.2 s.
        local connectPrompt = findPath(job.lit,
            {"LightPlug", "PromptPart", "ProximityAttachment", "ProximityInteraction"})
        if not connectPrompt then return lightsFail("connect missing") end
        if stepStop() then return "ABORT" end
        local connectDist = distFromHRP(job.lit)
        local connected = candyFirePrompt(connectPrompt, waitSeconds(1.2), 2)
        Log.dev(string.format("[Candy] lights %s connect %d dist=%.1f ok=%s",
            landmarkName, indexOf(job.lit), connectDist, tostring(connected)))
        if stepStop() then return "ABORT" end
        if not connected then return lightsFail("connect failed") end

        -- b. Hang loop, at most 10 steps: plain "Christmas Pine" with an Enabled, not-yet-hung Hang prompt,
        --    nearest to the last hung point (start = the lit pine). Max distance is 6 (maze) / 14 (chain).
        local hung = {}
        local last = job.lit
        -- Returns the nearest enabled, not-yet-hung plain pine to `last`, nil if none, or "ABORT" (Q2: checked per pine).
        local function scanNextPlain()
            local lastPos = getPivotPosition(last)
            local best, bestDist = nil, nil
            for _, pine in ipairs(pines) do
                if stepStop() then return "ABORT" end
                if pine.Name == "Christmas Pine" and not hung[pine] and lastPos then
                    local hangPrompt = findPath(pine, {"Main", "ProximityAttachment", "ProximityInteraction"})
                    local pos = getPivotPosition(pine)
                    if hangPrompt and hangPrompt.Enabled and pos then
                        local d = (pos - lastPos).Magnitude
                        if not bestDist or d < bestDist then best, bestDist = pine, d end
                    end
                end
            end
            return best
        end
        for _ = 1, 10 do
            if stepStop() then return "ABORT" end
            local best = scanNextPlain()
            if best == "ABORT" then return "ABORT" end
            if not best then break end
            local hangPrompt = findPath(best, {"Main", "ProximityAttachment", "ProximityInteraction"})
            local hangDist = distFromHRP(best)
            local hangOk = candyFirePrompt(hangPrompt, waitSeconds(0.6), 1.5)
            hung[best] = true
            last = best
            Log.dev(string.format("[Candy] lights %s hang %d dist=%.1f ok=%s",
                landmarkName, indexOf(best), hangDist, tostring(hangOk)))
            if stepStop() then return "ABORT" end
        end

        -- Q3: the loop may have stopped on the 10-step cap. If an enabled plain pine is still left,
        -- do not hang tangled yet; resolve through lightsFail (OK if Rescued or leftSince >= jobStart).
        if stepStop() then return "ABORT" end
        local leftover = scanNextPlain()
        if leftover == "ABORT" then return "ABORT" end
        if leftover then return lightsFail("hang cap") end

        -- c. No plain candidates left: hang the tangled pine the same way
        if stepStop() then return "ABORT" end
        local tangledPrompt = findPath(job.tangled, {"Main", "ProximityAttachment", "ProximityInteraction"})
        if not tangledPrompt then
            return lightsFail("tangled missing")
        end
        local tangledDist = distFromHRP(job.tangled)
        local tangledOk = candyFirePrompt(tangledPrompt, waitSeconds(0.6), 1.5)
        Log.dev(string.format("[Candy] lights %s hang %d dist=%.1f ok=%s",
            landmarkName, indexOf(job.tangled), tangledDist, tostring(tangledOk)))
        if stepStop() then return "ABORT" end

        -- d. Success = landmark Rescued, or ReindeerLeaving for this landmark, within 6 s
        local waitUntil = os.clock() + 6
        repeat
            if stepStop() then return "ABORT" end
            if landmark:GetAttribute("Rescued") == true or (leftSince[landmarkName] or 0) >= started then
                return "OK"
            end
            task.wait(0.1)
        until os.clock() >= waitUntil
        return lightsFail("final check")
    end

    -- STEP 5 balance scales. Returns "OK" (Rescued / ReindeerLeaving since jobStart), "FAIL" (deadline or missing parts),
    -- "NONE" (no snowblower), or "ABORT".
    local function balanceJob(job)
        local landmark, name = job.landmark, job.target
        local started = currentJobStart or os.clock()
        lastTry[name] = os.clock()
        local snowSurf = findPath(landmark, {"Scales", "SnowPan", "Surface"})
        local reinSurf = findPath(landmark, {"Scales", "ReindeerPan", "Surface"})
        local heap = findPath(landmark, {"Scales", "SnowPan", "Heap"})
        if not (snowSurf and reinSurf and heap) then
            Log.dev("[Candy] balance parts missing")
            return "FAIL"
        end
        if not SNOW.getSnowblower() then
            if stepStop() then return "ABORT" end  -- F7: stop or death is not a missing tool
            Log.dev("[Candy] balance snowblower unavailable")
            return "NONE"
        end
        Log.dev("[Candy] balance start " .. name)
        local TOL = 0.3
        local function done()
            return landmark:GetAttribute("Rescued") == true or (leftSince[name] or 0) >= started
        end
        local function burst(mode)
            if not SNOW.setMode(mode) then
                Log.dev("[Candy] balance mode " .. mode .. " failed")
                SNOW.settle(1)
                return
            end
            SNOW.standoff(heap.Position, 12, nil, nil)
            SNOW.aimHold(function() return heap.Position end, 0.6, nil)
            SNOW.settle(1.0)
        end
        while true do
            if done() then return "OK" end
            if stepStop() then return "ABORT" end
            if SNOW.deadline() then return "FAIL" end
            local d = snowSurf.Position.Y - reinSurf.Position.Y
            Log.dev(string.format("[Candy] balance d=%.2f", d))
            if d < -TOL then
                -- SnowPan lower = too heavy: vacuum the heap
                burst("Vacuum")
            elseif d > TOL then
                -- SnowPan higher = too light: shoot onto the heap (vacuum once first if the Snow pile is empty)
                if SNOW.snowOf() <= 0 then burst("Vacuum") end
                burst("Shoot")
            else
                SNOW.settle(0.5)
            end
        end
    end

    -- STEP 6 lava moat. Returns "OK" | "FAIL" (deadline, no snow source) | "NONE" | "ABORT".
    local function lavaJob(job)
        local landmark, name = job.landmark, job.target
        local started = currentJobStart or os.clock()
        lastTry[name] = os.clock()
        local surf = findPath(landmark, {"Lava", "Surface"})
        if not surf or not surf:IsA("BasePart") then
            Log.dev("[Candy] lava surface missing")
            return "FAIL"
        end
        if not SNOW.getSnowblower() then
            if stepStop() then return "ABORT" end  -- F7: stop or death is not a missing tool
            Log.dev("[Candy] lava snowblower unavailable")
            return "NONE"
        end
        Log.dev("[Candy] lava start " .. name)
        local function done()
            return landmark:GetAttribute("Rescued") == true or (leftSince[name] or 0) >= started
        end
        -- F4: nearest point on the Surface EDGE to p. Also used when p is above or inside the Surface:
        -- an inside point snaps to its nearest edge, never stays in the interior.
        local function clampToSurface(p)
            local cf = surf.CFrame
            local rel = cf:PointToObjectSpace(p)
            local hx, hz = surf.Size.X / 2, surf.Size.Z / 2
            local x = math.clamp(rel.X, -hx, hx)
            local z = math.clamp(rel.Z, -hz, hz)
            if math.abs(x) < hx and math.abs(z) < hz then
                if hx - math.abs(rel.X) <= hz - math.abs(rel.Z) then
                    x = rel.X >= 0 and hx or -hx
                else
                    z = rel.Z >= 0 and hz or -hz
                end
            end
            return cf:PointToWorldSpace(Vector3.new(x, 0, z))
        end
        -- Box clamp (interior allowed): used only for aim points, which must lie ON the Surface.
        local function boxClamp(p)
            local cf = surf.CFrame
            local rel = cf:PointToObjectSpace(p)
            local half = surf.Size / 2
            return cf:PointToWorldSpace(Vector3.new(
                math.clamp(rel.X, -half.X, half.X),
                math.clamp(rel.Y, -half.Y, half.Y),
                math.clamp(rel.Z, -half.Z, half.Z)))
        end
        local function nearestPile()
            local best, bestD = nil, nil
            for _, pile in ipairs(CollectionService:GetTagged("SnowPile")) do
                if pile:IsDescendantOf(workspace) then
                    local pos = getPivotPosition(pile)
                    if pos then
                        local dd = (pos - surf.Position).Magnitude
                        if dd <= 80 and (not bestD or dd < bestD) then best, bestD = pile, dd end
                    end
                end
            end
            return best
        end
        local aimIndex = 0
        while true do
            if done() then return "OK" end
            if stepStop() then return "ABORT" end
            if SNOW.deadline() then return "FAIL" end
            -- 1. refill the Snow pile from a SnowPile (Vacuum)
            if SNOW.snowOf() < 100 then
                SNOW.setMode("Vacuum")
                local pile = nearestPile()
                if pile then
                    local pilePos = getPivotPosition(pile)
                    Log.dev("[Candy] lava refill from " .. pile.Name)
                    SNOW.standoff(pilePos, 10, surf, nil)
                    SNOW.aimHold(function() return pilePos end, 4, function()
                        return SNOW.snowOf() >= 100 or not pile:IsDescendantOf(workspace)
                    end)
                elseif SNOW.snowOf() <= 0 then
                    Log.dev("[Candy] lava no snow source")
                    return "FAIL"
                end
            end
            if stepStop() then return "ABORT" end
            -- 2. fire (Shoot) at the surface from its nearest edge, 8 studs outside
            if SNOW.snowOf() > 0 and SNOW.setMode("Shoot") then
                local hrp = candyHRP()
                if hrp then
                    local p0 = clampToSurface(hrp.Position)
                    local outward = Vector3.new(p0.X - surf.Position.X, 0, p0.Z - surf.Position.Z)
                    -- standoff keeps the stand point outside the footprint (F4); no safe point = no warp
                    if SNOW.standoff(p0, 8, surf, outward) then
                        local inward = Vector3.new(surf.Position.X - p0.X, 0, surf.Position.Z - p0.Z)
                        if inward.Magnitude > 0.1 then inward = inward.Unit else inward = Vector3.new(0, 0, -1) end
                        aimIndex = aimIndex % 3 + 1
                        local aimPos = boxClamp(p0 + inward * ({0, 4, 8})[aimIndex])
                        local standHRP = candyHRP()
                        if standHRP and (aimPos - standHRP.Position).Magnitude <= 20 then
                            Log.dev(string.format("[Candy] lava fire point %d", aimIndex))
                            SNOW.aimHold(function() return aimPos end, 3, function() return SNOW.snowOf() <= 0 end)
                        end
                    end
                end
            end
            SNOW.settle(0.3)
        end
    end

    -- STEP 7 snow-stuck reindeer (landmark found by SNOW.isCandidate). Returns "OK" | "FAIL" (deadline) | "NONE" | "ABORT".
    local function snowstuckJob(job)
        local landmark, name = job.landmark, job.target
        local started = currentJobStart or os.clock()
        lastTry[name] = os.clock()
        if not SNOW.getSnowblower() then
            if stepStop() then return "ABORT" end  -- F7: stop or death is not a missing tool
            Log.dev("[Candy] snowstuck snowblower unavailable")
            return "NONE"
        end
        Log.dev("[Candy] snowstuck start " .. name)
        local function done()
            return landmark:GetAttribute("Rescued") == true or (leftSince[name] or 0) >= started
        end
        local function volumeOf(inst)
            if inst:IsA("BasePart") then return inst.Size.X * inst.Size.Y * inst.Size.Z end
            if inst:IsA("Model") then
                local s = inst:GetExtentsSize()
                return s.X * s.Y * s.Z
            end
            return 0
        end
        while true do
            if done() then return "OK" end
            if stepStop() then return "ABORT" end
            if SNOW.deadline() then return "FAIL" end
            SNOW.setMode("Vacuum")
            local piles = {}
            for _, pile in ipairs(CollectionService:GetTagged("SnowPile")) do
                if pile:IsDescendantOf(landmark) then table.insert(piles, pile) end
            end
            table.sort(piles, function(a, b) return volumeOf(a) > volumeOf(b) end)
            if #piles == 0 then
                Log.dev("[Candy] snowstuck no SnowPile left in " .. name)
                SNOW.settle(1)
            end
            for _, pile in ipairs(piles) do
                if stepStop() or done() then break end
                if pile:IsDescendantOf(landmark) then
                    local pos = getPivotPosition(pile)
                    if pos then
                        SNOW.standoff(pos, 10, nil, nil)
                        SNOW.aimHold(function() return pos end, 4, function()
                            return done() or not pile:IsDescendantOf(landmark)
                        end)
                    end
                end
            end
        end
    end

    -- STEP 8 ice race. Returns "OK" (LapsComplete or Rescued), "FAIL" (laps/deadline), "NONE" (path unknown), "ABORT".
    local function raceJob(job)
        local landmark, name = job.landmark, job.target
        lastTry[name] = os.clock()
        local functional = landmark:FindFirstChild("Functional")
        if not functional then
            Log.dev("[Candy] race Functional folder missing")
            return "FAIL"
        end
        -- 1. discovery: log the children of Functional with their attributes, once per session
        if not SNOW.raceLogged then
            SNOW.raceLogged = true
            for _, child in ipairs(functional:GetChildren()) do
                local parts = {}
                for key, value in pairs(child:GetAttributes()) do
                    table.insert(parts, key .. "=" .. tostring(value))
                end
                Log.dev(string.format("[Candy] race child %s [%s] %s", child.Name, child.ClassName, table.concat(parts, ", ")))
            end
        end
        local function lapsDone()
            if landmark:GetAttribute("Rescued") == true or functional:GetAttribute("LapsComplete") == true then return true end
            local flag = functional:FindFirstChild("LapsComplete")
            return flag ~= nil and flag:IsA("BoolValue") and flag.Value == true
        end
        Log.dev("[Candy] race start " .. name)
        -- C1: no referee talk. The laps start after the warp to the first waypoint (below).
        if stepStop() then return "ABORT" end
        -- 3. path: (A) >= 4 Ice/Glacier parts sorted by angle, (B) fixed log path if the landmark sits there, else (C) NONE
        local ice = {}
        for _, d in ipairs(landmark:GetDescendants()) do
            if d:IsA("BasePart") and (d.Name == "Ice" or d.Material == Enum.Material.Ice or d.Material == Enum.Material.Glacier) then
                table.insert(ice, d)
            end
        end
        local waypoints = {}
        if #ice >= 4 then
            local cx, cz = 0, 0
            for _, p in ipairs(ice) do
                cx += p.Position.X
                cz += p.Position.Z
            end
            cx /= #ice
            cz /= #ice
            table.sort(ice, function(a, b)
                return math.atan2(a.Position.Z - cz, a.Position.X - cx) < math.atan2(b.Position.Z - cz, b.Position.X - cx)
            end)
            for _, p in ipairs(ice) do table.insert(waypoints, p.Position) end
            Log.dev(string.format("[Candy] race path ice parts n=%d", #ice))
        else
            local okBox, boxCF = pcall(function() return (landmark:GetBoundingBox()) end)
            local c = okBox and boxCF and boxCF.Position
            if c and math.sqrt((c.X + 618) ^ 2 + (c.Z + 223) ^ 2) <= 40 then
                for _, w in ipairs(RACE_WAYPOINTS) do table.insert(waypoints, Vector3.new(w[1], 10, w[2])) end
                Log.dev("[Candy] race path log waypoints n=14")
            else
                local okPivot, pivot = pcall(function() return landmark:GetPivot().Position end)
                Log.dev("[Candy] race path unknown pivot=" .. (okPivot and tostring(pivot) or "?"))
                return "NONE"
            end
        end
        -- C1: warp to the first waypoint of the built path, then drive the laps
        local raceHRP = candyHRP()
        if not raceHRP then return "ABORT" end
        raceHRP.CFrame = CFrame.new(waypoints[1] + Vector3.new(0, 3, 0))
        raceHRP.AssemblyLinearVelocity = Vector3.zero
        task.wait(0.2)
        -- 4-5. drive the path with MoveTo (3 s per waypoint, then warps), up to 6 laps
        local MAX_LAPS = 6
        for lap = 1, MAX_LAPS do
            for _, wp in ipairs(waypoints) do
                if lapsDone() then return "OK" end
                if stepStop() then return "ABORT" end
                if SNOW.deadline() then return "FAIL" end
                SNOW.walkTo(wp, 3, nil)
                if stepStop() then return "ABORT" end
            end
            Log.dev(string.format("[Candy] race lap %d/%d", lap, MAX_LAPS))
        end
        if lapsDone() then return "OK" end
        return "FAIL"
    end

    local function runCandyJob(job)
        if job.kind == "candy" then return collectCandy(job) end
        if job.kind == "present" then return presentJob(job) end
        if job.kind == "feed" then return feedJob(job) end
        if job.kind == "lights" then return lightsJob(job) end
        if job.kind == "balance" then return balanceJob(job) end
        if job.kind == "lava" then return lavaJob(job) end
        if job.kind == "snowstuck" then return snowstuckJob(job) end
        if job.kind == "race" then return raceJob(job) end
        return "NONE"
    end

    local function doOneCandyJob(job)
        if not TaskLock.tryAcquire("Candy") then return end
        local budgets = {candy = 12, present = 15, feed = 28, lights = 35, balance = 60, lava = 60, snowstuck = 45, race = 90}
        -- R4: one clock reading. readAt is taken right before the remaining-time call, so
        -- gateOpenTime = readAt + remaining and jobStart = readAt use the same instant.
        local readAt = os.clock()
        local timeOk, remaining = pcall(getStrongholdTimeRemaining)
        if not timeOk or type(remaining) ~= "number" then
            Log.dev("[Candy] gate time read failed")
            TaskLock.release("Candy")
            return
        end
        if remaining - math.max(Config.CandyJobBudget or 20, budgets[job.kind] or 0) < 5 then
            TaskLock.release("Candy")
            return
        end
        -- F-02: deadline = min(jobStart + kindBudget, gateOpenTime - CandyStopMargin)
        local jobStart = readAt
        local gateOpenTime = readAt + remaining
        currentJobStart = jobStart
        currentDeadline = math.min(jobStart + (budgets[job.kind] or 20),
            gateOpenTime - (Config.CandyStopMargin or 25))
        jobRunning = true   -- R5: stop() waits only while this is true
        local hrp, home
        local beforeCandy = candyCanesCount()
        local runOk, verdict = pcall(function()
            local humanoid
            hrp, humanoid = candyHRP()
            if not (hrp and humanoid) then return "ABORT" end
            home = strongholdFloorPos or hrp.Position
            return runCandyJob(job)
        end)
        unpinCharacter("Candy")  -- C3: backstop, the job never ends with a pin set
        -- Q1: classify errors. Evaluated while currentDeadline is still set, so candyShouldAbort() sees the deadline.
        if not runOk then
            local msg = tostring(verdict)
            local abortNow = CandyFarm.stopRequested or candyShouldAbort()
            if not abortNow then
                local character = LocalPlayer.Character
                local humanoid = character and character:FindFirstChildOfClass("Humanoid")
                local root = character and character:FindFirstChild("HumanoidRootPart")
                abortNow = character == nil or humanoid == nil or humanoid.Health <= 0 or root == nil
            end
            verdict = abortNow and "ABORT" or "FAIL"
            Log.dev(string.format("[Candy] job error kind=%s verdict=%s: %s", tostring(job.kind), verdict, msg))
        elseif verdict ~= "OK" and verdict ~= "FAIL" and verdict ~= "NONE" then
            verdict = "ABORT"
        end
        currentDeadline = nil
        if hrp and home then
            pcall(function()
                local liveHRP = candyHRP()
                if liveHRP then liveHRP.CFrame = CFrame.new(home) end
            end)
        end

        -- F-18: only FAIL counts against a kind; NONE and ABORT are neither success nor failure
        if verdict == "OK" then
            kindFail[job.kind] = 0
            if job.kind == "feed" or job.kind == "lights" or job.kind == "balance"
                or job.kind == "lava" or job.kind == "snowstuck" or job.kind == "race" then
                doneLandmarks[job.target] = true
            end
        elseif verdict == "FAIL" then
            kindFail[job.kind] = (kindFail[job.kind] or 0) + 1
            if kindFail[job.kind] >= 2 then
                disabledKinds[job.kind] = true
                Log.err("[Candy] disabled kind=" .. tostring(job.kind), "2 consecutive failures")
            end
        end
        Log.dev(string.format("[Candy] job kind=%s target=%s result=%s CandyCanesDelta=%d",
            tostring(job.kind), tostring(job.target), verdict, candyCanesCount() - beforeCandy))
        currentJobStart = nil
        jobRunning = false
        TaskLock.release("Candy")
    end

    -- ============================================
    -- AUTO COINS: collect Coin Stacks in workspace.Items wherever they are.
    -- 1. the game's own helper Client.InteractionHandler.CheckCollectCurrency(coin, "ItemBag")
    -- 2. then proximity prompts and firetouchinterest
    -- 3. warp fallback only when no candy job runs, TaskLock and DragLock are free, and at most 2 warps per coin.
    --    The warp always returns to the saved CFrame.
    -- Runs every 1 s, independent of Config.CandyFarm. Config.AutoCoins = false disables it.
    -- ============================================
    -- F5: module-level stop flag for the coin worker. No script unload/shutdown signal exists, so nothing sets it
    -- yet; the worker also exits when a newer run of this script bumps _G.CoinFarmRun.
    local CoinFarm = {stop = false}
    do
        local helper = nil
        local helperRetryAt = 0
        local helperLogged = false
        local lastErrLog = 0
        local lastSummary = os.clock()
        local stats = {collected = 0, failed = 0, helper = 0, warp = 0, pull = 0}
        local attemptAt = setmetatable({}, {__mode = "k"})   -- next helper attempt per coin
        local blockedUntil = setmetatable({}, {__mode = "k"}) -- coin skipped for warps until this time
        local warpTries = setmetatable({}, {__mode = "k"})
        local pullTries = setmetatable({}, {__mode = "k"})   -- C2: game pulls per coin (max 2 before a warp)

        local function logErr(msg)
            if os.clock() - lastErrLog >= 30 then
                lastErrLog = os.clock()
                Log.dev("[Candy] coins error: " .. msg)
            end
        end

        -- Looks up the game's helper once; retries every 10 s until it exists. Logs the first failure only.
        local function resolveHelper()
            if helper then return helper end
            if os.clock() < helperRetryAt then return nil end
            helperRetryAt = os.clock() + 10
            local ok, result = pcall(function()
                return require(LocalPlayer.PlayerScripts.Client).InteractionHandler.CheckCollectCurrency
            end)
            if ok and type(result) == "function" then
                helper = result
                Log.dev("[Candy] coins helper available")
            elseif not helperLogged then
                helperLogged = true
                Log.dev("[Candy] coins helper unavailable: " .. tostring(result))
            end
            return helper
        end

        local function coinGone(coin, itemsFolder)
            return coin.Parent == nil or not coin:IsDescendantOf(itemsFolder)
        end

        local function waitGone(coin, itemsFolder, seconds)
            local t0 = os.clock()
            repeat task.wait(0.1) until coinGone(coin, itemsFolder) or os.clock() - t0 >= seconds
            return coinGone(coin, itemsFolder)
        end

        -- C2: after the game pull the coin is next to the HRP. Calls the helper again, then the prompt or touch.
        local function collectNear(coin)
            local h = resolveHelper()
            if h then
                stats.helper += 1
                pcall(h, coin, "ItemBag")
            end
            local prompt = coin:FindFirstChildWhichIsA("ProximityPrompt", true)
            if prompt and fireproximityprompt then pcall(fireproximityprompt, prompt) end
            local part = coin:IsA("BasePart") and coin or coin:FindFirstChildWhichIsA("BasePart", true)
            local root = candyHRP()
            if part and root and part:FindFirstChild("TouchInterest") and firetouchinterest then
                pcall(firetouchinterest, root, part, 0)
                pcall(firetouchinterest, root, part, 1)
            end
        end

        -- F3: warps next to the coin, tries the prompt and touch, then always warps back.
        -- TaskLock and DragLock are taken with non-blocking tryAcquire for the whole warp and released after the
        -- warp-back on every path. A candy job starts only through TaskLock.tryAcquire("Candy"), so it cannot
        -- overlap. Returns true only when a warp ran.
        local function tryWarp(coin)
            if not TaskLock.tryAcquire("Coin") then return false end
            if not DragLock.tryAcquire("Coin") then
                TaskLock.release("Coin")
                return false
            end
            if jobRunning then
                DragLock.release("Coin")
                TaskLock.release("Coin")
                return false
            end
            local savedCF = nil
            local ok, err = pcall(function()
                local hrp = candyHRP()
                local pos = getPivotPosition(coin)
                if not hrp or not pos then error("no character or coin position") end
                savedCF = hrp.CFrame
                hrp.CFrame = CFrame.new(pos + Vector3.new(0, 2, 0))
                pinCharacter(hrp.CFrame, "Coin")  -- C3: hold the coin spot until warp-back
                task.wait(0.2)
                local h = resolveHelper()
                if h then pcall(h, coin, "ItemBag") end
                local prompt = coin:FindFirstChildWhichIsA("ProximityPrompt", true)
                if prompt and fireproximityprompt then pcall(fireproximityprompt, prompt) end
                local part = coin:IsA("BasePart") and coin or coin:FindFirstChildWhichIsA("BasePart", true)
                local root = candyHRP()
                if part and root and part:FindFirstChild("TouchInterest") and firetouchinterest then
                    pcall(firetouchinterest, root, part, 0)
                    pcall(firetouchinterest, root, part, 1)
                end
                task.wait(1)
            end)
            unpinCharacter("Coin")  -- C3: release the pin before the warp-back
            -- always warp back, then release
            pcall(function()
                local root = candyHRP()
                if root and savedCF then root.CFrame = savedCF end
            end)
            DragLock.release("Coin")
            TaskLock.release("Coin")
            if not ok then logErr("warp " .. tostring(err)) end
            return true
        end

        local function coinPass()
            if Config.AutoCoins == false then return end
            local character = LocalPlayer.Character
            if not character or not character:FindFirstChild("HumanoidRootPart") then return end
            local itemsFolder = workspace:FindFirstChild("Items")
            if not itemsFolder then return end
            local now = os.clock()
            for _, item in ipairs(itemsFolder:GetChildren()) do
                local isCoin = item.Name == "Coin Stack" or item:GetAttribute("Interaction") == "Currency"
                if isCoin and (attemptAt[item] or 0) <= now and (blockedUntil[item] or 0) <= now then
                    attemptAt[item] = now + 3
                    local h = resolveHelper()
                    if h then
                        stats.helper += 1
                        local okCall, errCall = pcall(h, item, "ItemBag")
                        if not okCall then logErr("helper " .. tostring(errCall)) end
                    end
                    -- C2: pull step before the warp. Needs the game's pull, not the Stronghold window (it takes DragLock itself),
                    -- DragLock free, and fewer than 2 pulls for this coin. The pull moves the coin, not the player.
                    local canPull = type(_G.pullItem) == "function" and _G.StrongholdWaitWindow ~= true
                    if waitGone(item, itemsFolder, 1.5) then
                        stats.collected += 1
                    elseif canPull and (pullTries[item] or 0) < 2 then
                        if DragLock.tryAcquire("Coin") then
                            pullTries[item] = (pullTries[item] or 0) + 1
                            local okPull, pulled = pcall(_G.pullItem, item)
                            DragLock.release("Coin")
                            if not okPull then logErr("pull " .. tostring(pulled)) end
                            if okPull and pulled == true then
                                collectNear(item)
                                if waitGone(item, itemsFolder, 1.5) then
                                    stats.collected += 1
                                    stats.pull += 1
                                end
                            end
                        end
                    elseif Config.CoinWarpFallback ~= false and (warpTries[item] or 0) < 2 then
                        -- tryWarp takes the locks itself; when they are busy it returns false and nothing is counted
                        if tryWarp(item) then
                            warpTries[item] = (warpTries[item] or 0) + 1
                            stats.warp += 1
                            if coinGone(item, itemsFolder) then
                                stats.collected += 1
                            else
                                stats.failed += 1
                                if warpTries[item] >= 2 then blockedUntil[item] = os.clock() + 60 end
                            end
                        end
                    end
                end
            end
            if os.clock() - lastSummary >= 60 then
                lastSummary = os.clock()
                Log.dev(string.format("[Candy] coins summary collected=%d failed=%d helper=%d pull=%d warp=%d",
                    stats.collected, stats.failed, stats.helper, stats.pull, stats.warp))
            end
        end

        -- F5: the worker exits when CoinFarm.stop is set or a newer run of the script has started.
        -- While Config.AutoCoins is false it only checks once every 5 s.
        _G.CoinFarmRun = (_G.CoinFarmRun or 0) + 1
        local myRun = _G.CoinFarmRun
        task.spawn(function()
            while not CoinFarm.stop and _G.CoinFarmRun == myRun do
                if Config.AutoCoins == false then
                    task.wait(5)
                else
                    local okPass, errPass = pcall(coinPass)
                    if not okPass then logErr("pass " .. tostring(errPass)) end
                    task.wait(1)
                end
            end
            Log.dev("[Candy] coins worker stopped")
        end)
    end

    function CandyFarm.start()
        if not Config.CandyFarm or CandyFarm.running then return end
        CandyFarm.running = true
        CandyFarm.stopRequested = false
        task.spawn(function()
            while _G.StrongholdWaitWindow and not CandyFarm.stopRequested do
                pcall(function()
                    if candyCanWork() then
                        local jobs = findCandyJobs()
                        if jobs[1] then doOneCandyJob(jobs[1]) end
                    end
                end)
                task.wait(0.5)
            end
            TaskLock.release("Candy")
            CandyFarm.running = false
        end)
    end

    -- F-19: set the abort flag, wait at most 2 s for the running job to return (jobs check the flag
    -- between steps), then warp home.
    -- R5: waits only while a job is actually running (jobRunning). With no job, it returns at once.
    function CandyFarm.stop(timeout)
        CandyFarm.stopRequested = true
        local wasRunning = CandyFarm.running
        local t0 = os.clock()
        local cap = math.min(timeout or 2, 2)
        while jobRunning and os.clock() - t0 < cap do task.wait(0.1) end
        if jobRunning then
            Log.err("[Candy] stop timeout", "forcing return to wait position")
        end
        if wasRunning then
            local hrp = candyHRP()
            if strongholdFloorPos and hrp then
                pcall(function() hrp.CFrame = CFrame.new(strongholdFloorPos) end)
            end
        end
        TaskLock.release("Candy")
    end
end

-- ============================================
-- STEP 4: Wait for Stronghold to Open
-- ============================================

-- ============================================
-- Vampire implementation is provided by Module_Vampire.lua.

-- Alien Scientist implementation is provided by Module_Alien.lua.

-- Big Game Hunter implementation is provided by Module_BGH.lua.

-- VAMPIRE: เริ่ม NightLoop ทันทีหลังวาร์ปมา Stronghold Floor (ไม่รอ Stronghold เปิด)
-- ALIEN SCIENTIST: เช่นเดียวกัน - ฟาร์ม Dissolves จนกว่า Cultist จะ spawn
-- BIG GAME HUNTER: เช่นเดียวกัน - ตี Wolf/Pelt mobs จนกว่า Cultist จะ spawn
-- ============================================
if isVampire and not Vampire.isAllQuestDone() then
    Vampire.runBackground()
elseif isAlienScientist and not isAlienScientistAllQuestDone() then
    Alien.runBackground()
elseif BGH.isBigGameHunter and not BGH.isBigGameHunterAllQuestDone() then
    BGH.runBackground()
elseif Woodsman.isWoodsman and not Woodsman.isAllQuestDone() then
    -- Woodsman: ลำดับ WoodsmanAxeKills > CutTree (ทำได้ทั้งวัน ไม่รอกลางคืน)
    Woodsman.runBackground()
elseif Necromancer.isNecromancer and not Necromancer.isAllQuestDone() then
    -- Necromancer: เก็บ soul + ชุบศพ (ทำงานคู่กับ Stronghold fight loop)
    Necromancer.runBackground()
elseif _G.WSM_Witch.isWitch and not _G.WSM_Witch.isAllQuestDone() then
    -- Witch: throw the Witch Potion for the HitPotion quest (outside farm + Stronghold fight)
    _G.WSM_Witch.runBackground()
elseif _G.WSM_GhostRanger.isGhostRanger and not _G.WSM_GhostRanger.isAllQuestDone() then
    -- Ghost Ranger: shoot the Ghost Crossbow for the GhostCrossbowHits quest (outside farm + Stronghold fight)
    _G.WSM_GhostRanger.runBackground()
elseif _G.WSM_Assassin.isAssassin and not _G.WSM_Assassin.isAllQuestDone() then
    -- Assassin: hunt with the Katana and fly circles while waiting for the Stronghold
    _G.WSM_Assassin.runBackground()
elseif _G.WSM_Pyromaniac.isPyromaniac and not _G.WSM_Pyromaniac.isAllQuestDone() then
    -- Pyromaniac: zero the HP, then one Flamethrower shot for the EnemyKillsWithFire quest (outside farm + Stronghold fight)
    _G.WSM_Pyromaniac.runBackground()
elseif _G.WSM_Gunslinger.isGunslinger and not _G.WSM_Gunslinger.isAllQuestDone() then
    -- Gunslinger: zero the HP, then one Trusty Revolver shot for the TrustyRevolverKills quest (outside farm + Stronghold fight)
    _G.WSM_Gunslinger.runBackground()
end

Log.dev("\n[Step 4] Waiting for Stronghold to open...")
updateStatus("Waiting for Stronghold...")

_G.StrongholdWaitWindow = true
CandyFarm.start()
while true do
    -- F-08: a runtime error in this body must not kill the wait loop; the candy farm is stopped
    -- and the loop keeps waiting for the gate.
    local stepOk, isOpen = pcall(function()
        local remaining = getStrongholdTimeRemaining()

        if not remaining then
            updateStatus("Stronghold Timer Not Found...")
            task.wait(1)
        elseif remaining <= 0 then
            Log.dev("✅ Stronghold is OPEN!")
            updateStatus("✅ Stronghold Open!")
            return true
        else
            local minutes = math.floor(remaining / 60)
            local seconds = math.floor(remaining % 60)
            updateStatus(string.format("Stronghold: %02d:%02d", minutes, seconds))
            task.wait(1)
        end
        return false
    end)
    if not stepOk then
        _G.StrongholdWaitWindow = false
        CandyFarm.stop()
        Log.dev("[Candy] step4 error: " .. tostring(isOpen))
        task.wait(1)
    elseif isOpen then
        break
    end
end

_G.StrongholdWaitWindow = false
CandyFarm.stop(10)

-- ============================================
-- WOODSMAN FARM LOOPS — โหลดจาก Module_Woodsman.lua
-- ============================================

-- ============================================
-- STEP 5: Warp to Wave1 TriggerZone
-- ============================================

Log.dev("\n[Step 5] Warping to Wave1 TriggerZone...")
updateStatus("Warping to TriggerZone...")

-- (โล่ Stronghold แบบเดิมถูกยกเลิก - ใช้ GLOBAL SHIELD แบบ weld ติดตัว
--  ที่สร้างไว้ตอนต้นสคริปต์แทน ซึ่งเปิดตลอดและตามตัวทันทีทุก FPS)

-- ล็อคตัวไม่ให้ตกตลอดเวลา (ดึง character สดทุก tick กัน respawn)
local function getLiveParts()
    local char = LocalPlayer.Character
    if not char or not char.Parent then return nil, nil end
    return char:FindFirstChild("HumanoidRootPart"), char:FindFirstChildOfClass("Humanoid")
end

local warpToTriggerZone -- [locals-reduce P3-10] declared here, assigned inside the block below
do -- [locals-reduce P3-10] scoped block start
local triggerZone = retryUntil("find Wave1 TriggerZone", function()
    local functional = getStrongholdFunctional()
    local tz = functional
        and functional:FindFirstChild("EnemyWaves12")
        and functional.EnemyWaves12:FindFirstChild("Wave1")
        and functional.EnemyWaves12.Wave1:FindFirstChild("TriggerZone")
    if tz and tz:IsA("BasePart") then return tz end

    -- Not found: the Stronghold is probably not streamed in because the player is far away
    -- (Witch / Ghost Ranger / Assassin farm outside while waiting). Go back so it loads again.
    local hrp = getLiveParts()
    if hrp and finalGateBasePos and (hrp.Position - finalGateBasePos).Magnitude > 150 then
        Log.dev("[Step 5] TriggerZone not loaded - returning to the Stronghold")
        hrp.CFrame = CFrame.new(finalGateBasePos + Vector3.new(0, airHeight, 0))
        if platform and platform.Parent then
            platform.Position = hrp.Position - Vector3.new(0, 3, 0)
        end
    end
    return nil
end, 0.5)

local tzPos = triggerZone.Position - Vector3.new(0, 3, 0)
strongholdFloorPos = tzPos

if platform and platform.Parent then
    platform.Size = Vector3.new(16, 1, 16)
    platform.Position = tzPos - Vector3.new(0, 4, 0)
end

local tzWaitPos = tzPos + Vector3.new(0, 3, 0) -- วาร์ปสูงกว่า TriggerZone 3 studs ตอนรอมอนเกิด ให้ตกลงมาโดน TriggerZone จริงๆ

function warpToTriggerZone()
    local hrp = getLiveParts()
    if hrp then
        hrp.CFrame = CFrame.new(tzWaitPos)
    end
end

warpToTriggerZone()
task.wait(0.3)
Log.dev(string.format("✅ Warped to Wave1 TriggerZone: %.1f, %.1f, %.1f", tzPos.X, tzPos.Y, tzPos.Z))
end -- [locals-reduce P3-10] scoped block end

-- Equip Old Sack เพื่อ trigger TriggerZone แล้วกลับไปใช้ axe เดิม
do
    local inv = LocalPlayer:FindFirstChild("Inventory")
    local oldSack = inv and inv:FindFirstChild("Old Sack")
    if oldSack then
        Client.InventoryHandler.RequestEquipItem(oldSack)
        task.wait(0.5)
    end
    Client.InventoryHandler.RequestEquipItem(bestAxeCombat)
end


-- รอมอนเกิด: ถ้าไม่เกิดภายในเวลาที่กำหนด ให้วาร์ปไป Floor แล้ววาร์ปกลับ TriggerZone ใหม่ วนจนกว่ามอนจะเกิด
do
    local floorCenter = getFloorInfo()
    local floorPos = floorCenter and (floorCenter + Vector3.new(0, 10, 0))

    local function anyCultistSpawned()
        local chars = workspace:FindFirstChild("Characters")
        if not chars then return false end
        for _, c in ipairs(chars:GetChildren()) do
            -- เช็คจาก attribute StrongholdEnemy บนโมเดล (ไม่ใช้ชื่อ/ตำแหน่งแล้ว)
            if isStrongholdEnemy(c) and c:FindFirstChildOfClass("Humanoid") then
                return true
            end
        end
        return false
    end

    local waited = 0
    local WAIT_STEP = 0.2
    local SPAWN_TIMEOUT = 8 -- วิ ที่รอมอนเกิดก่อนจะวาร์ปไป Floor แล้ววาร์ปกลับ

    while not anyCultistSpawned() do
        task.wait(WAIT_STEP)
        waited += WAIT_STEP

        if waited >= SPAWN_TIMEOUT then
            Log.dev("[Step 5] Cultist not spawned - warping to Floor then back to TriggerZone")
            updateStatus("Re-warp waiting for spawn...")

            if floorPos then
                local hrp = getLiveParts()
                if hrp then
                    hrp.CFrame = CFrame.new(floorPos)
                end
                task.wait(0.3)
            end

            warpToTriggerZone()
            waited = 0
        end
    end

    Log.dev("✅ Cultist spawned!")
end

-- ============================================
-- STEP 6-8: Stronghold flow (loaded separately to avoid local-register overflow)
-- ============================================
local Stronghold = loadClassModule("Module_Stronghold.lua", "isStronghold")
local strongholdContext = {
    LocalPlayer = LocalPlayer,
    ReplicatedStorage = ReplicatedStorage,
    RunService = RunService,
    Client = Client,
    Event = Event,
    ownerId = ownerId,
    Config = Config,
    CLASS_QUESTS = CLASS_QUESTS,
    classStatCache = classStatCache,
    bestAxeCombat = bestAxeCombat,
    axe = axe,
    vampireScythe = vampireScythe,
    cannonTool = cannonTool,
    useCannon = useCannon,
    isVampire = isVampire,
    isAlienScientist = isAlienScientist,
    isAlienScientistAllQuestDone = isAlienScientistAllQuestDone,
    isVampireAllQuestDone = isVampireAllQuestDone,
    Vampire = Vampire,
    Alien = Alien,
    BGH = BGH,
    Woodsman = Woodsman,
    firePos = firePos,
    platform = platform,
    strongholdFloorPos = strongholdFloorPos,
    finalGateBasePos = finalGateBasePos,
    destroyShield = destroyShield,
    retryUntil = retryUntil,
    updateStatus = updateStatus,
    forceTeleportLobby = forceTeleportLobby,
    sendHorstDescription = sendHorstDescription,
    checkDiamondsGoalAndSendDone = checkDiamondsGoalAndSendDone,
    getLiveParts = getLiveParts,
    getStrongholdTimeRemaining = getStrongholdTimeRemaining,
    getFloorInfo = getFloorInfo,
    warpToTriggerZone = warpToTriggerZone,
    warpToStrongholdFloor = warpToStrongholdFloor,
    isStrongholdEnemy = isStrongholdEnemy,
    zeroEnemyHealth = zeroEnemyHealth,
}

do -- [locals-reduce P1-07] scoped block start
local ok, err = pcall(function() Stronghold.run(strongholdContext) end)
if not ok then
    Log.err("[Stronghold] module failed: " .. tostring(err), "the Stronghold flow is stopped")
end
end -- [locals-reduce P1-07] scoped block end
_G.WSM_StrongholdRound = false -- never leave Module_Witch waiting for a round that is over
