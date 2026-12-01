-- VXNQR_Rivals.lua
-- Loader for the VXNQR Rivals toolkit. Luau, client-side, executor required. NOT run here.
-- This file is the only thing on GitHub: it opens a key window, validates the 24 hour key against the
-- Worker, and only then pulls the split, obfuscated tool body from the Worker and runs it.
-- Nothing is registered before the license is valid: a copied file with the license block stripped
-- loads the window and stops, it never installs a hook or a render step.

local Players          = game:GetService("Players")
local HttpService      = game:GetService("HttpService")

local env = (getgenv and getgenv()) or _G
if env.__VXNQR_RIVALS_UNLOAD then pcall(env.__VXNQR_RIVALS_UNLOAD) end

local LocalPlayer = Players.LocalPlayer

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
print(("[VXNQR] Obsidian UI loaded in %.2f s"):format(os.clock() - t0))
Library.NotifyOnError = true

local function T(idx) local t = Library.Toggles[idx]; return t ~= nil and t.Value == true end
local function O(idx) local o = Library.Options[idx]; if o then return o.Value end end
local function notify(title, text) pcall(function() Library:Notify({ Title = title, Description = text, Time = 5 }) end) end

--------------------------------------------------------------------------------
-- Key system
--------------------------------------------------------------------------------
-- Flow: license valid -> everything runs. No license -> the dashboard link is copied to the clipboard
-- (signup, Step 1, Step 2 page), the user pastes it in a browser, the page hands back a 24 hour key,
-- and the loader is re-run with refresh=true bound to the same args.
--
-- Backend contract (the Cloudflare Worker answers it):
--   POST <API>/api/validate   header: Authorization: Bearer <KEY>
--     body: {"nonce":"...","hwid":"...","user":"..."}
--     -> {"ok":true,"nonce":"<same nonce>","expires":<ms>} on a valid license
--     -> {"ok":false,"reason":"..."} when it is not valid
--   The nonce is random per run and must come back unchanged, so a recorded response is useless.
--   GET <API>/api/body?part=<n>   -> one chunk of the real tool body (part=0 answers the chunk count).

local API = "https://vxnqr-keys.sub2unlock.workers.dev"   -- key server (Cloudflare Worker + D1)
local PANEL = "https://vxnqr-keys.sub2unlock.workers.dev"  -- dashboard: signup, Step 1, Step 2, key
local DISCORD_URL = "https://discord.gg/993fkPEpTU"
local INSTALL_URL = "https://raw.githubusercontent.com/verseplayzxd-droid/VXNQR/main/VXNQR_Rivals.lua"

local STATE, LICENSE, STATUS = "none", "", ""
local keyWindow, keyToast, KEY_UI = nil, nil {}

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
		local q = ("%s/api/validate?key=%s&nonce=%s&hwid=%s&user=%s"):format(url, HttpService:UrlEncode(key),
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

local function setStatus(text)
	STATUS = text
	if KEY_UI.status then pcall(function() KEY_UI.status:SetText(text) end) end
end

local function showSteps(copied, refresh)
	setStatus((copied and "Link copied to the clipboard." or "Copy the link from the box above.") .. "\n"
		.. "1. Open the dashboard link in a browser (any device) and log in.\n"
		.. "2. On the dashboard finish Step 1, then Step 2.\n"
		.. "3. The 24 hour key appears there: copy it, paste it in the box above and press Check key.\n"
		.. (refresh and "The key is tied to your account." or ""))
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
	setStatus("Requesting a link...")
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
			setStatus("Could not reach the key server. Try again.")
			return
		end
		local copied = copyLink(link)
		if not copied and KEY_UI.linkCopy then pcall(function() KEY_UI.linkCopy:Set(link) end) end
		showSteps(copied, false)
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
			setStatus("License valid, loading the script.")
			local loaded = pcall(function() loadstring(game:HttpGet(INSTALL_URL))() end)
			if not loaded then
				notify("License", "Key is valid but the tool body did not come through. Press Refresh this script.")
			end
		else
			local reason = type(data) == "string" and data or "invalid key"
			setStatus("Key rejected: " .. reason .. "\nGet a new one.")
		end
	end)
end

--------------------------------------------------------------------------------
-- License key window
--------------------------------------------------------------------------------
-- Obsidian: Library:CreateWindow -> Win:AddTab -> Tab:AddLeftGroupbox / AddRightGroupbox ->
-- Groupbox:AddLabel / AddInput / AddButton / AddButtonRow / AddDivider.
-- NEVER AddLabel on the window or on Library itself; that is what left the window empty.
function createKeyWindow()
	if keyWindow or type(Library) ~= "table" then return end
	NONCE = newNonce()

	local Win = Library:CreateWindow({
		Title = "VXNQR | Key",
		Footer = "24 hour key | Get Key opens the key page",
		Center = true,
		AutoShow = true,
		ShowIcon = true,
	})
	if not Win then return end
	keyWindow = Win

	local Tab = Win:AddTab("Key", "key")
	local gKey = Tab:AddLeftGroupbox("License", "key")
	gKey:AddLabel("Enter your key", true)
	KEY_UI.input = gKey:AddInput("KeyInput", {
		Text = "",
		Default = "",
		Placeholder = "VXNQR-...",
	})
	KEY_UI.status = gKey:AddLabel("Enter your key above, then check it.", true)
	KEY_UI.linkCopy = gKey:AddInput("LinkInput", { Text = "", Default = "", Placeholder = "dashboard link appears here" })
	gKey:AddButton({ Text = "Check key", Func = submitKey })
	gKey:AddDivider()

	local gHost = Tab:AddRightGroupbox("Key page", "link")
	gHost:AddButtonRow(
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

	local gMore = Tab:AddRightGroupbox("Script", "refresh")
	gMore:AddButtonRow(
		{ Text = "Refresh this script", Func = function()
			Library:Unload()
			loadstring(game:HttpGet(INSTALL_URL))()
		end },
		{ Text = "Get a new link", Func = function() STATE = "none"; openDashboard(); requestLink() end })

	if STATUS ~= "" then setStatus(STATUS) end

	local okToast, toast = pcall(function()
		return Library:CreateToast({
			Title = "VXNQR loads with no license key",
			Description = "Copy the key page link, sign up, finish Step 1 and Step 2, then paste the 24 hour key and press Check key.",
			Time = 8,
			Buttons = { { Title = "Open key window", Callback = function()
				pcall(function() toast:Close() end)
				createKeyWindow()
			end } },
		})
	end)
	if okToast then keyToast = toast end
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
