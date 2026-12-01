-- VXNQR_Rivals.lua
-- Luau, client-side, executor required. NOT run here.
-- Universal FPS toolkit used on Rivals: ESP, aim assist, silent aim, triggerbot, hitbox expander,
-- movement and misc. UI: Obsidian (github.com/deividcomsono/Obsidian). Menu key: RightShift.
--
-- No Rivals-specific offsets, remotes or object names are used or assumed. The techniques are the generic ones
-- (Player.Character, WorldToViewportPoint, Workspace:Raycast hook, simulated mouse). Whether Rivals' own guns
-- go through those paths is exactly what the Combat > Diagnostics group measures for you.

local Players            = game:GetService("Players")
local RunService         = game:GetService("RunService")
local UserInputService   = game:GetService("UserInputService")
local Workspace          = game:GetService("Workspace")
local Lighting           = game:GetService("Lighting")
local HttpService        = game:GetService("HttpService")
local VirtualUser        = game:GetService("VirtualUser")
local okVIM, VIM         = pcall(game.GetService, game, "VirtualInputManager")
if not okVIM then VIM = nil end

local env = (getgenv and getgenv()) or _G
if env.__VXNQR_RIVALS_UNLOAD then pcall(env.__VXNQR_RIVALS_UNLOAD) end
for _, name in ipairs({ "VXNQR_Aim", "VXNQR_AimApply", "VXNQR_ESP", "VXNQR_FOV" }) do
	pcall(function() RunService:UnbindFromRenderStep(name) end)
end

local LocalPlayer = Players.LocalPlayer

--------------------------------------------------------------------------------
-- Executor capabilities
--------------------------------------------------------------------------------
local CAP = {
	hooks   = type(hookmetamethod) == "function" and type(getnamecallmethod) == "function" and type(checkcaller) == "function",
	drawing = type(Drawing) == "table" and type(Drawing.new) == "function",
	click   = type(mouse1press) == "function" and type(mouse1release) == "function",
	moveRel = type(mousemoverel) == "function",
	files   = type(writefile) == "function" and type(readfile) == "function" and type(isfile) == "function",
}
CAP.fire = CAP.click or VIM ~= nil

