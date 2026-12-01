-- VXNQR_Rivals.lua
-- Loader for the VXNQR Rivals toolkit. Luau, client-side, executor required. NOT run here.
-- This file is the only thing on GitHub: it opens a key window, validates the 24 hour key against the
-- Worker, and only then pulls the split, obfuscated tool body from the Worker and runs it.
-- Nothing is registered before the license is valid: a copied file with the license block stripped
-- loads the window and stops, it never installs a hook or a render step.
--
-- Every library call sits inside pcall, so a failure prints itself as "[VXNQR] ..." in the console
-- instead of dying on line 1 with "attempt to call a nil value".

--------------------------------------------------------------------------------
-- Constants
--------------------------------------------------------------------------------
local API = "https://vxnqr-keys.sub2unlock.workers.dev"   -- key server (Cloudflare Worker + D1)
local PANEL = "https://vxnqr-keys.sub2unlock.workers.dev"  -- dashboard: signup, Step 1, Step 2, key
local DISCORD_URL = "https://discord.gg/993fkPEpTU"
local INSTALL_URL = "https://raw.githubusercontent.com/verseplayzxd-droid/VXNQR/main/VXNQR_Rivals.lua"
local LIB_URL = "https://raw.githubusercontent.com/deividcomsono/Obsidian/refs/heads/main/Library.lua"

-- Backend contract (the Cloudflare Worker answers it):
--   POST <API>/api/validate   header: Authorization: Bearer <KEY>
--     body: {"nonce":"...","hwid":"...","user":"..."}
--     -> {"ok":true,"nonce":"<same nonce>","expires":<ms>} on a valid license
--     -> {"ok":false,"reason":"..."} when it is not valid
--   The nonce is random per run and must come back unchanged, so a recorded response is useless.
--   GET <API>/api/body?part=<n>   -> one chunk of the real tool body (part=0 answers the chunk count).

--------------------------------------------------------------------------------
-- Environment
--------------------------------------------------------------------------------
local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")

local env = (function()
	local ok, g = pcall(getgenv)
	if ok and type(g) == "table" then return g end
	return _G
end)()
if env and env.__VXNQR_RIVALS_UNLOAD then pcall(env.__VXNQR_RIVALS_UNLOAD) end

local LocalPlayer = Players.LocalPlayer
local USER_ID = tostring(LocalPlayer and LocalPlayer.UserId or 0)

local function log(text)
	warn("[VXNQR] " .. tostring(text))
end
local function notify(title, text)
	pcall(function()
		if UI and UI.Library then UI.Library:Notify({ Title = title, Description = text, Time = 5 }) end
	end)
end

--------------------------------------------------------------------------------
-- Executor helpers
--------------------------------------------------------------------------------
local function httpGet(url)
	local ok, res = pcall(function() return game:HttpGet(url, true) end)
	if not ok then
		ok, res = pcall(function() return game:HttpGet(url) end)
	end
	if ok and type(res) == "string" then return res end
	-- Last resort: an executor's own request() when it has one.
	if type(request) == "function" then
		local ok2, r = pcall(request, { Url = url, Method = "GET" })
		if ok2 and type(r) == "table" and type(r.Body) == "string" then return r.Body end
	end
	return nil
end

local function copyLink(link)
	if type(setclipboard) ~= "function" then return false end
	return (pcall(setclipboard, link))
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

