-- VXNQR tool body (served in parts by the Worker). The loader has already checked the licence and has
-- already opened the UI library, so this chunk never boots a window and never re-fetches itself.
-- It runs as its own chunk, therefore everything the loader kept in locals (services, the library,
-- notify, T/O, the licence, the API base) is pulled back in through the context table it publishes.
--[[VXNQR]]--
local CTX = (function()
	local e = (getgenv and getgenv()) or _G
	return (e and e.VXNQR_CTX) or {}
end)()

local function svc(name) return game:GetService(name) end

Players          = CTX.Players or svc("Players")
RunService       = CTX.RunService or svc("RunService")
UserInputService = CTX.UserInputService or svc("UserInputService")
Workspace        = CTX.Workspace or svc("Workspace")
Lighting         = CTX.Lighting or svc("Lighting")
HttpService      = CTX.HttpService or svc("HttpService")
VirtualUser      = CTX.VirtualUser or svc("VirtualUser")
env              = (getgenv and getgenv()) or _G
LocalPlayer      = CTX.Player or Players.LocalPlayer
Library          = CTX.Library or Library
notify           = CTX.notify or notify or function() end
T                = CTX.T or function(idx) local t = Library.Toggles[idx]; return t ~= nil and t.Value == true end
O                = CTX.O or function(idx) local o = Library.Options[idx]; if o then return o.Value end end
local okVIM, vim = pcall(game.GetService, game, "VirtualInputManager")
VIM              = okVIM and vim or nil
CAP              = {
	hooks   = type(hookmetamethod) == "function" and type(getnamecallmethod) == "function" and type(checkcaller) == "function",
	drawing = type(Drawing) == "table" and type(Drawing.new) == "function",
	click   = type(mouse1press) == "function" and type(mouse1release) == "function",
	moveRel = type(mousemoverel) == "function",
	files   = type(writefile) == "function" and type(readfile) == "function" and type(isfile) == "function",
}
CAP.fire = CAP.click or VIM ~= nil
copyLink         = CTX.copyLink or function() return false end
createKeyWindow  = CTX.createKeyWindow or function() end
clearLicense     = CTX.clearLicense or function() LICENSE = "" end
LICENSE          = CTX.license or LICENSE or ""
API              = CTX.api or API or "https://vxnqr-keys.sub2unlock.workers.dev"
INSTALL_URL      = CTX.install or INSTALL_URL or "https://raw.githubusercontent.com/verseplayzxd-droid/VXNQR/main/VXNQR_Rivals.lua"
PANEL            = CTX.panel or PANEL or API
DISCORD_URL      = CTX.discord or DISCORD_URL or "https://discord.gg/993fkPEpTU"

-- Reads the aim key straight from UserInputService. A KeyPicker can miss a click Rivals marks as
-- processed (right-click is ADS there), so mouse buttons are polled live and every other key falls back
-- to the picker's own state. This used to live in the loader; the body is its own chunk now, so it has
-- to carry its own copy or aimStep dies on a nil call every frame.
local MOUSE_KEYS = {
	MB1 = Enum.UserInputType.MouseButton1,
	MB2 = Enum.UserInputType.MouseButton2,
	MB3 = Enum.UserInputType.MouseButton3,
}
local function keyDown(idx)
	local o = Library and Library.Options and Library.Options[idx]
	if not o then return false end
	local key = o.Value
	local mouseType = MOUSE_KEYS[tostring(key)]
	if mouseType then return UserInputService:IsMouseButtonPressed(mouseType) end
	if typeof(key) == "EnumItem" and key.EnumType == Enum.KeyCode then return UserInputService:IsKeyDown(key) end
	local ok, state = pcall(function() return o:GetState() end)
	return ok and state == true
end