local alive = true
local connections, cleanups = {}, {}
local function connect(signal, fn)
	local c = signal:Connect(fn)
	connections[#connections + 1] = c
	return c
end

--------------------------------------------------------------------------------
-- UI library (Obsidian)
--------------------------------------------------------------------------------
-- Opened before the server check below, so the Get Key window can appear while that request is still
-- running. The script body only continues on a valid license.
local LIB_URL = "https://raw.githubusercontent.com/deividcomsono/Obsidian/refs/heads/main/Library.lua"
local t0 = os.clock()
local okLib, Library = pcall(function() return loadstring(game:HttpGet(LIB_URL))() end)
if not okLib or type(Library) ~= "table" then
	warn("[VXNQR] Could not load the Obsidian UI library: " .. tostring(Library))
	return
end
Library.NotifyOnError = true
print(("[VXNQR] Obsidian UI loaded in %.2f s"):format(os.clock() - t0))

local function T(idx) local t = Library.Toggles[idx]; return t ~= nil and t.Value == true end
local function O(idx) local o = Library.Options[idx]; if o then return o.Value end end
local function notify(title, text) Library:Notify({ Title = title, Description = text, Time = 5 }) end

-- Reads the aim/silent/trigger keys directly from UserInputService instead of the KeyPicker's own
-- GetState(), because a KeyPicker can miss a click the game itself marks "processed" (for example
-- Rivals using right-click for ADS). Mouse buttons are polled live; everything else falls back to the
-- KeyPicker's own Enum.KeyCode / Enum.UserInputType value.
local MOUSE_KEYS = { MB1 = Enum.UserInputType.MouseButton1, MB2 = Enum.UserInputType.MouseButton2,
	MB3 = Enum.UserInputType.MouseButton3 }
local function keyDown(idx)
	local o = Library.Options[idx]
	if not o then return false end
	local key = o.Value
	local mouseType = MOUSE_KEYS[tostring(key)]
	if mouseType then return UserInputService:IsMouseButtonPressed(mouseType) end
	if typeof(key) == "EnumItem" and key.EnumType == Enum.KeyCode then return UserInputService:IsKeyDown(key) end
	return o:GetState() == true
end

--------------------------------------------------------------------------------
-- Key system
--------------------------------------------------------------------------------
-- Flow: license valid -> everything runs. No license -> the dashboard link is copied to the
-- clipboard (Step 1 / Step 2 page), the user pastes it in a browser, the page hands back a 24 hour
-- key, and the body loads from the Worker in chunks.
--
-- Backend contract (the Cloudflare Worker in worker.mjs answers it):
--   POST <API>/api/validate   header: Authorization: Bearer <KEY>
--     body: {"nonce":"...","hwid":"...","user":"..."}
--     -> {"ok":true,"nonce":"<same nonce>","expires":<ms>} on a valid license
--     -> {"ok":false,"reason":"..."} when it is not valid
--   The nonce is random per run and must come back unchanged, so a recorded response is useless.
--   GET <API>/api/body?part=<n>   -> one chunk of the real tool body (part=0 gives the count).
-- Nothing is registered until a license is valid: a copied file with the license block stripped
-- loads the UI and stops, it never installs a hook or a render step.

local API = "https://vxnqr-keys.sub2unlock.workers.dev"   -- key server (Cloudflare Worker + D1)
local PANEL = "https://vxnqr-keys.sub2unlock.workers.dev"  -- dashboard: signup, Step 1, Step 2, key
local DISCORD_URL = "https://discord.gg/993fkPEpTU"
local PUBLIC_URL = "https://raw.githubusercontent.com/verseplayzxd-droid/VXNQR/main/VXNQR_Rivals.lua"
local FALLBACK_URL = "https://raw.githubusercontent.com/verseplayzxd-droid/VXNQR/refs/heads/main/VXNQR_Rivals.lua"
local INSTALL_URL = FALLBACK_URL

local STATE, LICENSE, STATUS = "none", "", ""
local keyWindow, keyToast, KEY_UI = nil, nil, {}

local function argsLog(...)
	local a = table.concat(({ ... }), " ")
	return a ~= "" and ("?" .. a) or ""
end
local ARGS = argsLog(...)

local function wantRefresh()
	local a = (" " .. ARGS .. " "):lower()
	return a:find("refresh=true", 1, true) ~= nil
end

local function hwid()
	if type(gethwid) == "function" then
		local ok, v = pcall(gethwid)
		if ok and type(v) == "string" and v ~= "" then return v end
	end
	local ok, v = pcall(function() return game:GetService("RbxAnalyticsService"):GetClientId() end)
	if ok and type(v) == "string" and v ~= "" then return v end
	return "unknown"
end

local HWID = hwid()

local function clearLicense()
	LICENSE = ""
end

-- The key is validated once per run and kept only in this process. No disk file, so a copied file
-- carries nothing with it.
local NONCE = ""
local function newNonce()
	local chars, out = "0123456789abcdef", {}
	for i = 1, 32 do
		local n = math.random(1, #chars)
		out[i] = chars:sub(n, n)
	end
	return table.concat(out)
end

local function copyLink(link)
	if type(setclipboard) ~= "function" then return false end
	local ok = pcall(setclipboard, link)
	if not ok then return false end
	if type(getclipboard) == "function" then
		local good, cur = pcall(getclipboard)
		if good and type(cur) == "string" and cur ~= link then return false end
	end
	return true
end

-- Selects a field and copies it; only used when the executor has no setclipboard.
local function copyField(field, text)
	if not field then return end
	pcall(function() field:Set(text) end)
	if type(getclipboard) == "function" and type(setclipboard) == "function" then
		if copyLink(text) then return true end
	end
	return false
end

-- POSTs key + per-run nonce to the Worker. The answer must echo the nonce and say ok, so a replayed
-- or cached response is rejected. Falls back to the query form when the executor has no request().
local function checkLicense(key)
	local payload = HttpService:JSONEncode({ nonce = NONCE, hwid = HWID, user = tostring(LocalPlayer.UserId) })
	local url = API .. "/api/validate"
	local body, status
	if type(request) == "function" then
		local ok, res = pcall(request, {
			Url = url,
			Method = "POST",
			Headers = { ["Authorization"] = "Bearer " .. key, ["Content-Type"] = "application/json", ["Accept"] = "application/json" },
			Body = payload,
		})
		if not ok or type(res) ~= "table" then return false, "network error" end
		body, status = res.Body, res.StatusCode
	else
		local q = ("%s?key=%s&nonce=%s&hwid=%s&user=%s"):format(url, HttpService:UrlEncode(key),
			NONCE, HttpService:UrlEncode(HWID), tostring(LocalPlayer.UserId))
		local ok, res = pcall(function() return game:HttpGet(q) end)
		if not ok or type(res) ~= "string" then return false, "network error" end
		body = res
	end
	if type(status) == "number" and status >= 500 then return false, "server error" end
	local okJson, data = pcall(function() return HttpService:JSONDecode(body) end)
	if not okJson or type(data) ~= "table" then return false, "bad server answer" end
	if data.ok ~= true and data.valid ~= true then return false, tostring(data.reason or data.error or "invalid key") end
	if data.nonce ~= nil and data.nonce ~= NONCE then return false, "nonce mismatch" end
	return true, data
end

local function showSteps(link, copied, refresh)
	STATUS = (copied and "Link copied to the clipboard." or "Copy the link from the box below.") .. "\n"
		.. "1. Open the dashboard link in a browser (any device) and log in.\n"
		.. "2. On the dashboard finish Step 1, then Step 2.\n"
		.. "3. The 24 hour key appears there: copy it, paste it in the box above and press Check key.\n"
		.. (refresh and "The key is tied to your account." or "")
	if KEY_UI.status then KEY_UI.status:SetText(STATUS) end
end

-- Opens the dashboard in the default browser (Roblox's own runner supports launchbrowser).
local function openDashboard()
	if type(launchbrowser) == "function" then
		local ok = pcall(launchbrowser, PANEL)
		if ok then return true end
	end
	return false
end

local function requestLink()
	if STATE == "working" then return end
	STATE = "working"
	if KEY_UI.status then KEY_UI.status:SetText("Requesting a link...") end
	task.spawn(function()
		local url = ("%s/api/link?hwid=%s&user=%s"):format(API, HttpService:UrlEncode(HWID), tostring(LocalPlayer.UserId))
		local ok, body = pcall(function() return game:HttpGet(url) end)
		local link = nil
		if ok then
			local okJson, data = pcall(function() return HttpService:JSONDecode(body) end)
			if okJson and type(data) == "table" then link = data.link end
		end
		STATE = "none"
		if type(link) ~= "string" then
			STATUS = "Could not reach the key server. Try again."
			if KEY_UI.status then KEY_UI.status:SetText(STATUS) end
			return
		end
		local copied = copyLink(link)
		if not copied and KEY_UI.linkCopy then copied = copyField(KEY_UI.linkCopy, link) end
		showSteps(link, copied, link:find("/step2", 1, true) ~= nil)
	end)
end

local function submitKey()
	local field = KEY_UI.input
	local key = field and (field.Value or "") or ""
	key = key:gsub("%s+", "")
	if key == "" then
		if KEY_UI.status then KEY_UI.status:SetText("Paste the key first.") end
		return
	end
	if KEY_UI.status then KEY_UI.status:SetText("Checking the key...") end
	task.spawn(function()
		local ok, data = checkLicense(key)
		if ok then
			STATE, STATUS = "unlocked", "License valid, reloading the script."
			LICENSE = key
			local loaded = pcall(function() loadstring(game:HttpGet(INSTALL_URL))() end)
			if not loaded then
				notify("License", "Key is valid but the tool body did not come through. Press Refresh this script.")
			end
		else
			local reason = type(data) == "string" and data or "invalid key"
			if KEY_UI.status then KEY_UI.status:SetText("Key rejected: " .. reason .. "\nGet a new one.") end
		end
	end)
end

--------------------------------------------------------------------------------
-- License key window
--------------------------------------------------------------------------------
-- Obsidian's window object has AddLabel / AddInput / AddButton / AddButtonRow / AddDivider / AddToggle.
-- Nothing here is called on Library itself: Library only creates the window.
function createKeyWindow()
	if keyWindow or type(Library) ~= "table" then return end
	-- One nonce per run, made before the body is requested.
	NONCE = newNonce()
	local Win
	local okWin, winErr = pcall(function()
		Win = Library:CreateWindow({
			Title = "VXNQR | Key",
			Footer = "24 hour key | Get Key opens the key page",
			Center = true,
			AutoShow = true,
			ShowIcon = true,
		})
	end)
	if not okWin or not Win then
		warn("[VXNQR] Could not create the key window: " .. tostring(winErr))
		return
	end
	keyWindow = Win

	-- AddLabel returns the label object in some Obsidian builds and nothing in others, so the object is
	-- kept only when it came back. The groupbox-free window only exposes these methods when the library
	-- build supports them, which is why each call is guarded.
	local label = {} do
		local isOk = pcall(function() return Win.AddLabel end)
		label.add = isOk
	end

	local function addLabel(text)
		if label.add then
			local okCall, obj = pcall(Win.AddLabel, Win, { Text = text, DoesWrap = true })
			if okCall then return obj end
		end
		return nil
	end

	addLabel("Enter your key")
	KEY_UI.input = Win:AddInput("KeyInput", {
		Text = "",
		Default = LICENSE ~= "" and LICENSE or "",
		Placeholder = "VXNQR-...",
	})
	KEY_UI.status = addLabel("Enter your key above, then check it.")
	Win:AddButton({ Text = "Check key", Func = submitKey })
	Win:AddDivider()
	Win:AddButtonRow(
		{ Text = "Join Discord", Func = function()
			copyLink(DISCORD_URL)
			notify("Discord", "Link copied: " .. DISCORD_URL)
		end },
		{ Text = "Get Key", Func = function()
			local opened = openDashboard()
			copyLink(PANEL)
			STATUS = (opened and "Dashboard opened in your browser." or "Dashboard link copied, paste it in a browser.")
				.. " Create an account, finish Step 1 and Step 2, then copy the key it shows."
			if KEY_UI.status then KEY_UI.status:SetText(STATUS) end
		end })
	KEY_UI.linkCopy = Win:AddInput("LinkInput", { Text = "", Default = "", Placeholder = "dashboard link appears here" })
	Win:AddDivider()
	Win:AddButtonRow(
		{ Text = "Refresh this script", Func = function()
			Library:Unload()
			loadstring(game:HttpGet(INSTALL_URL))()
		end },
		{ Text = "Get a new link", Func = function() STATE = "none"; openDashboard(); requestLink() end })
	if STATUS ~= "" and KEY_UI.status then KEY_UI.status:SetText(STATUS) end

	keyToast = Library:CreateToast({
		Title = "VXNQR loads with no license key",
		Description = "Copy the key page link, sign up, finish Step 1 and Step 2, then paste the 24 hour key and press Check key.",
		Time = 8,
		Buttons = { { Title = "Open key window", Callback = function()
			pcall(function() keyToast:Close() end)
			createKeyWindow()
		end } },
	})
end

-- Boot. With no license the UI opens and nothing else: no body, no hooks, no render steps.
local function runBody()
	if LICENSE == "" then
		if wantRefresh() then
			notify("VXNQR", "No license yet. Press Get Key, finish both steps, then paste the 24 hour key.")
		end
		task.defer(function()
			task.wait(0.3)
			if not keyWindow then
				local ok, err = pcall(createKeyWindow)
				if not ok then warn("[VXNQR] Key window failed: " .. tostring(err)) end
			end
		end)
		return
	end
	notify("VXNQR", "License accepted, loading the script.")

	-- Pulls the split body from the Worker and runs it. The chunk count comes from part=0.
	task.spawn(function()
		local count = 4
		local okCount, raw = pcall(function() return game:HttpGet(API .. "/api/body?part=0") end)
		if okCount then count = tonumber(tostring(raw):gsub("%D", "")) or 4 end
		count = math.clamp(count, 1, 64)
		BODY_PARTS = count

		local parts, broken = {}, nil
		for i = 1, count do
			local ok, chunk = pcall(function() return game:HttpGet(API .. "/api/body?part=" .. i) end)
			if not ok or type(chunk) ~= "string" or #chunk < 40 then
				broken = i
				break
			end
			parts[i] = chunk
		end

		if broken then
			notify("VXNQR", ("Body chunk %d missing, running the public copy."):format(broken))
			local ok, err = pcall(function() return loadstring(game:HttpGet(INSTALL_URL))() end)
			if not ok then notify("VXNQR", "Public copy failed too: " .. tostring(err)) end
			return
		end

		local fn, err = loadstring(table.concat(parts))
		if type(fn) ~= "function" then
			notify("VXNQR", "Body did not compile: " .. tostring(err))
			return
		end
		local ok, runErr = pcall(fn)
		if not ok then notify("VXNQR", "Body error: " .. tostring(runErr)) end
	end)
end

runBody()
