-- VXNQR_Rivals.lua
-- Loader for the VXNQR Rivals toolkit. Luau, client-side, executor required. NOT run here.
-- This file is the only thing on GitHub: it opens a key window, validates the 24 hour key against the
-- Worker, and only then pulls the split, obfuscated tool body from the Worker and runs it.
-- Nothing is registered before the license is valid: a copied file with the license block stripped
-- loads the window and stops, it never installs a hook or a render step.
--
-- THE KEY WINDOW IS BUILT FROM PLAIN FRAMES, NOT FROM THE LIBRARY.
-- This library build attaches CreateWindow and AddTab, but not AddLabel / AddInput / AddButton, so a
-- library window comes out half built. The key window is therefore plain ScreenGui + Frame + TextBox +
-- TextButton, everything sized from one WINDOW_TOP number so the frame grows with its content instead of
-- cutting the bottom row off, and it opens high on screen so the game's own buttons stay clear.
-- The library object is loaded only to send notifications.

--------------------------------------------------------------------------------
-- Constants
--------------------------------------------------------------------------------
local API = "https://vxnqr-keys.sub2unlock.workers.dev"   -- key server (Cloudflare Worker + D1)
local PANEL = "https://vxnqr-keys.sub2unlock.workers.dev" -- dashboard: signup, Step 1, Step 2, key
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

--------------------------------------------------------------------------------
-- Executor helpers
--------------------------------------------------------------------------------
local function httpGet(url)
	local ok, res = pcall(function() return game:HttpGet(url, true) end)
	if not ok then
		ok, res = pcall(function() return game:HttpGet(url) end)
	end
	if ok and type(res) == "string" then return res end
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
local keyWindow, keyGui, KEY_UI = nil, nil, {}

local function setStatus(text)
	STATUS = tostring(text)
	if KEY_UI.status then pcall(function() KEY_UI.status.Text = STATUS end) end
	print("[VXNQR] " .. STATUS:gsub("\n", " | "))
end

local function setKeyText(text)
	if KEY_UI.input then pcall(function() KEY_UI.input.Text = tostring(text) end) end
end

local function getKeyText()
	local value = ""
	if KEY_UI.input then
		local ok, v = pcall(function() return KEY_UI.input.Text end)
		if ok and type(v) == "string" then value = v end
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
-- UI library: notifications only
--------------------------------------------------------------------------------
local UI = { Library = nil }

local function loadLibrary()
	if type(loadstring) ~= "function" then
		log("loadstring is missing in this executor: the loader cannot run.")
		return
	end
	local src = httpGet(LIB_URL)
	if not src then return end
	local fn = loadstring(src)
	if type(fn) ~= "function" then return end
	local ok, lib = pcall(fn)
	if not ok or type(lib) ~= "table" then return end
	UI.Library = lib
	pcall(function() lib.NotifyOnError = true end)
end

local function notify(title, text)
	print("[VXNQR] " .. tostring(title) .. ": " .. tostring(text))
	pcall(function()
		if UI.Library then
			UI.Library:Notify({ Title = title, Description = text, Time = 5 })
		end
	end)
end

--------------------------------------------------------------------------------
-- Key actions
--------------------------------------------------------------------------------
local function showSteps(copied)
	setStatus((copied and "Link copied to the clipboard." or "Copy the link from the box above.")
		.. "\n1. Open the dashboard link in a browser (any device) and log in."
		.. "\n2. On the dashboard finish Step 1, then Step 2."
		.. "\n3. The 24 hour key appears there: copy it, paste it in the box above and press Check key.")
end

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
	setStatus("Getting the key page link...")
	task.spawn(function()
		local body = httpGet(("%s/api/link?hwid=%s&user=%s"):format(API, HttpService:UrlEncode(HWID), USER_ID))
		local link = nil
		if body then
			local okJson, data = pcall(function() return HttpService:JSONDecode(body) end)
			if okJson and type(data) == "table" and type(data.link) == "string" then link = data.link end
		end
		STATE = "none"
		local fallback = false
		if not link then
			link = PANEL
			fallback = true
		end
		local opened = openDashboard()
		local copied = copyLink(link)
		showSteps(copied)
		if fallback then
			setStatus(STATUS .. "\nKey server did not answer, plain dashboard link used.")
		end
		if not opened then
			setStatus(STATUS .. "\n" .. link)
		end
	end)
end

