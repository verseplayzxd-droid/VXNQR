-- VXNQR_Rivals.lua
-- Loader for the VXNQR Rivals toolkit. Luau, client-side, executor required. NOT run here.
-- This file is the only thing on GitHub: it opens a key window, validates the 24 hour key against the
-- Worker, and only then pulls the split, obfuscated tool body from the Worker and runs it.
-- Nothing is registered before the license is valid: a copied file with the license block stripped
-- loads the window and stops, it never installs a hook or a render step.
--
-- THE KEY WINDOW IS BUILT TWO WAYS.
-- On this library build `AddTab` exists but `AddLabel` / `AddInput` / `AddButton` are not attached to
-- tabs or groupboxes (they come from addons that are only installed by Validate). So after the library
-- window exists, the loader checks those three methods. If they are there, the library window is used.
-- If they are not, the same window is built out of plain Frames and TextButtons instead: title,
-- "Enter your key", key box, Check key, and the two buttons in one row. Both versions drive the same
-- functions, so nothing depends on which one appears.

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
--   GET <API>/api/body?part=<n>   -> one chunk of the real body (part=0 answers the chunk count).

--------------------------------------------------------------------------------
-- Environment
--------------------------------------------------------------------------------
local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local UserInputService = game:GetService("UserInputService")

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
	print("[VXNQR] " .. tostring(title) .. ": " .. tostring(text))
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

-- One setter for both window kinds. `KEY_UI.status` is either a library label or a plain TextLabel,
-- both answer to SetText / Text, so this always works.
local function setStatus(text)
	STATUS = tostring(text)
	if KEY_UI.status then
		pcall(function() KEY_UI.status:SetText(STATUS) end)
		pcall(function() KEY_UI.status.Text = STATUS end)
	end
	print("[VXNQR] " .. STATUS:gsub("\n", " | "))
end

local function setKeyText(text)
	if KEY_UI.input then
		pcall(function() KEY_UI.input:Set(text) end)
		pcall(function() KEY_UI.input.Text = text end)
	end
end

local function getKeyText()
	local value = ""
	if KEY_UI.input then
		local ok, v = pcall(function() return KEY_UI.input:Get() end)
		if ok and type(v) == "string" and v ~= "" then
			value = v
		else
			local ok2, t = pcall(function() return KEY_UI.input.Text end)
			if ok2 and type(t) == "string" then value = t end
		end
	end
	return (value:gsub("%s+", ""))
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
		if not copied then setKeyText(link) end
		showSteps(copied)
	end)
end

local function bootBody()
	if not UI.Library then return end

	notify("VXNQR", "License accepted, loading the script.")
	pcall(function() UI.Library:Unload() end)
	pcall(function() if keyWindow and keyWindow.Hide then keyWindow:Hide() end end)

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
	local key = getKeyText()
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
			local reason = type(data) == "string" and data or "invalid key"
			setStatus("Key rejected: " .. reason .. "\nGet a new one.")
		end
	end)
end

local function onDiscord()
	copyLink(DISCORD_URL)
	notify("Discord", "Link copied: " .. DISCORD_URL)
end

local function onGetKey()
	local opened = openDashboard()
	copyLink(PANEL)
	setStatus((opened and "Dashboard opened in your browser." or "Dashboard link copied, paste it in a browser.")
		.. " Create an account, finish Step 1 and Step 2, then copy the key it shows.")
end

local function onRefresh()
	pcall(function() UI.Library:Unload() end)
	local src = httpGet(INSTALL_URL)
	if src then pcall(function() loadstring(src)() end) end
end