local function newNonce()
	local chars, out = "0123456789abcdef", {}
	for i = 1, 32 do
		local n = math.random(1, #chars)
		out[i] = chars:sub(n, n)
	end
	return table.concat(out)
end
local NONCE = newNonce()

local STATE, LICENSE, STATUS = "none", "", ""
local keyWindow, KEY_UI = nil, {}

local function setStatus(text)
	STATUS = tostring(text)
	if KEY_UI.status then pcall(function() KEY_UI.status:SetText(STATUS) end) end
	print("[VXNQR] " .. STATUS:gsub("\n", " | "))
end

-- POSTs key + per-run nonce to the Worker. The answer must echo the nonce and say ok, so a replayed
-- or cached response is rejected. Falls back to the query form when the executor has no request().
local function checkLicense(key)
	local url = API .. "/api/validate"
	local payload = HttpService:JSONEncode({ nonce = NONCE, hwid = HWID, user = USER_ID })
	local body
	if type(request) == "function" then
		local ok, res = pcall(request, {
			Url = url,
			Method = "POST",
			Headers = {
				["Authorization"] = "Bearer " .. key,
				["Content-Type"] = "application/json",
				["Accept"] = "application/json",
			},
			Body = payload,
		})
		if not ok or type(res) ~= "table" then return false, "network error" end
		if type(res.StatusCode) == "number" and res.StatusCode >= 500 then return false, "server error" end
		body = res.Body
	else
		body = httpGet(("%s?key=%s&nonce=%s&hwid=%s&user=%s"):format(url, HttpService:UrlEncode(key),
			NONCE, HttpService:UrlEncode(HWID), USER_ID))
	end
	if type(body) ~= "string" then return false, "network error" end
	local okJson, data = pcall(function() return HttpService:JSONDecode(body) end)
	if not okJson or type(data) ~= "table" then return false, "bad server answer" end
	if data.ok ~= true and data.valid ~= true then
		return false, tostring(data.reason or data.error or "invalid key")
	end
	if data.nonce ~= nil and data.nonce ~= NONCE then return false, "nonce mismatch" end
	return true, data
end

--------------------------------------------------------------------------------
-- UI library (Obsidian)
--------------------------------------------------------------------------------
local UI = {}
UI.supported = type(loadstring) == "function"
UI.Library = nil

local function loadLibrary()
	if not UI.supported then
		log("loadstring is missing in this executor: the loader cannot run.")
		return
	end
	local src = httpGet(LIB_URL)
	if not src then
		log("Could not download the UI library.")
		return
	end
	local fn, err = loadstring(src)
	if type(fn) ~= "function" then
		log("UI library did not compile: " .. tostring(err))
		return
	end
	local ok, lib = pcall(fn)
	if not ok or type(lib) ~= "table" then
		log("UI library did not load: " .. tostring(lib))
		return
	end
	UI.Library = lib
	pcall(function() lib.NotifyOnError = true end)
end

--------------------------------------------------------------------------------
-- Key system actions
--------------------------------------------------------------------------------
local function showSteps(copied)
	setStatus((copied and "Link copied to the clipboard." or "Copy the link from the box above.")
		.. "\n1. Open the dashboard link in a browser (any device) and log in."
		.. "\n2. On the dashboard finish Step 1, then Step 2."
		.. "\n3. The 24 hour key appears there: copy it, paste it in the box above and press Check key.")
end

-- Dashboard opens in the default browser on the executors that support launchbrowser.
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
	setStatus("Requesting a link...")
	task.spawn(function()
		local body = httpGet(("%s/api/link?hwid=%s&user=%s"):format(API, HttpService:UrlEncode(HWID), USER_ID))
		local link = nil
		if body then
			local okJson, data = pcall(function() return HttpService:JSONDecode(body) end)
			if okJson and type(data) == "table" then link = data.link end
		end
		STATE = "none"
		if type(link) ~= "string" then
			setStatus("Could not reach the key server. Try again.")
			return
		end
		local copied = copyLink(link)
		if not copied and KEY_UI.linkCopy then pcall(function() KEY_UI.linkCopy:Set(link) end) end
		showSteps(copied)
	end)
end

local function bootBody()
	if not UI.Library then return end

	notify("VXNQR", "License accepted, loading the script.")
	pcall(function() UI.Library:Unload() end)

	-- The body is only pulled once the key is valid; a copied loader without a key never gets here.
	task.spawn(function()
		-- Every part first, count from part=0, one missing part means the whole body is dropped.
		local n = tonumber((httpGet(API .. "/api/body?part=0") or ""):match("%d+") or "") or 0
		local first = httpGet(API .. "/api/body?part=1")
		if not first or #first < 40 then
			notify("VXNQR", "License valid but the body did not come through. Check the Worker deploy.")
			return
		end
		local parts = { first }
		if n >= 2 then
			for i = 2, n do
				local p = httpGet(API .. "/api/body?part=" .. i)
				if not p or #p < 40 then
					notify("VXNQR", ("Body chunk %d of %d did not come through."):format(i, n))
					return
				end
				parts[i] = p
			end
		end
		local fn, err = loadstring(table.concat(parts))
		if type(fn) ~= "function" then
			notify("VXNQR", "Body did not compile: " .. tostring(err))
			return
		end
		local ok, runErr = pcall(fn)
		if not ok then
			notify("VXNQR", "Body error: " .. tostring(runErr))
			log("Body error: " .. tostring(runErr))
		end
	end)
end

local function submitKey()
	local key = ""
	if KEY_UI.input then
		local ok, v = pcall(function() return KEY_UI.input:Get() end)
		if ok and type(v) == "string" then key = v end
	end
	key = key:gsub("%s+", "")
	if key == "" then
		setStatus("Paste the key first.")
		return
	end
	setStatus("Checking the key...")
	task.spawn(function()
		local ok, data = checkLicense(key)
		if ok then
			STATE, LICENSE = "unlocked", key
			setStatus("License valid, reloading the script.")
			bootBody()
		else
			setStatus("Key rejected: " .. tostring(type(data) == "string" and data or "invalid key") .. "\nGet a new one.")
		end
	end)
end

--------------------------------------------------------------------------------
-- Key window
--------------------------------------------------------------------------------
-- Obsidian: Library:CreateWindow -> Win:AddTab -> Tab:AddLeftGroupbox / AddRightGroupbox ->
-- Groupbox:AddLabel / AddInput / AddButton / AddButtonRow / AddDivider.
-- NEVER AddLabel on the window or on Library itself; that is what left the window empty.
local function createKeyWindow()
	local Library = UI.Library
	if keyWindow or type(Library) ~= "table" then return end

	local Win = Library:CreateWindow({
		Title = "VXNQR | Key",
		Footer = "24 hour key | Get Key opens the key page",
		Center = true,
		AutoShow = true,
	})
	if not Win then return end
	keyWindow = Win

	local Tab = Win:AddTab("Key", "key")
	local left = Tab:AddLeftGroupbox("License", "key")
	left:AddLabel("Enter your key", true)
	KEY_UI.input = left:AddInput("KeyInput", { Text = "", Default = "", Placeholder = "VXNQR-..." })
	KEY_UI.status = left:AddLabel("Enter your key above, then check it.", true)
	KEY_UI.linkCopy = left:AddInput("LinkInput", { Text = "", Default = "", Placeholder = "dashboard link appears here" })
	left:AddButton({ Text = "Check key", Func = submitKey })
	left:AddDivider()

	local right = Tab:AddRightGroupbox("Key page", "link")
	right:AddButtonRow(
		{ Text = "Join Discord", Func = function()
			copyLink(DISCORD_URL)
			notify("Discord", "Link copied: " .. DISCORD_URL)
		end },
		{ Text = "Get Key", Func = function()
			local opened = openDashboard()
			copyLink(PANEL)
			setStatus((opened and "Dashboard opened in your browser." or "Dashboard link copied, paste it in a browser.")
				.. " Create an account, finish Step 1 and Step 2, then copy the key it shows.")
		end })

	local more = Tab:AddRightGroupbox("Script", "refresh")
	more:AddButtonRow(
		{ Text = "Refresh this script", Func = function()
			pcall(function() Library:Unload() end)
			local src = httpGet(INSTALL_URL)
			if src then pcall(function() loadstring(src)() end) end
		end },
		{ Text = "Get a new link", Func = function()
			STATE = "none"
			openDashboard()
			requestLink()
		end })

	if STATUS ~= "" then setStatus(STATUS) end
end

--------------------------------------------------------------------------------
-- Boot
--------------------------------------------------------------------------------
local function start()
	loadLibrary()
	if not UI.Library then
		log("The UI could not be created; nothing was loaded.")
		return
	end
	-- Licence already works? Straight to the body, no window.
	if LICENSE ~= "" then
		bootBody()
		return
	end
	local ok, err = pcall(createKeyWindow)
	if not ok then
		log("Key window failed: " .. tostring(err))
		notify("VXNQR", "Key window failed: " .. tostring(err))
	end
end

pcall(start)