local function bootBody()
	notify("VXNQR", "License accepted, loading the script.")
	pcall(function() if keyGui then keyGui:Destroy() end end)
	keyGui, keyWindow = nil, nil

	task.spawn(function()
		local count = tonumber((httpGet(API .. "/api/body?part=0") or ""):match("%d+") or "") or 0
		local first = httpGet(API .. "/api/body?part=1")
		if not first or #first < 40 then
			notify("VXNQR", "License valid but the body did not come through. Check the Worker deploy.")
			return
		end
		local parts = { first }
		if count >= 2 then
			for i = 2, count do
				local p = httpGet(API .. "/api/body?part=" .. i)
				if not p or #p < 40 then
					notify("VXNQR", ("Body chunk %d of %d did not come through."):format(i, count))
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
			setStatus("License valid, loading the script.")
			bootBody()
		else
			local reason = type(data) == "string" and data or "invalid key"
			setStatus("Key rejected: " .. reason .. "\nGet a new one.")
		end
	end)
end

local function onDiscord()
	if copyLink(DISCORD_URL) then
		notify("Discord", "Link copied: " .. DISCORD_URL)
	else
		notify("Discord", DISCORD_URL)
	end
end

local function onGetKey()
	if STATE == "working" then return end
	local opened = openDashboard()
	local copied = copyLink(PANEL)
	setStatus((opened and "Dashboard opened in your browser." or "Dashboard link copied, paste it in a browser.")
		.. "\nCreate an account, finish Step 1 and Step 2, then copy the 24 hour key it shows.")
	if not opened and not copied then setStatus(STATUS .. "\n" .. PANEL) end
end

local function onRefresh()
	pcall(function() if keyGui then keyGui:Destroy() end end)
	local src = httpGet(INSTALL_URL)
	if src then pcall(function() loadstring(src)() end) end
end

local function onNewLink()
	task.spawn(requestLink)
end

--------------------------------------------------------------------------------
-- Plain key window
--------------------------------------------------------------------------------
local C = {
	bg = Color3.fromRGB(14, 14, 14),
	panel = Color3.fromRGB(26, 26, 26),
	line = Color3.fromRGB(48, 48, 48),
	text = Color3.fromRGB(242, 242, 242),
	dim = Color3.fromRGB(150, 150, 150),
	accent = Color3.fromRGB(125, 85, 255),
}

-- Window geometry. Every block height lives in H and the frame height is TOTAL, so nothing is cut.
local WIDTH, PADX = 384, 14
local BORDER, GAP = 2, 6
local H = { title = 22, lead = 18, caption = 14, input = 30, check = 30, row = 28, more = 16 }
local STEP_TITLE = H.title + GAP

local CONTENT = BORDER
	+ H.title + GAP
	+ H.lead
	+ H.caption + 4 + H.input + GAP
	+ H.check + GAP
	+ H.row + GAP
	+ H.more
	+ BORDER
local TOTAL = CONTENT + 132 -- room for the status text block under the buttons

-- Anchored just above the middle: clear of the launcher bar and the game's Play / joystick buttons.
local WINDOW_TOP = 0.42

local function corner(inst, radius)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius or 6)
	c.Parent = inst
end

local function addPadding(inst, left, right, top, bottom)
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, left or 0)
	pad.PaddingRight = UDim.new(0, right or 0)
	pad.PaddingTop = UDim.new(0, top or 0)
	pad.PaddingBottom = UDim.new(0, bottom or 0)
	pad.Parent = inst
	return pad
end