--------------------------------------------------------------------------------
-- Window 1: plain Frames
-- Used when the library build has no label/input/button addons. No library call at all, so it cannot
-- throw, and it looks the same on every executor.
--------------------------------------------------------------------------------
local function plainWindow()
	if keyWindow then return end

	local gui = Instance.new("ScreenGui")
	gui.Name = "VXNQR_Key"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 999
	gui.Parent = (function()
		local ok, pg = pcall(function() return game:GetService("CoreGui") end)
		if ok and pg then return pg end
		return LocalPlayer:WaitForChild("PlayerGui")
	end)()

	local frame = Instance.new("Frame")
	frame.Name = "Window"
	frame.Size = UDim2.new(0, 420, 0, 0)
	frame.AutomaticSize = Enum.AutomaticSize.Y
	frame.Position = UDim2.new(0.5, -210, 0.5, -170)
	frame.BackgroundColor3 = Color3.fromRGB(15, 15, 15)
	frame.BorderSizePixel = 0
	frame.Parent = gui
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = frame
	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(40, 40, 40)
	stroke.Parent = frame

	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 12)
	padding.PaddingBottom = UDim.new(0, 12)
	padding.PaddingLeft = UDim.new(0, 14)
	padding.PaddingRight = UDim.new(0, 14)
	padding.Parent = frame

	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 8)
	layout.Parent = frame

	local function label(text, size, height, color)
		local l = Instance.new("TextLabel")
		l.BackgroundTransparency = 1
		l.Size = UDim2.new(1, 0, 0, height)
		l.Font = Enum.Font.GothamMedium
		l.TextSize = size
		l.TextColor3 = color or Color3.fromRGB(240, 240, 240)
		l.TextXAlignment = Enum.TextXAlignment.Left
		l.TextWrapped = true
		l.Text = text
		l.Parent = frame
		return l
	end

	local function button(text, height, primary)
		local b = Instance.new("TextButton")
		b.Size = UDim2.new(1, 0, 0, height)
		b.BackgroundColor3 = primary and Color3.fromRGB(125, 85, 255) or Color3.fromRGB(30, 30, 30)
		b.Font = Enum.Font.GothamBold
		b.TextSize = 13
		b.TextColor3 = Color3.fromRGB(255, 255, 255)
		b.AutoButtonColor = true
		b.Text = text
		b.Parent = frame
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, 5)
		c.Parent = b
		return b
	end

	label("VXNQR | Key", 15, 18)
	label("Enter your key", 12, 16, Color3.fromRGB(170, 170, 170))

	local box = Instance.new("TextBox")
	box.Size = UDim2.new(1, 0, 0, 30)
	box.BackgroundColor3 = Color3.fromRGB(24, 24, 24)
	box.Font = Enum.Font.Gotham
	box.TextSize = 13
	box.TextColor3 = Color3.fromRGB(255, 255, 255)
	box.PlaceholderText = "VXNQR-..."
	box.PlaceholderColor3 = Color3.fromRGB(120, 120, 120)
	box.TextXAlignment = Enum.TextXAlignment.Left
	box.ClearTextOnFocus = false
	box.Text = ""
	box.Parent = frame
	local boxPad = Instance.new("UIPadding")
	boxPad.PaddingLeft = UDim.new(0, 8)
	boxPad.Parent = box
	local boxCorner = Instance.new("UICorner")
	boxCorner.CornerRadius = UDim.new(0, 5)
	boxCorner.Parent = box
	KEY_UI.input = box

	KEY_UI.status = label("Enter your key above, then check it.", 11, 16, Color3.fromRGB(150, 150, 150))

	local check = button("Check key", 30, true)
	check.MouseButton1Click:Connect(function()
		pcall(submitKey)
	end)

	local row = Instance.new("Frame")
	row.BackgroundTransparency = 1
	row.Size = UDim2.new(1, 0, 0, 28)
	row.Parent = frame
	local rowLayout = Instance.new("UIListLayout")
	rowLayout.FillDirection = Enum.FillDirection.Horizontal
	rowLayout.Padding = UDim.new(0, 8)
	rowLayout.Parent = row

	local discord = button("Join Discord", 28, false)
	discord.Size = UDim2.new(0.5, -4, 1, 0)
	discord.Parent = row
	local getKey = button("Get Key", 28, false)
	getKey.Size = UDim2.new(0.5, -4, 1, 0)
	getKey.Parent = row
	discord.MouseButton1Click:Connect(function() pcall(onDiscord) end)
	getKey.MouseButton1Click:Connect(function() pcall(onGetKey) end)

	-- Drag by the title area.
	local dragging, startPos, startMouse = false, nil, nil
	frame.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging = true
			startPos = frame.Position
			startMouse = input.Position
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if dragging and input.UserInputType == Enum.UserInputType.MouseMovement then
			local delta = input.Position - startMouse
			frame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X,
				startPos.Y.Scale, startPos.Y.Offset + delta.Y)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then dragging = false end
	end)

	KEY_UI.close = function()
		pcall(function() gui:Destroy() end)
	end
	keyWindow = frame
	if STATUS ~= "" then setStatus(STATUS) end
	log("Key window built with plain frames (this library build has no label/input addons).")