-- Own lifetime state: the loader's `alive` is a local it cannot share, and the loader's `connections`
-- table is not visible here either, so unload has to disconnect what this chunk bound itself.
alive = true
connections = {}
cleanups = {}
connect = function(signal, fn)
	local ok, c = pcall(function() return signal:Connect(fn) end)
	if not ok then ok, c = pcall(function() return signal.connect(signal, fn) end) end
	if ok and c then connections[#connections + 1] = c end
	return c
end

notify("VXNQR", "License valid. RightShift opens the menu.")

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------
local function getHum() local c = LocalPlayer.Character; return c and c:FindFirstChildOfClass("Humanoid") end
local function getRoot() local c = LocalPlayer.Character; return c and c:FindFirstChild("HumanoidRootPart") end

local guiHost = (function()
	if type(gethui) == "function" then local ok, h = pcall(gethui); if ok and h then return h end end
	local ok, core = pcall(game.GetService, game, "CoreGui")
	return ok and core or nil
end)()

local function safeParent(inst)
	if guiHost then
		local ok = pcall(function() inst.Parent = guiHost end)
		if ok and inst.Parent == guiHost then return end
	end
	inst.Parent = LocalPlayer:WaitForChild("PlayerGui")
end

local weakK = { __mode = "k" }

local function angDiff(a, b)
	return math.atan2(math.sin(a - b), math.cos(a - b))
end

--------------------------------------------------------------------------------
-- Team state
--------------------------------------------------------------------------------
local teamCache   = setmetatable({}, weakK)
local verdict     = setmetatable({}, weakK)
local proof       = setmetatable({}, weakK)
local spawnVote   = setmetatable({}, weakK)
local customNames = {}
local listActive  = false
local mode        = "Auto"
local voteArmed   = 0
local prioMode    = "Nearest"

local function normalise(s) return (tostring(s or ""):gsub("%s+", ""):lower()) end
local function teamKey(plr)
	local t = plr.Team
	return t and (t.Name .. "|" .. tostring(t.TeamColor)) or nil
end

local function clearVotes()
	table.clear(teamCache)
	table.clear(spawnVote)
	table.clear(verdict)
	Target = nil
end

local function armVote(seconds) voteArmed = seconds or 6 end

local function refreshCustomNames()
	customNames = {}
	for name in tostring(O("TeamList") or ""):gmatch("[^,;%s]+") do
		local cn = normalise(name)
		if cn ~= "" then customNames[#customNames + 1] = cn end
	end
	listActive = #customNames > 0
end

local function listMatch(plr)
	if not listActive then return false end
	local dn = normalise(plr.DisplayName)
	for _, v in ipairs(customNames) do if v ~= "" and v == dn then return true end end
	return false
end

local function attributeTeammate(plr)
	local attr = O("TeamAttr")
	if type(attr) ~= "string" or attr == "" then return nil end
	local a, mine = plr:GetAttribute(attr), LocalPlayer:GetAttribute(attr)
	if a ~= nil and mine ~= nil then return a == mine end
	return nil
end

--------------------------------------------------------------------------------
-- Spawn vote
--------------------------------------------------------------------------------
local function takeSpawnVote(plr)
	if plr == LocalPlayer then return nil end
	if mode ~= "Auto" and mode ~= "Spawn only" then return nil end
	local decided = spawnVote[plr]
	if decided ~= nil then return decided end
	if voteArmed <= 0 then return nil end
	local root = getRoot()
	local pr = plr.Character and plr.Character:FindFirstChild("HumanoidRootPart")
	if not root or not pr then
		verdict[plr] = "no position yet"
		return nil
	end
	local d = (pr.Position - root.Position).Magnitude
	local radius = O("SpawnRadius") or 45
	if d > 400 then
		verdict[plr] = ("far %.0f, pending"):format(d)
		return nil
	end
	local v = d <= radius
	spawnVote[plr] = v
	verdict[plr] = ("spawn %.0f vs %.0f"):format(d, radius)
	teamCache[plr] = v
	return v
end

local function isTeammate(plr)
	if plr == LocalPlayer then return false end
	local hit = teamCache[plr]
	if hit ~= nil then return hit end
	local res, why = nil, nil

	if listMatch(plr) then
		res, why = true, "custom list"
	elseif mode == "Off" then
		res, why = false, "off"
	elseif mode == "Team only" then
		local mt = teamKey(LocalPlayer)
		if mt and teamKey(plr) == mt then res, why = true, "Player.Team" end
	elseif mode == "Attribute" then
		local v = attributeTeammate(plr)
		if v ~= nil then res, why = v, "attribute" end
	else
		local mt = teamKey(LocalPlayer)
		if mt and teamKey(plr) == mt then res, why = true, "Player.Team" end
		if res == nil then
			local v = spawnVote[plr]
			if v ~= nil then res, why = v, verdict[plr] or "spawn vote" end
		end
		if res == nil then
			local p = proof[plr]
			if p and p.t >= 2 then res, why = true, ("health proof x%d"):format(p.t) end
		end
	end

	if res == nil then res = false end
	if why == nil then why = verdict[plr] or "unknown" end
	teamCache[plr] = res
	verdict[plr] = why
	return res
end

--------------------------------------------------------------------------------
-- Spawn point memory (a player that spawned far away from us is never a teammate)
--------------------------------------------------------------------------------
local mySpawn
local function rememberSpawn(char)
	local root = char and char:WaitForChild("HumanoidRootPart", 5)
	if root then mySpawn = root.Position end
end
connect(LocalPlayer.CharacterAdded, rememberSpawn)
if LocalPlayer.Character then rememberSpawn(LocalPlayer.Character) end

-- Spawn points are only safe evidence in Auto. Under Team only / Attribute the vote is applied too,
-- because otherwise a player who silently is a teammate would be treated as an enemy.
local function spawnLeans(plr)
	if mySpawn == nil then return nil end
	if mode ~= "Auto" and mode ~= "Team only" and mode ~= "Attribute" then return nil end
	local pr = plr.Character and plr.Character:FindFirstChild("HumanoidRootPart")
	if not pr then return nil end
	local far = (O("SpawnRadius") or 45) * 3
	if (pr.Position - mySpawn).Magnitude > far then return false end
	return nil
end

--------------------------------------------------------------------------------
-- Targeting
--------------------------------------------------------------------------------
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

local function setFilter(...)
	local list = {}
	for i = 1, select("#", ...) do
		local v = select(i, ...)
		if v then list[#list + 1] = v end
	end
	rayParams.FilterDescendantsInstances = list
end

local function charParts(plr)
	local char = plr.Character
	if not char then return nil end
	local hrp = char:FindFirstChild("HumanoidRootPart")
	if not hrp then return nil end
	local hum = char:FindFirstChildOfClass("Humanoid")
	if hum and hum.Health <= 0 then return nil end
	return char, hum, hrp
end

local function isVisible(cam, part, char)
	local origin = cam.CFrame.Position
	setFilter(LocalPlayer.Character, char, cam)
	return Workspace:Raycast(origin, part.Position - origin, rayParams) == nil
end

-- Screen position the aim has to reach. With the default "Mouse" aim mode the crosshair follows
-- the cursor, so the cursor is the origin; with "Camera" mode it is the crosshair.
-- Always the real cursor: in mouse mode the camera never moves, so the cursor is the crosshair and
-- the horizontal axis is not flipped. In camera mode this keeps the FOV centred on the crosshair.
local function aimOrigin(cam)
	return UserInputService:GetMouseLocation()
end

local Target = nil
local targetSeen = 0
local lastHp, hpAt = nil, 0

local function scoreEnabled() return T("TeamCheck") and mode ~= "Off" end

local function nearestMateDist(hrp, range)
	local best = nil
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= LocalPlayer and teamCache[plr] == true then
			local r = plr.Character and plr.Character:FindFirstChild("HumanoidRootPart")
			if r then
				local d = (r.Position - hrp.Position).Magnitude
				if d <= range and (best == nil or d < best) then best = d end
			end
		end
	end
	return best
end

local function pickPart(cam, char, hrp, origin2D)
	local hitMode = O("HitPart") or "Head"
	local head = char:FindFirstChild("Head")
	local body = char:FindFirstChild("UpperTorso") or char:FindFirstChild("Torso") or hrp
	if hitMode == "Head" then return head or hrp end
	if hitMode == "Body" then return body end
	local best, bestD = hrp, math.huge
	for _, p in ipairs({ head, body, hrp }) do
		if p then
			local v = cam:WorldToViewportPoint(p.Position)
			local d = (Vector2.new(v.X, v.Y) - origin2D).Magnitude
			if v.Z > 0 and d < bestD then best, bestD = p, d end
		end
	end
	return best
end

local function candidate(cam, plr, origin2D, camPos, fov, maxDist, keepVisible, locked)
	local char, _, hrp = charParts(plr)
	if not char then return nil end
	if (hrp.Position - camPos).Magnitude > maxDist then return nil end
	local part = pickPart(cam, char, hrp, origin2D)
	local pos = part.Position + hrp.AssemblyLinearVelocity * (O("Prediction") or 0)
	local v = cam:WorldToViewportPoint(pos)
	if v.Z <= 0 then return nil end
	local sp = Vector2.new(v.X, v.Y)
	local gap = (sp - origin2D).Magnitude
	if gap > fov then return nil end
	local wall = T("WallCheck")
	local vis = true
	if wall or keepVisible == false then
		vis = isVisible(cam, part, char)
		if wall and not vis and not T("WallLock") and keepVisible ~= false then return nil end
	end
	return { plr = plr, char = char, part = part, pos = pos, screen = sp, origin = origin2D,
		dist = (hrp.Position - camPos).Magnitude, gap = gap, vis = vis }
end

-- Priority score 0..1, 1 = best. Nearest = closest, Lowest HP = lowest health, Longest = furthest.
local function priority(c, maxDist)
	if prioMode == "Lowest HP" then
		local hum = c.char:FindFirstChildOfClass("Humanoid")
		if not hum or hum.MaxHealth <= 0 then return 0 end
		return 1 - math.clamp(hum.Health / hum.MaxHealth, 0, 1)
	elseif prioMode == "Longest distance" then
		return math.clamp(c.dist / math.max(maxDist, 1), 0, 1)
	end
	return 1 - math.clamp(c.dist / math.max(maxDist, 1), 0, 1)
end

local function updateTarget(cam, locked)
	local origin2D = aimOrigin(cam)
	local fov = (O("AimFOV") or 90) * (locked and 1.6 or 1)
	local maxDist = O("MaxDistance") or 600
	local camPos = cam.CFrame.Position
	local now = os.clock()
	local retry = (O("TargetRetry") or 150) / 1000
	local prio = prioMode ~= "Nearest"
	local curPri = prio and Target and priority(Target, maxDist) or 0

	if T("StickyTarget") and Target and (now - targetSeen) < 1 then
		local fresh = candidate(cam, Target.plr, origin2D, camPos, fov * 1.4, maxDist, false, locked)
		if fresh then
			local better = fresh
			if prio then
				for _, plr in ipairs(Players:GetPlayers()) do
					if plr ~= LocalPlayer and not isTeammate(plr) then
						local c = candidate(cam, plr, origin2D, camPos, fov, maxDist, true, locked)
						if c and c.vis and priority(c, maxDist) > curPri + 0.08 then better = c; break end
					end
				end
			end
			if not isTeammate(better.plr) then
				Target = better
				targetSeen = now
				return
			end
		elseif (now - targetSeen) < retry then
			return
		end
	end

	local best, bestScore = nil, -math.huge
	local heuristic = scoreEnabled()
	local range = O("TeamProximityRange") or 60
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= LocalPlayer then
			takeSpawnVote(plr)
			if not isTeammate(plr) then
				local c = candidate(cam, plr, origin2D, camPos, fov, maxDist, true, locked)
				if c then
					local gap = c.gap
					if not c.vis then gap = gap + fov * 0.25 end
					if heuristic then
						local mate = nearestMateDist(c.part, range)
						if mate and mate <= range * 0.6 then gap = gap + fov end
					end
					local score = priority(c, maxDist) * 2 - gap / math.max(fov, 1)
					if score > bestScore then best, bestScore = c, score end
				end
			end
		end
	end
	if best then
		Target, targetSeen = best, now
	else
		Target = nil
	end
end

--------------------------------------------------------------------------------
-- Round handling
--------------------------------------------------------------------------------
local watchConns = setmetatable({}, weakK)
local function watch(plr)
	if plr == LocalPlayer then return end
	if not watchConns[plr] then
		watchConns[plr] = plr:GetPropertyChangedSignal("Team"):Connect(function()
			teamCache[plr] = nil
		end)
	end
end

local function roundReset()
	clearVotes()
	armVote(6)
end

connect(Players.PlayerAdded, function(plr)
	watch(plr)
	connect(plr.CharacterAdded, function() roundReset() end)
end)
for _, plr in ipairs(Players:GetPlayers()) do
	watch(plr)
	connect(plr.CharacterAdded, function() roundReset() end)
end
connect(LocalPlayer.CharacterAdded, function() roundReset() end)
armVote(6)
refreshCustomNames()

local function markDamage()
	local hum = getHum()
	if not hum then lastHp = nil; return end
	local now = os.clock()
	local prev, prevAt = lastHp, hpAt
	lastHp, hpAt = hum.Health, now
	if not prev or hum.Health >= prev then return end
	local root = getRoot()
	if not root then return end
	local range = O("TeamProximityRange") or 60
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= LocalPlayer then
			local pr = plr.Character and plr.Character:FindFirstChild("HumanoidRootPart")
			if pr and (pr.Position - root.Position).Magnitude <= range then
				local p = proof[plr]
				if not p then p = { t = 0, last = 0 }; proof[plr] = p end
				p.t += 1
				if prevAt > 0 and now - prevAt > 2 then p.t = 1 end
				p.last = now
				teamCache[plr] = nil
			end
		end
	end
end

local pruneAcc = 0
connect(RunService.Heartbeat, function(dt)
	markDamage()
	if voteArmed > 0 then voteArmed -= dt end
	pruneAcc += dt
	if pruneAcc < 3 then return end
	pruneAcc = 0
	local mem = O("TeamProofSeconds") or 10
	for plr, p in pairs(proof) do
		if not plr.Parent or os.clock() - p.last > mem then proof[plr] = nil end
	end
end)

--------------------------------------------------------------------------------
-- Silent aim hooks
--------------------------------------------------------------------------------
local HOOK = env.__VXNQR_RIVALS_HOOK or { installedNC = false }
env.__VXNQR_RIVALS_HOOK = HOOK
HOOK.on, HOOK.redirect = false, nil
HOOK.silentPos, HOOK.silentPart, HOOK.camPos, HOOK.firing = nil, nil, Vector3.zero, false
HOOK.chance, HOOK.minLen, HOOK.maxOrigin = 100, 100, 15
HOOK.stats = { seen = 0, passed = 0, redirected = 0 }

local function wrapC(f) return type(newcclosure) == "function" and newcclosure(f) or f end

local function installNamecallHook()
	if HOOK.installedNC then return true end
	if not CAP.hooks then return false end
	local old
	old = hookmetamethod(game, "__namecall", wrapC(function(self, ...)
		if HOOK.on then
			local method = getnamecallmethod()
			if (method == "Raycast" or method == "FindPartOnRay" or method == "FindPartOnRayWithIgnoreList"
				or method == "FindPartOnRayWithWhitelist") and self == Workspace and not checkcaller() then
				local redirect = HOOK.redirect
				if redirect then
					local args = table.pack(...)
					if redirect(method, args) then
						return old(self, table.unpack(args, 1, args.n))
					end
				end
			end
		end
		return old(self, ...)
	end))
	HOOK.installedNC = true
	return true
end

HOOK.redirect = function(method, args)
	if not HOOK.firing then return false end
	local stats = HOOK.stats
	stats.seen += 1
	local pos = HOOK.silentPos
	if not pos then return false end
	local origin, dir
	if method == "Raycast" then
		origin, dir = args[1], args[2]
		if typeof(origin) ~= "Vector3" or typeof(dir) ~= "Vector3" then return false end
	else
		local ray = args[1]
		if typeof(ray) ~= "Ray" then return false end
		origin, dir = ray.Origin, ray.Direction
	end
	local mag = dir.Magnitude
	if mag < HOOK.minLen or (origin - HOOK.camPos).Magnitude > HOOK.maxOrigin then return false end
	stats.passed += 1
	if math.random(1, 100) > HOOK.chance then return false end
	local newDir = (pos - origin).Unit * mag
	if method == "Raycast" then args[2] = newDir else args[1] = Ray.new(origin, newDir) end
	stats.redirected += 1
	return true
end

--------------------------------------------------------------------------------
-- Fire state and triggerbot
--------------------------------------------------------------------------------
local mouseHeld, autoFiring = false, false
local function refreshFiring() HOOK.firing = mouseHeld or autoFiring or T("SilentAlways") end

connect(UserInputService.InputBegan, function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 then mouseHeld = true; refreshFiring() end
end)
connect(UserInputService.InputEnded, function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 then mouseHeld = false; refreshFiring() end
end)

local function clickOnce(holdSec)
	autoFiring = true
	refreshFiring()
	if CAP.click then
		mouse1press()
		task.wait(holdSec)
		mouse1release()
	elseif VIM then
		local p = UserInputService:GetMouseLocation()
		VIM:SendMouseButtonEvent(p.X, p.Y, 0, true, game, 0)
		task.wait(holdSec)
		VIM:SendMouseButtonEvent(p.X, p.Y, 0, false, game, 0)
	end
	autoFiring = false
	refreshFiring()
end

local function ownerOf(inst)
	local cur, n = inst, 0
	while cur and cur ~= Workspace and n < 12 do
		local p = Players:GetPlayerFromCharacter(cur)
		if p then return p, cur end
		cur, n = cur.Parent, n + 1
	end
	return nil
end

local function triggerWantsFire(cam)
	if O("TriggerMode") == "Silent target in FOV" then return Target ~= nil end
	local o = aimOrigin(cam)
	local ray = cam:ViewportPointToRay(o.X, o.Y)
	setFilter(LocalPlayer.Character, cam)
	local res = Workspace:Raycast(ray.Origin, ray.Direction * 2000, rayParams)
	if not res then return false end
	local plr, char = ownerOf(res.Instance)
	if not plr or isTeammate(plr) then return false end
	local hum = char:FindFirstChildOfClass("Humanoid")
	if hum and hum.Health <= 0 then return false end
	if O("TriggerPart") == "Head only" and res.Instance.Name ~= "Head" then return false end
	return true
end

local trig = { seenAt = nil, lastShot = 0, busy = false }
connect(RunService.Heartbeat, function()
	if not T("Trigger") or trig.busy then trig.seenAt = nil; return end
	local cam = Workspace.CurrentCamera
	if not cam or Library.Toggled or UserInputService:GetFocusedTextBox() then return end
	if not triggerWantsFire(cam) then trig.seenAt = nil; return end
	local now = os.clock()
	trig.seenAt = trig.seenAt or now
	if now - trig.seenAt < (O("TriggerDelay") or 0) / 1000 then return end
	if now - trig.lastShot < (O("TriggerInterval") or 100) / 1000 then return end
	trig.lastShot, trig.busy = now, true
	task.spawn(function()
		pcall(clickOnce, (O("TriggerHold") or 40) / 1000)
		trig.busy = false
	end)
end)

--------------------------------------------------------------------------------
-- Aim step
--------------------------------------------------------------------------------
-- Mouse mode pushes the cursor onto the target and never writes the camera, so the view cannot drift.
-- Camera mode turns the view itself and ignores the cursor. Both share one smoothness curve, so the
-- same speed setting feels the same in both. A wall does not shrink the speed; the target is only
-- kept a little further in, so the crosshair rests in front of the wall instead of jittering on it.
local aimState = { active = false, gapDeg = 0, hasHold = false, lastHold = 0, alpha = 0.3, ticks = 0, mouse = Vector2.zero, cal = 1, mode = false, off = Vector2.zero }

local function aimStill0() aimState.hasHold = false end
local function aimStill()
	aimState.active, aimState.hasHold, aimState.gapDeg, aimState.ticks = false, false, 0, 0
end

local function aimStep(dt)
	if not alive then return end
	local cam = Workspace.CurrentCamera
	if not cam then Target = nil; return end
	HOOK.camPos = cam.CFrame.Position
	HOOK.chance = O("SilentChance") or 100
	HOOK.minLen = O("SilentMinLen") or 100
	HOOK.maxOrigin = O("SilentMaxOrigin") or 15
	refreshFiring()

	-- The aim runs only while the aim key (default MB2) is held. Left click alone does nothing.
	if not keyDown("AimKey") then
		updateTarget(cam)
		aimStill()
		if T("SilentAim") then
			HOOK.silentPos, HOOK.silentPart = nil, nil
		end
		return
	end

	updateTarget(cam)
	if T("SilentAim") and Target then
		HOOK.silentPos, HOOK.silentPart = Target.pos, Target.part
	else
		HOOK.silentPos, HOOK.silentPart = nil, nil
	end

	if not Target or Library.Toggled or UserInputService:GetFocusedTextBox() then
		aimStill()
		return
	end
	if not CAP.moveRel then
		aimStill()
		return
	end

	local byCamera = O("AimMode") == "Camera"
	local o = aimOrigin(cam)
	local baseCF = cam.CFrame

	-- Only sample the mouse every other frame: mousemoverel and GetMouseLocation settle at different
	-- times, and reading them in the same frame is what made the aim alternate between the old and the
	-- new position.
	aimState.ticks += 1
	if aimState.ticks % 2 == 0 then
		aimState.mouse = o
	elseif (o - aimState.mouse).Magnitude > 0.5 then
		aimState.mouse = o
	end

	local gap, mx, my = 0, 0, 0
	if byCamera then
		local look = CFrame.lookAt(baseCF.Position, Target.pos)
		local ax, ay = look:ToEulerAnglesYXZ()
		local cx, cy = baseCF:ToEulerAnglesYXZ()
		-- Angles are relative to the camera, so the aim does not depend on where the cursor sits. The
		-- real angular gap (the follow mode) feeds the deadzone, the ease and the smoothness.
		local realX, realY = math.deg(angDiff(ay, cy)), math.deg(angDiff(ax, cx))
		gap = math.sqrt(realX * realX + realY * realY)
		mx, my = realX, realY
	else
		local v = cam:WorldToViewportPoint(Target.pos)
		if v.Z <= 0 then
			aimStill()
			return
		end
		local rawX = math.clamp(v.X, 0, cam.ViewportSize.X) - aimState.mouse.X
		local rawY = math.clamp(v.Y, 0, cam.ViewportSize.Y) - aimState.mouse.Y
		mx, my = rawX * aimState.cal, rawY * aimState.cal
		gap = math.sqrt(rawX * rawX + rawY * rawY)
	end

	aimState.gapDeg, aimState.active = gap, true
	aimState.mode = byCamera
	if not CAP.fire then aimState.cal = 1 end

	local speed = O("AimSpeed") or 8
	if not Target.vis then speed = speed * 0.85 end
	local span = byCamera and 12 or 120
	local ease = math.clamp(gap / span, 0.18, 1)
	aimState.alpha = 1 - math.exp(-dt * math.max(speed * ease, 0.5))

	if T("AimDeadzone") and gap < math.max(O("AimDeadzoneSize") or 2, 0.5) then
		aimState.hasHold = false
		return
	end
	if math.abs(mx) < 1 and math.abs(my) < 1 then
		aimState.hasHold = false
		return
	end
	aimState.hasHold, aimState.lastHold = true, os.clock()
end
RunService:BindToRenderStep("VXNQR_Aim", Enum.RenderPriority.Camera.Value + 1, aimStep)
cleanups[#cleanups + 1] = function() pcall(function() RunService:UnbindFromRenderStep("VXNQR_Aim") end) end

RunService:BindToRenderStep("VXNQR_AimApply", Enum.RenderPriority.Camera.Value + 100, function()
	if not CAP.moveRel then return end
	local cam = Workspace.CurrentCamera
	if not cam or not aimState.hasHold or not aimState.active or not Target then return end
	if not keyDown("AimKey") then return end

	local a = aimState.alpha or 0.3
	if O("AimMode") == "Camera" then
		local look = CFrame.lookAt(cam.CFrame.Position, Target.pos)
		local ax, ay = look:ToEulerAnglesYXZ()
		local cx, cy = cam.CFrame:ToEulerAnglesYXZ()
		local dx, dy = angDiff(ay, cy) * a, angDiff(ax, cx) * a
		if math.abs(math.deg(dx)) < 0.01 and math.abs(math.deg(dy)) < 0.01 then return end
		-- At 60+ fps a small angular step shrinks below the float precision of CFrame.fromMatrix and the
		-- view looks frozen, so a minimum step is enforced until the aim is within 0.05 degrees.
		if aimState.gapDeg > 0.05 then
			local step = Vector2.new(math.deg(dx), math.deg(dy))
			local len = step.Magnitude
			if len < 0.02 then
				local k = 0.02 / math.max(len, 0.0001)
				dx, dy = dx * k, dy * k
			end
		end
		local turn = CFrame.Angles(0, dx, 0) * CFrame.Angles(dy, 0, 0)
		cam.CFrame = CFrame.fromMatrix(cam.CFrame.Position, turn.RightVector, turn.UpVector, turn.LookVector)
	else
		local v = cam:WorldToViewportPoint(Target.pos)
		if v.Z <= 0 then return end
		local o = aimOrigin(cam)
		local m = Vector2.new(
			math.clamp(v.X - o.X, -260, 260),
			math.clamp(v.Y - o.Y, -260, 260))
		local before = o
		local eased = m * a
		if math.abs(eased.X) < 0.4 and math.abs(eased.Y) < 0.4 then return end
		pcall(mousemoverel, eased.X, eased.Y)
		aimStill0()
		-- Optional calibration: simulated clicks make the camera stop following the cursor, so the aim
		-- would overshoot. Measure how far the camera actually moved and scale the next step by it.
		if CAP.fire then
			task.defer(function()
				local now = UserInputService:GetMouseLocation()
				local moved = (now - before).Magnitude
				if moved > 1 and m.Magnitude > 4 then
					aimState.cal = math.clamp(moved / m.Magnitude, 0.3, 3)
				end
			end)
		end
	end
end)
cleanups[#cleanups + 1] = function() pcall(function() RunService:UnbindFromRenderStep("VXNQR_AimApply") end) end

--------------------------------------------------------------------------------
-- Hitbox expander
--------------------------------------------------------------------------------
local hb = { orig = setmetatable({}, weakK), acc = 0 }
local function restoreHitboxes()
	for part, o in pairs(hb.orig) do
		if part.Parent then part.Size, part.Transparency, part.CanCollide, part.Massless = o[1], o[2], o[3], o[4] end
	end
	table.clear(hb.orig)
end
connect(RunService.Heartbeat, function(dt)
	hb.acc += dt
	if hb.acc < 0.25 then return end
	hb.acc = 0
	if not T("Hitbox") then return end
	local size = O("HitboxSize") or 8
	local name = O("HitboxPart") or "HumanoidRootPart"
	for _, plr in ipairs(Players:GetPlayers()) do
		if not isTeammate(plr) then
			local part = plr.Character and plr.Character:FindFirstChild(name)
			if part and part:IsA("BasePart") then
				if not hb.orig[part] then hb.orig[part] = { part.Size, part.Transparency, part.CanCollide, part.Massless } end
				part.Size = Vector3.new(size, size, size)
				part.Transparency, part.CanCollide, part.Massless = 0.7, false, true
			end
		end
	end
end)
cleanups[#cleanups + 1] = restoreHitboxes

--------------------------------------------------------------------------------
-- ESP and FOV circle
--------------------------------------------------------------------------------
local espFolder = Instance.new("Folder")
espFolder.Name = "VXNQR_ESP"
safeParent(espFolder)
cleanups[#cleanups + 1] = function() espFolder:Destroy() end

local fovGui = Instance.new("ScreenGui")
fovGui.Name = "VXNQR_FOV"
fovGui.ResetOnSpawn, fovGui.IgnoreGuiInset, fovGui.DisplayOrder = false, true, 50
safeParent(fovGui)
local fovCircle = Instance.new("Frame")
fovCircle.AnchorPoint, fovCircle.BackgroundTransparency, fovCircle.BorderSizePixel = Vector2.new(0.5, 0.5), 1, 0
fovCircle.Visible = false
fovCircle.Parent = fovGui
Instance.new("UICorner", fovCircle).CornerRadius = UDim.new(1, 0)
local fovStroke = Instance.new("UIStroke", fovCircle)
fovStroke.Thickness = 1
cleanups[#cleanups + 1] = function() fovGui:Destroy() end

local function newDrawing(kind, props)
	local d = Drawing.new(kind)
	d.Visible = false
	for k, v in pairs(props) do d[k] = v end
	return d
end
local function removeDrawing(d) pcall(function() if d.Remove then d:Remove() else d:Destroy() end end) end

local BONES_R15 = { { "Head", "UpperTorso" }, { "UpperTorso", "LowerTorso" }, { "UpperTorso", "LeftUpperArm" },
	{ "LeftUpperArm", "LeftLowerArm" }, { "LeftLowerArm", "LeftHand" }, { "UpperTorso", "RightUpperArm" },
	{ "RightUpperArm", "RightLowerArm" }, { "RightLowerArm", "RightHand" }, { "LowerTorso", "LeftUpperLeg" },
	{ "LeftUpperLeg", "LeftLowerLeg" }, { "LeftLowerLeg", "LeftFoot" }, { "LowerTorso", "RightUpperLeg" },
	{ "RightUpperLeg", "RightLowerLeg" }, { "RightLowerLeg", "RightFoot" } }
local BONES_R6 = { { "Head", "Torso" }, { "Torso", "Left Arm" }, { "Torso", "Right Arm" }, { "Torso", "Left Leg" },
	{ "Torso", "Right Leg" } }
local CORNERS = {}
for _, x in ipairs({ -1, 1 }) do for _, y in ipairs({ -1, 1 }) do for _, z in ipairs({ -1, 1 }) do
	CORNERS[#CORNERS + 1] = Vector3.new(x, y, z)
end end end
local DRAW_KEYS = { "boxOut", "box", "name", "dist", "hpBack", "hpBar", "tracer" }

local esp = {}

local function newEsp()
	local e = { bones = {} }
	if CAP.drawing then
		e.boxOut = newDrawing("Square", { Thickness = 3, Filled = false, Color = Color3.new(0, 0, 0), ZIndex = 1 })
		e.box = newDrawing("Square", { Thickness = 1, Filled = false, ZIndex = 2 })
		e.name = newDrawing("Text", { Size = 13, Center = true, Outline = true, ZIndex = 3 })
		e.dist = newDrawing("Text", { Size = 12, Center = true, Outline = true, ZIndex = 3 })
		e.hpBack = newDrawing("Line", { Thickness = 4, Color = Color3.new(0, 0, 0), ZIndex = 1 })
		e.hpBar = newDrawing("Line", { Thickness = 2, ZIndex = 2 })
		e.tracer = newDrawing("Line", { Thickness = 1, ZIndex = 1 })
	end
	local hl = Instance.new("Highlight")
	hl.DepthMode, hl.Enabled = Enum.HighlightDepthMode.AlwaysOnTop, false
	hl.Parent = espFolder
	e.hl = hl
	return e
end

local function hideEsp(e)
	for _, k in ipairs(DRAW_KEYS) do if e[k] then e[k].Visible = false end end
	for _, l in ipairs(e.bones) do l.Visible = false end
	e.hl.Enabled = false
end

local function removeEsp(e)
	for _, k in ipairs(DRAW_KEYS) do if e[k] then removeDrawing(e[k]) end end
	for _, l in ipairs(e.bones) do removeDrawing(l) end
	e.hl:Destroy()
end

local function updateEsp(plr, e, cam)
	local char, hum, hrp = charParts(plr)
	if not (T("ESP") and char) then hideEsp(e); return end
	local mate = isTeammate(plr)
	if T("ESPHideTeam") and mate then hideEsp(e); return end
	local camPos = cam.CFrame.Position
	local dist = (hrp.Position - camPos).Magnitude
	if dist > (O("ESPMaxDist") or 1500) then hideEsp(e); return end

	if T("Chams") then
		e.hl.Adornee, e.hl.Enabled = char, true
		local color
		if mate then
			color = O("ChamsTeam") or Color3.fromRGB(120, 200, 255)
		else
			local vis = isVisible(cam, hrp, char)
			color = (vis and O("ChamsVisible") or O("ChamsHidden")) or Color3.new(1, 0, 0)
		end
		e.hl.FillColor, e.hl.OutlineColor = color, color
		e.hl.FillTransparency = O("ChamsFill") or 0.5
	else
		e.hl.Enabled = false
	end
	if not CAP.drawing then return end

	local cf, size = char:GetBoundingBox()
	local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
	local half = size / 2
	for _, c in ipairs(CORNERS) do
		local v = cam:WorldToViewportPoint(cf * (c * half))
		if v.Z <= 0 then hideEsp(e); e.hl.Enabled = T("Chams"); return end
		minX, minY = math.min(minX, v.X), math.min(minY, v.Y)
		maxX, maxY = math.max(maxX, v.X), math.max(maxY, v.Y)
	end
	local color = O("ESPColor") or Color3.fromRGB(255, 60, 60)
	local w, h, midX = maxX - minX, maxY - minY, (minX + maxX) / 2

	e.box.Visible, e.boxOut.Visible = T("ESPBox"), T("ESPBox")
	if T("ESPBox") then
		e.box.Position, e.box.Size, e.box.Color = Vector2.new(minX, minY), Vector2.new(w, h), color
		e.boxOut.Position, e.boxOut.Size = Vector2.new(minX, minY), Vector2.new(w, h)
	end
	e.name.Visible = T("ESPName")
	if T("ESPName") then
		local label = plr.DisplayName
		if T("ESPTeamMark") and mate then label = label .. " [T]" end
		e.name.Text, e.name.Position, e.name.Color = label, Vector2.new(midX, minY - 15), color
	end
	e.dist.Visible = T("ESPDist")
	if T("ESPDist") then
		e.dist.Text, e.dist.Position, e.dist.Color = ("[%d]"):format(math.floor(dist)), Vector2.new(midX, maxY + 2), color
	end
	e.hpBack.Visible, e.hpBar.Visible = T("ESPHealth"), T("ESPHealth")
	if T("ESPHealth") then
		local hp = hum and hum.MaxHealth > 0 and math.clamp(hum.Health / hum.MaxHealth, 0, 1) or 1
		local x = minX - 5
		e.hpBack.From, e.hpBack.To = Vector2.new(x, maxY), Vector2.new(x, minY)
		e.hpBar.From, e.hpBar.To = Vector2.new(x, maxY), Vector2.new(x, maxY - h * hp)
		e.hpBar.Color = Color3.fromHSV(hp * 0.33, 1, 1)
	end
	e.tracer.Visible = T("ESPTracer")
	if T("ESPTracer") then
		e.tracer.From, e.tracer.To = Vector2.new(cam.ViewportSize.X / 2, cam.ViewportSize.Y), Vector2.new(midX, maxY)
		e.tracer.Color = color
	end
	if T("ESPSkeleton") then
		local set = char:FindFirstChild("UpperTorso") and BONES_R15 or BONES_R6
		for i, pair in ipairs(set) do
			local line = e.bones[i]
			if not line then line = newDrawing("Line", { Thickness = 1, ZIndex = 2 }); e.bones[i] = line end
			local a, b = char:FindFirstChild(pair[1]), char:FindFirstChild(pair[2])
			local ok = false
			if a and b then
				local va, vb = cam:WorldToViewportPoint(a.Position), cam:WorldToViewportPoint(b.Position)
				if va.Z > 0 and vb.Z > 0 then
					line.From, line.To, line.Color, ok = Vector2.new(va.X, va.Y), Vector2.new(vb.X, vb.Y), color, true
				end
			end
			line.Visible = ok
		end
		for i = #set + 1, #e.bones do e.bones[i].Visible = false end
	else
		for _, l in ipairs(e.bones) do l.Visible = false end
	end
end

local function espStep()
	if not alive then return end
	local cam = Workspace.CurrentCamera
	if not cam then return end
	local present = {}
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= LocalPlayer then
			present[plr] = true
			local e = esp[plr]
			if not e then e = newEsp(); esp[plr] = e end
			updateEsp(plr, e, cam)
		end
	end
	for plr, e in pairs(esp) do
		if not present[plr] then removeEsp(e); esp[plr] = nil end
	end
	if T("ShowFOV") then
		local o, r = aimOrigin(cam), O("AimFOV") or 90
		fovCircle.Position, fovCircle.Size = UDim2.fromOffset(o.X, o.Y), UDim2.fromOffset(r * 2, r * 2)
		fovStroke.Color = O("FOVColor") or Color3.new(1, 1, 1)
		fovCircle.Visible = true
	else
		fovCircle.Visible = false
	end
end
RunService:BindToRenderStep("VXNQR_ESP", Enum.RenderPriority.Last.Value, espStep)
cleanups[#cleanups + 1] = function()
	pcall(function() RunService:UnbindFromRenderStep("VXNQR_ESP") end)
	for plr, e in pairs(esp) do removeEsp(e); esp[plr] = nil end
end

--------------------------------------------------------------------------------
-- Movement
--------------------------------------------------------------------------------
local mv = { speed = setmetatable({}, weakK), jump = setmetatable({}, weakK), touched = {}, spinning = false }

local function restoreSpeed()
	for hum, v in pairs(mv.speed) do if hum.Parent then hum.WalkSpeed = v end end
	table.clear(mv.speed)
end
local function restoreJump()
	for hum, o in pairs(mv.jump) do if hum.Parent then hum.JumpPower, hum.UseJumpPower = o[1], o[2] end end
	table.clear(mv.jump)
end
local function restoreNoclip()
	for p in pairs(mv.touched) do if p.Parent then p.CanCollide = true end end
	table.clear(mv.touched)
end
local function restoreSpin()
	local hum = getHum()
	if hum then hum.AutoRotate = true end
	mv.spinning = false
end

connect(RunService.Heartbeat, function(dt)
	local hum, root = getHum(), getRoot()
	if not hum or not root then return end
	if T("Speed") then
		if mv.speed[hum] == nil then mv.speed[hum] = hum.WalkSpeed end
		hum.WalkSpeed = O("WalkSpeed") or 24
	end
	if T("Jump") then
		if not mv.jump[hum] then mv.jump[hum] = { hum.JumpPower, hum.UseJumpPower } end
		hum.UseJumpPower, hum.JumpPower = true, O("JumpPower") or 60
	end
	if T("Bhop") and UserInputService:IsKeyDown(Enum.KeyCode.Space) and hum.FloorMaterial ~= Enum.Material.Air then
		hum:ChangeState(Enum.HumanoidStateType.Jumping)
	end
	if T("Fly") then
		local vert = 0
		if UserInputService:IsKeyDown(Enum.KeyCode.Space) or hum.Jump then vert += 1 end
		if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then vert -= 1 end
		local speed = O("FlySpeed") or 50
		root.AssemblyLinearVelocity = hum.MoveDirection * speed + Vector3.new(0, vert * speed, 0)
	end
	if T("Spin") then
		hum.AutoRotate, mv.spinning = false, true
		root.CFrame = root.CFrame * CFrame.Angles(0, math.rad((O("SpinSpeed") or 20) * dt * 60), 0)
	elseif mv.spinning then
		restoreSpin()
	end
end)
connect(RunService.Stepped, function()
	if not T("Noclip") then return end
	local char = LocalPlayer.Character
	if not char then return end
	for _, p in ipairs(char:GetDescendants()) do
		if p:IsA("BasePart") and p.CanCollide then mv.touched[p] = true; p.CanCollide = false end
	end
end)
connect(UserInputService.JumpRequest, function()
	if not T("InfJump") then return end
	local hum = getHum()
	if hum then hum:ChangeState(Enum.HumanoidStateType.Jumping) end
end)
cleanups[#cleanups + 1] = function() restoreSpeed(); restoreJump(); restoreNoclip(); restoreSpin() end

--------------------------------------------------------------------------------
-- Misc
--------------------------------------------------------------------------------
local fovState = { original = nil }
RunService:BindToRenderStep("VXNQR_FOV", Enum.RenderPriority.Camera.Value + 2, function()
	local cam = Workspace.CurrentCamera
	if not cam then return end
	if T("FOVChanger") then
		if not fovState.original then fovState.original = cam.FieldOfView end
		cam.FieldOfView = O("FOVValue") or 90
	elseif fovState.original then
		cam.FieldOfView, fovState.original = fovState.original, nil
	end
end)
cleanups[#cleanups + 1] = function()
	pcall(function() RunService:UnbindFromRenderStep("VXNQR_FOV") end)
	local cam = Workspace.CurrentCamera
	if cam and fovState.original then cam.FieldOfView = fovState.original end
end

local fps = { saved = nil }
local function setFpsBoost(on)
	if on then
		if fps.saved then return end
		fps.saved = { shadows = Lighting.GlobalShadows, effects = {} }
		Lighting.GlobalShadows = false
		local cam = Workspace.CurrentCamera
		for _, holder in ipairs({ Lighting, cam }) do
			if holder then
				for _, c in ipairs(holder:GetChildren()) do
					if c:IsA("PostEffect") then fps.saved.effects[c] = c.Enabled; c.Enabled = false end
				end
			end
		end
	elseif fps.saved then
		Lighting.GlobalShadows = fps.saved.shadows
		for c, v in pairs(fps.saved.effects) do if c.Parent then c.Enabled = v end end
		fps.saved = nil
	end
end
cleanups[#cleanups + 1] = function() setFpsBoost(false) end

connect(LocalPlayer.Idled, function()
	if T("AntiAFK") then
		VirtualUser:CaptureController()
		VirtualUser:ClickButton2(Vector2.new())
	end
end)

--------------------------------------------------------------------------------
-- Config
--------------------------------------------------------------------------------
local CONFIG_DIR, CONFIG_FILE = "VXNQR_Rivals", "VXNQR_Rivals/default.json"

local function saveConfig()
	if not CAP.files then notify("Config", "Executor has no writefile/readfile."); return end
	local data = { toggles = {}, options = {} }
	for idx, tg in pairs(Library.Toggles) do data.toggles[tostring(idx)] = tg.Value end
	for idx, opt in pairs(Library.Options) do
		local t, key = opt.Type, tostring(idx)
		if t == "Slider" or t == "Input" or (t == "Dropdown" and not opt.Multi) then
			data.options[key] = { t = t, v = opt.Value }
		elseif t == "KeyPicker" then
			data.options[key] = { t = t, v = opt.Value, m = opt.Mode }
		elseif t == "ColorPicker" then
			data.options[key] = { t = t, v = { opt.Value.R, opt.Value.G, opt.Value.B } }
		end
	end
	local ok, err = pcall(function()
		if type(isfolder) == "function" and type(makefolder) == "function" and not isfolder(CONFIG_DIR) then makefolder(CONFIG_DIR) end
		writefile(CONFIG_FILE, HttpService:JSONEncode(data))
	end)
	notify("Config", ok and ("Saved to " .. CONFIG_FILE) or ("Save failed: " .. tostring(err)))
end

local function loadConfig()
	if not CAP.files then notify("Config", "Executor has no writefile/readfile."); return end
	if not isfile(CONFIG_FILE) then notify("Config", "No saved config yet."); return end
	local ok, data = pcall(function() return HttpService:JSONDecode(readfile(CONFIG_FILE)) end)
	if not ok or type(data) ~= "table" then notify("Config", "Config file is unreadable."); return end
	for idx, v in pairs(data.toggles or {}) do
		local tg = Library.Toggles[idx]
		if tg then pcall(tg.SetValue, tg, v) end
	end
	for idx, o in pairs(data.options or {}) do
		local opt = Library.Options[idx]
		if opt and type(o) == "table" then
			pcall(function()
				if o.t == "KeyPicker" then opt:SetValue({ o.v, o.m })
				elseif o.t == "ColorPicker" then opt:SetValueRGB(Color3.new(o.v[1], o.v[2], o.v[3]))
				else opt:SetValue(o.v) end
			end)
		end
	end
	notify("Config", "Loaded " .. CONFIG_FILE)
end

--------------------------------------------------------------------------------
-- UI
--------------------------------------------------------------------------------
local Window = Library:CreateWindow({
	Title = "VXNQR",
	Footer = "Rivals toolkit | team: Combat > Match config",
	Center = true,
	AutoShow = true,
	ToggleKeybind = Enum.KeyCode.RightShift,
	ShowMobileButtons = true,
})

local Tabs = {
	Combat   = Window:AddTab("Combat", "crosshair"),
	Visuals  = Window:AddTab("Visuals", "eye"),
	Movement = Window:AddTab("Movement", "move"),
	Misc     = Window:AddTab("Misc", "wrench"),
	Settings = Window:AddTab("Settings", "settings"),
}

local NEEDS_HOOKS = "Executor lacks hookmetamethod / getnamecallmethod / checkcaller"

local gTeam = Tabs.Combat:AddLeftGroupbox("Match config", "users")
gTeam:AddToggle("TeamCheck", { Text = "Team check", Default = true, Callback = function() clearVotes() end })
gTeam:AddDropdown("TeamMode", { Text = "Team detection", Default = 1,
	Values = { "Auto", "Spawn only", "Team only", "Attribute", "Off", "Custom list only" },
	Callback = function(v) mode = v; clearVotes() end })
gTeam:AddInput("TeamList", { Text = "Custom teammate names", Default = "", Placeholder = "Name1, Name2",
	Tooltip = "DisplayNames, comma separated. Always wins over every automatic mode.",
	Callback = function() refreshCustomNames(); clearVotes() end })
gTeam:AddInput("TeamAttr", { Text = "Attribute name (Attribute mode)", Default = "", Placeholder = "attribute name",
	Callback = function() clearVotes() end })
gTeam:AddSlider("SpawnRadius", { Text = "Spawn radius", Default = 45, Min = 15, Max = 200, Rounding = 0, Suffix = " studs" })
gTeam:AddSlider("TeamProximityRange", { Text = "Health-proof radius", Default = 60, Min = 15, Max = 300, Rounding = 0, Suffix = " studs" })
gTeam:AddSlider("TeamProofSeconds", { Text = "Health proof memory", Default = 10, Min = 3, Max = 60, Rounding = 0, Suffix = " s" })
gTeam:AddButton({ Text = "Re-arm spawn vote", Func = function() clearVotes(); armVote(6) end })

local gAim = Tabs.Combat:AddLeftGroupbox("Aim assist", "crosshair")
gAim:AddToggle("Aim", { Text = "Aim assist", Default = false })
	:AddKeyPicker("AimKey", { Default = "MB2", Mode = "Hold", Text = "Aim key", SyncToggleState = false })
gAim:AddDropdown("AimMode", { Text = "Aim mode", Values = { "Mouse", "Camera" }, Default = 1,
	Tooltip = "Mouse moves the cursor onto the target. Camera turns the view instead." })
gAim:AddSlider("AimSpeed", { Text = "Aim speed", Default = 8, Min = 1, Max = 60, Rounding = 0,
	Tooltip = "6-10 is smooth, 20+ snaps and jitters. 1-4 is very slow." })
gAim:AddToggle("StickyTarget", { Text = "Sticky target", Default = true,
	Tooltip = "Holds the locked enemy while it stays in the FOV instead of hopping between players." })
gAim:AddSlider("TargetRetry", { Text = "Retarget pause", Default = 150, Min = 0, Max = 600, Rounding = 0, Suffix = " ms" })
gAim:AddToggle("AimDeadzone", { Text = "Deadzone", Default = true })
gAim:AddSlider("AimDeadzoneSize", { Text = "Deadzone size", Default = 2, Min = 0, Max = 5, Rounding = 1, Suffix = " deg" })
gAim:AddSlider("AimReset", { Text = "Deadzone tolerance", Default = 0.06, Min = 0.01, Max = 0.3, Rounding = 2,
	Tooltip = "Smaller is a tighter lock. Larger is looser but snaps less." })

local gSilent = Tabs.Combat:AddLeftGroupbox("Silent aim", "target")
gSilent:AddToggle("SilentAim", { Text = "Silent aim", Default = false, Disabled = not CAP.hooks, DisabledTooltip = NEEDS_HOOKS,
	Callback = function(v)
		if v then
			if not installNamecallHook() then notify("Silent aim", NEEDS_HOOKS); return end
			HOOK.on = true
		else
			HOOK.on = false
		end
	end })
	:AddKeyPicker("SilentKey", { Default = "Y", Mode = "Toggle", Text = "Silent aim", SyncToggleState = true })
gSilent:AddSlider("SilentChance", { Text = "Hit chance", Default = 100, Min = 1, Max = 100, Rounding = 0, Suffix = "%" })
gSilent:AddToggle("SilentAlways", { Text = "Redirect even when not firing", Default = false })
gSilent:AddSlider("SilentMinLen", { Text = "Min ray length", Default = 100, Min = 10, Max = 1000, Rounding = 0 })
gSilent:AddSlider("SilentMaxOrigin", { Text = "Max ray start distance", Default = 15, Min = 2, Max = 60, Rounding = 0 })

local gTrig = Tabs.Combat:AddLeftGroupbox("Triggerbot", "zap")
gTrig:AddToggle("Trigger", { Text = "Triggerbot", Default = false, Disabled = not CAP.fire,
	DisabledTooltip = "Executor lacks click simulation" })
	:AddKeyPicker("TriggerKey", { Default = "T", Mode = "Toggle", Text = "Triggerbot", SyncToggleState = true })
gTrig:AddDropdown("TriggerMode", { Text = "Fire when", Values = { "Crosshair", "Silent target in FOV" }, Default = 1 })
gTrig:AddDropdown("TriggerPart", { Text = "Part", Values = { "Any part", "Head only" }, Default = 1 })
gTrig:AddSlider("TriggerDelay", { Text = "Reaction delay", Default = 0, Min = 0, Max = 300, Rounding = 0, Suffix = " ms" })
gTrig:AddSlider("TriggerInterval", { Text = "Shot interval", Default = 100, Min = 30, Max = 500, Rounding = 0, Suffix = " ms" })
gTrig:AddSlider("TriggerHold", { Text = "Click hold", Default = 40, Min = 10, Max = 200, Rounding = 0, Suffix = " ms" })

local gFilter = Tabs.Combat:AddRightGroupbox("Target filters", "filter")
gFilter:AddSlider("AimFOV", { Text = "Aim FOV", Default = 90, Min = 10, Max = 800, Rounding = 0, Suffix = " px" })
gFilter:AddToggle("ShowFOV", { Text = "Show FOV circle", Default = true })
	:AddColorPicker("FOVColor", { Default = Color3.fromRGB(255, 255, 255), Title = "FOV circle" })
gFilter:AddDropdown("Priority", { Text = "Target priority", Values = { "Nearest", "Lowest HP", "Longest distance" },
	Default = 1, Tooltip = "Nearest = closest player. Lowest HP = weakest player. Longest distance = farthest player.",
	Callback = function(v) prioMode = v; Target = nil end })
gFilter:AddDropdown("HitPart", { Text = "Hit part", Values = { "Head", "Body", "Closest" }, Default = 1 })
gFilter:AddSlider("MaxDistance", { Text = "Max distance", Default = 600, Min = 50, Max = 3000, Rounding = 0, Suffix = " studs" })
gFilter:AddSlider("Prediction", { Text = "Prediction", Default = 0, Min = 0, Max = 0.3, Rounding = 2, Suffix = " s" })
gFilter:AddToggle("WallCheck", { Text = "Wall check", Default = true })
gFilter:AddToggle("WallLock", { Text = "Lock through walls", Default = true,
	Tooltip = "On: enemies behind walls are targeted too and the aim does not jump. Off: visible only." })

local gHit = Tabs.Combat:AddRightGroupbox("Hitbox", "box")
gHit:AddToggle("Hitbox", { Text = "Hitbox expander", Default = false,
	Callback = function(v) if not v then restoreHitboxes() end end })
gHit:AddDropdown("HitboxPart", { Text = "Part", Values = { "HumanoidRootPart", "Head" }, Default = 1,
	Callback = function() restoreHitboxes() end })
gHit:AddSlider("HitboxSize", { Text = "Size", Default = 8, Min = 2, Max = 30, Rounding = 0, Suffix = " studs" })

local gDiag = Tabs.Combat:AddRightGroupbox("Diagnostics", "activity")
local diagHook = gDiag:AddLabel({ Text = "Silent aim: off", DoesWrap = true })
local diagTarget = gDiag:AddLabel({ Text = "Target: none", DoesWrap = true })
local diagCam = gDiag:AddLabel({ Text = "Camera: -", DoesWrap = true })
local diagTeam = gDiag:AddLabel({ Text = "", DoesWrap = true })
gDiag:AddButton({ Text = "Reset counters", Func = function() HOOK.stats.seen, HOOK.stats.passed, HOOK.stats.redirected = 0, 0, 0 end })

local diagAcc = 0
connect(RunService.Heartbeat, function(dt)
	diagAcc += dt
	if diagAcc < 0.5 then return end
	diagAcc = 0
	local s = HOOK.stats
	diagHook:SetText(("Hook: %s | seen %d | passed %d | redirected %d"):format(
		HOOK.installedNC and (HOOK.on and "active" or "off") or "not installed", s.seen, s.passed, s.redirected))
	diagTarget:SetText(Target and ("Target: %s | %d studs | %s"):format(Target.plr.Name,
		math.floor(Target.dist), Target.vis and "visible" or "behind wall") or "Target: none")
	local cam = Workspace.CurrentCamera
	diagCam:SetText(("Camera: %s | aim %s | gap %.1f px | priority %s"):format(cam and cam.CameraType.Name or "-",
		aimState.active and (aimState.hasHold and "aiming" or "in deadzone") or "idle", aimState.gapDeg, prioMode))
	local root = getRoot()
	local lines = {}
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= LocalPlayer then
			local pr = plr.Character and plr.Character:FindFirstChild("HumanoidRootPart")
			local d = (pr and root) and (pr.Position - root.Position).Magnitude or -1
			lines[#lines + 1] = ("%s | %s | %s | %.0f"):format(plr.Name,
				isTeammate(plr) and "TEAM" or "enemy", verdict[plr] or "?", d)
		end
	end
	diagTeam:SetText(("mode %s | armed %.1fs | list %s\n%s"):format(mode, math.max(voteArmed, 0),
		listActive and #customNames or "off", table.concat(lines, "\n")))
end)

local gEsp = Tabs.Visuals:AddLeftGroupbox("ESP", "eye")
gEsp:AddToggle("ESP", { Text = "ESP", Default = false })
	:AddColorPicker("ESPColor", { Default = Color3.fromRGB(255, 60, 60), Title = "ESP color" })
gEsp:AddToggle("ESPHideTeam", { Text = "Hide teammates", Default = false })
gEsp:AddToggle("ESPTeamMark", { Text = "Mark teammates with [T]", Default = true })
gEsp:AddToggle("ESPBox", { Text = "Box", Default = true, Disabled = not CAP.drawing, DisabledTooltip = "Executor lacks Drawing" })
gEsp:AddToggle("ESPName", { Text = "Name", Default = true, Disabled = not CAP.drawing, DisabledTooltip = "Executor lacks Drawing" })
gEsp:AddToggle("ESPHealth", { Text = "Health bar", Default = true, Disabled = not CAP.drawing, DisabledTooltip = "Executor lacks Drawing" })
gEsp:AddToggle("ESPDist", { Text = "Distance", Default = true, Disabled = not CAP.drawing, DisabledTooltip = "Executor lacks Drawing" })
gEsp:AddToggle("ESPSkeleton", { Text = "Skeleton", Default = false, Disabled = not CAP.drawing, DisabledTooltip = "Executor lacks Drawing" })
gEsp:AddToggle("ESPTracer", { Text = "Tracers", Default = false, Disabled = not CAP.drawing, DisabledTooltip = "Executor lacks Drawing" })
gEsp:AddSlider("ESPMaxDist", { Text = "Max distance", Default = 1500, Min = 100, Max = 5000, Rounding = 0, Suffix = " studs" })

local gCham = Tabs.Visuals:AddRightGroupbox("Chams", "palette")
gCham:AddToggle("Chams", { Text = "Chams", Default = false })
	:AddColorPicker("ChamsVisible", { Default = Color3.fromRGB(80, 255, 120), Title = "Visible color" })
gCham:AddLabel("Hidden color"):AddColorPicker("ChamsHidden", { Default = Color3.fromRGB(255, 70, 70), Title = "Hidden color" })
gCham:AddLabel("Teammate color"):AddColorPicker("ChamsTeam", { Default = Color3.fromRGB(120, 200, 255), Title = "Teammate color" })
gCham:AddSlider("ChamsFill", { Text = "Fill transparency", Default = 0.5, Min = 0, Max = 1, Rounding = 2 })

local gMove = Tabs.Movement:AddLeftGroupbox("Movement", "move")
local MOVE_TIP = "The game may override or reject this; verify in a match."
gMove:AddToggle("Speed", { Text = "Walk speed", Default = false, Tooltip = MOVE_TIP })
gMove:AddSlider("WalkSpeed", { Text = "Speed", Default = 24, Min = 8, Max = 80, Rounding = 0 })
gMove:AddToggle("Jump", { Text = "Jump power", Default = false, Tooltip = MOVE_TIP })
gMove:AddSlider("JumpPower", { Text = "Power", Default = 60, Min = 30, Max = 150, Rounding = 0 })
gMove:AddToggle("InfJump", { Text = "Infinite jump", Default = false, Tooltip = MOVE_TIP })
gMove:AddToggle("Bhop", { Text = "Bunny hop (hold space)", Default = false, Tooltip = MOVE_TIP })

local gMove2 = Tabs.Movement:AddRightGroupbox("Special", "wind")
gMove2:AddToggle("Fly", { Text = "Fly (space up, left ctrl down)", Default = false, Tooltip = MOVE_TIP })
gMove2:AddSlider("FlySpeed", { Text = "Fly speed", Default = 50, Min = 16, Max = 150, Rounding = 0 })
gMove2:AddToggle("Noclip", { Text = "Noclip", Default = false, Tooltip = MOVE_TIP })
gMove2:AddToggle("Spin", { Text = "Spinbot", Default = false })
gMove2:AddSlider("SpinSpeed", { Text = "Spin speed", Default = 20, Min = 1, Max = 120, Rounding = 0 })

local gMisc = Tabs.Misc:AddLeftGroupbox("Misc", "wrench")
gMisc:AddToggle("FOVChanger", { Text = "Camera FOV", Default = false })
gMisc:AddSlider("FOVValue", { Text = "FOV", Default = 90, Min = 40, Max = 120, Rounding = 0 })
gMisc:AddToggle("FPSBoost", { Text = "FPS boost", Default = false, Callback = function(v) setFpsBoost(v) end })
gMisc:AddToggle("AntiAFK", { Text = "Anti-AFK", Default = true })

local gSup = Tabs.Settings:AddLeftGroupbox("Executor support", "cpu")
local function yn(b) return b and "yes" or "NO" end
gSup:AddLabel(("Hooks (silent aim): %s"):format(yn(CAP.hooks)))
gSup:AddLabel(("Drawing (ESP): %s"):format(yn(CAP.drawing)))
gSup:AddLabel(("Simulated click: %s"):format(yn(CAP.fire)))
gSup:AddLabel(("mousemoverel: %s"):format(yn(CAP.moveRel)))
gSup:AddLabel(("File access: %s"):format(yn(CAP.files)))

local gCfg = Tabs.Settings:AddRightGroupbox("Config", "save")
gCfg:AddButton({ Text = "Save config", Func = saveConfig })
gCfg:AddButton({ Text = "Load config", Func = loadConfig })
gCfg:AddDivider()
gCfg:AddButton({ Text = "Unload", Risky = true, DoubleClick = true, Func = function() Library:Unload() end })

local gKey = Tabs.Settings:AddRightGroupbox("License key", "key")
gKey:AddButton({ Text = "Open key window", Func = function()
		if type(Library) == "table" then createKeyWindow()
		else notify("License", "No UI left. Run the loader again to manage the key.") end
	end })
gKey:AddButton({ Text = "Copy key page link", Func = function() copyLink(PANEL); notify("License", "Copied: " .. PANEL) end })
gKey:AddButton({ Text = "Join Discord", Func = function() copyLink(DISCORD_URL); notify("Discord", "Copied: " .. DISCORD_URL) end })
gKey:AddButton({ Text = "Clear licence", Func = function() clearLicense(); notify("License", "Licence cleared for this session.") end })
gKey:AddButton({ Text = "Reload with a new key", Func = function() clearLicense(); Library:Unload(); loadstring(game:HttpGet(INSTALL_URL))() end })

--------------------------------------------------------------------------------
-- Unload
--------------------------------------------------------------------------------
local function unloadAll()
	if not alive then return end
	alive = false
	HOOK.on, HOOK.redirect, HOOK.silentPos, HOOK.silentPart, HOOK.firing = false, nil, nil, nil, false
	for _, c in ipairs(connections) do c:Disconnect() end
	table.clear(connections)
	for _, c in pairs(watchConns) do pcall(function() c:Disconnect() end) end
	table.clear(watchConns)
	for _, fn in ipairs(cleanups) do pcall(fn) end
	env.__VXNQR_RIVALS_UNLOAD = nil
end
Library:OnUnload(unloadAll)
env.__VXNQR_RIVALS_UNLOAD = function() pcall(function() Library:Unload() end) end