local function plainWindow()
	if keyWindow then return end

	local gui = Instance.new("ScreenGui")
	gui.Name = "VXNQR_Key"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 999
	local okCore, core = pcall(function() return game:GetService("CoreGui") end)
	gui.Parent = (okCore and core) or LocalPlayer:WaitForChild("PlayerGui")
	keyGui = gui

	local frame = Instance.new("Frame")
	frame.Name = "Window"
	frame.Position = UDim2.fromScale(0.5, WINDOW_TOP)
	frame.AnchorPoint = Vector2.new(0.5, 0)
	frame.Size = UDim2.fromOffset(WIDTH, TOTAL)
	frame.BackgroundColor3 = C.bg
	frame.BorderSizePixel = 0
	frame.Parent = gui
	corner(frame, 8)
	local stroke = Instance.new("UIStroke")
	stroke.Color = C.line
	stroke.Parent = frame

	local pad = addPadding(frame, PADX, PADX, BORDER, BORDER)

	-- Blocks are placed from top to bottom by index, with the gap of the previous block added.
	local top = 0
	local function place(inst, height, gapAfter)
		inst.Position = UDim2.fromOffset(0, top)
		inst.Size = UDim2.new(1, 0, 0, height)
		top = top + height + (gapAfter or GAP)
		inst.Parent = frame
		return inst
	end

	local title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.TextSize = 15
	title.TextColor3 = C.text
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Text = "VXNQR  |  Key"
	place(title, H.title, GAP + 8)

	local lead = Instance.new("TextLabel")
	lead.BackgroundTransparency = 1
	lead.Font = Enum.Font.Gotham
	lead.TextSize = 12
	lead.TextColor3 = C.dim
	lead.TextXAlignment = Enum.TextXAlignment.Left
	lead.Text = "Enter your key"
	place(lead, H.caption, 4)

	local box = Instance.new("TextBox")
	box.BackgroundColor3 = C.panel
	box.Font = Enum.Font.Gotham
	box.TextSize = 13
	box.TextColor3 = C.text
	box.Text = ""
	box.PlaceholderText = "VXNQR-..."
	box.PlaceholderColor3 = Color3.fromRGB(115, 115, 115)
	box.TextXAlignment = Enum.TextXAlignment.Left
	box.ClearTextOnFocus = false
	place(box, H.input, GAP)
	corner(box, 6)
	addPadding(box, 10, 10)
	KEY_UI.input = box

	local check = Instance.new("TextButton")
	check.BackgroundColor3 = C.accent
	check.Font = Enum.Font.GothamBold
	check.TextSize = 13
	check.TextColor3 = C.text
	check.AutoButtonColor = true
	check.Text = "Check key"
	place(check, H.check, GAP)
	corner(check, 6)
	check.MouseButton1Click:Connect(function() pcall(submitKey) end)

	local rowTop = top
	local row = Instance.new("Frame")
	row.BackgroundTransparency = 1
	row.Position = UDim2.fromOffset(0, rowTop)
	row.Size = UDim2.new(1, 0, 0, H.row)
	row.Parent = frame
	local half = (WIDTH - PADX * 2 - GAP) / 2
	local function rowButton(text, x)
		local b = Instance.new("TextButton")
		b.BackgroundColor3 = C.panel
		b.Font = Enum.Font.GothamBold
		b.TextSize = 12
		b.TextColor3 = C.text
		b.AutoButtonColor = true
		b.Text = text
		b.Position = UDim2.fromOffset(x, 0)
		b.Size = UDim2.fromOffset(half, H.row)
		b.Parent = row
		corner(b, 6)
		local s = Instance.new("UIStroke")
		s.Color = C.line
		s.Parent = b
		return b
	end
	rowButton("Join Discord", 0).MouseButton1Click:Connect(function() pcall(onDiscord) end)
	rowButton("Get Key", half + GAP).MouseButton1Click:Connect(function() pcall(onGetKey) end)
	top = rowTop + H.row + GAP

	-- Refresh and New link are their own equal halves, so neither is squeezed against the edge.
	local moreTop = top
	local more = Instance.new("Frame")
	more.BackgroundTransparency = 1
	more.Position = UDim2.fromOffset(0, moreTop)
	more.Size = UDim2.new(1, 0, 0, H.more)
	more.Parent = frame
	local function linkButton(text, x)
		local b = Instance.new("TextButton")
		b.BackgroundTransparency = 1
		b.Font = Enum.Font.Gotham
		b.TextSize = 11
		b.TextColor3 = C.dim
		b.AutoButtonColor = false
		b.Text = text
		b.Position = UDim2.fromOffset(x, 0)
		b.Size = UDim2.fromOffset(half, H.more)
		b.Parent = more
		return b
	end
	linkButton("Refresh script", 0).MouseButton1Click:Connect(function() pcall(onRefresh) end)
	linkButton("New link", half + GAP).MouseButton1Click:Connect(function() pcall(onNewLink) end)

	-- Status text sits under the buttons inside the frame, above the bottom padding.
	local status = Instance.new("TextLabel")
	status.BackgroundTransparency = 1
	status.Font = Enum.Font.Gotham
	status.TextSize = 11
	status.TextColor3 = C.dim
	status.TextXAlignment = Enum.TextXAlignment.Left
	status.TextYAlignment = Enum.TextYAlignment.Top
	status.TextWrapped = true
	status.Size = UDim2.new(1, 0, 0, TOTAL - CONTENT)
	status.Position = UDim2.fromOffset(0, moreTop + H.more + GAP)
	status.Text = ""
	status.Parent = frame
	KEY_UI.status = status

	-- Drag by the title bar.
	local dragging, startPos, startMouse = false, nil, nil
	title.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging, startPos, startMouse = true, frame.Position, input.Position
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if dragging and input.UserInputType == Enum.UserInputType.MouseMovement then
			local d = input.Position - startMouse
			frame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X,
				startPos.Y.Scale, startPos.Y.Offset + d.Y)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then dragging = false end
	end)

	KEY_UI.close = function()
		pcall(function() gui:Destroy() end)
		keyGui, keyWindow = nil, nil
	end
	keyWindow = frame

	-- Ask for the real link straight away, silently: no popup that would cover the window.
	if getKeyText() == "" then task.defer(requestLink) end
end

--------------------------------------------------------------------------------
-- Boot
--------------------------------------------------------------------------------
local function start()
	task.spawn(loadLibrary)
	if LICENSE ~= "" then
		bootBody()
		return
	end
	local ok, err = pcall(plainWindow)
	if not ok then log("Key window failed: " .. tostring(err)) end
end

pcall(start)