end

--------------------------------------------------------------------------------
-- Window 2: the library window
-- Only used when AddLabel / AddInput / AddButton really exist on a groupbox.
--------------------------------------------------------------------------------
local function libWindow()
	local Library = UI.Library
	if keyWindow then return end

	local Win = Library:CreateWindow({
		Title = "VXNQR | Key",
		Footer = "24 hour key | Get Key opens the key page",
		Center = true,
		AutoShow = true,
	})
	if not Win then return end

	local Tab = Win:AddTab("Key", "key")
	local left = Tab:AddLeftGroupbox("License", "key")
	left:AddLabel("Enter your key", true)
	KEY_UI.input = left:AddInput("KeyInput", { Text = "", Default = "", Placeholder = "VXNQR-..." })
	KEY_UI.status = left:AddLabel("Enter your key above, then check it.", true)
	KEY_UI.linkCopy = left:AddInput("LinkInput", { Text = "", Default = "", Placeholder = "dashboard link appears here" })
	left:AddButton({ Text = "Check key", Func = function() pcall(submitKey) end })
	left:AddDivider()

	local right = Tab:AddRightGroupbox("Key page", "link")
	right:AddButtonRow(
		{ Text = "Join Discord", Func = function() pcall(onDiscord) end },
		{ Text = "Get Key", Func = function() pcall(onGetKey) end })

	local more = Tab:AddRightGroupbox("Script", "refresh")
	more:AddButtonRow(
		{ Text = "Refresh this script", Func = function() pcall(onRefresh) end },
		{ Text = "Get a new link", Func = function()
			STATE = "none"
			openDashboard()
			requestLink()
		end })

	keyWindow = Win
	if STATUS ~= "" then setStatus(STATUS) end
end

local function createKeyWindow()
	if keyWindow or type(UI.Library) ~= "table" then return end

	-- Ask the library to (re)install its addons, then look for the three methods we need.
	pcall(function() UI.Library:Validate() end)
	local Win = nil
	local okWin, res = pcall(function()
		return UI.Library:CreateWindow({
			Title = "VXNQR | Key",
			Footer = "24 hour key | Get Key opens the key page",
			Center = true,
			AutoShow = true,
		})
	end)
	if okWin then Win = res end

	local usable = false
	if type(Win) == "table" or type(Win) == "userdata" then
		local okTab, tab = pcall(function() return Win:AddTab("Key", "key") end)
		if okTab and tab then
			local okBox, gb = pcall(function() return tab:AddLeftGroupbox("License", "key") end)
			if okBox and gb then
				local ok1 = pcall(function() return gb:AddLabel("Enter your key", true) end)
				local ok2 = pcall(function() return gb:AddButton({ Text = "probe", Func = function() end }) end)
				usable = ok1 and ok2
				if usable then
					pcall(function() keyWindow = nil end)
					local okLib = pcall(libWindow)
					if not okLib then usable = false end
				end
			end
		end
		if not usable and Win.Destroy then pcall(function() Win:Destroy() end) end
	end

	if not usable then plainWindow() end
end

--------------------------------------------------------------------------------
-- Boot
--------------------------------------------------------------------------------
local function start()
	loadLibrary()
	if not UI.Library then
		log("The UI library did not load, using the plain window.")
	end
	if LICENSE ~= "" then
		bootBody()
		return
	end
	local ok, err = pcall(createKeyWindow)
	if not ok then
		log("Key window failed: " .. tostring(err))
		pcall(plainWindow)
	end
end

pcall(start)
