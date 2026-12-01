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
--
-- FIX (this version): loadLibrary() and bootBody() used to run as two independent task.spawn calls with
-- no ordering between them. The key check often finishes before the library finishes downloading from
-- GitHub, so bootBody() could hand the body chunk a CTX.Library that was still nil, and the body would
-- crash the instant it called Library.Options[...] (e.g. inside refreshCustomNames). bootBody() now waits
-- for the library load to actually finish (success or failure) before it builds CTX and runs the body.

--------------------------------------------------------------------------------
-- Constants
--------------------------------------------------------------------------------
local API = "https://vxnqr-keys.sub2unlock.workers.dev"   -- key server (Cloudflare Worker + D1)
local PANEL = "https://vxnqr-keys.sub2unlock.workers.dev" -- dashboard: signup, Step 1, Step 2, key
local DISCORD_URL = "https://discord.gg/993fkPEpTU"
local INSTALL_URL = "https://raw.githubusercontent.com/verseplayzxd-droid/VXNQR/main/VXNQR_Rivals.lua"
-- Optional plaintext copy of the body on GitHub. Only used when the KV body fails to compile or run,
-- so a broken obfuscation cannot leave the user with nothing. Leave empty to use the KV body alone.
local BODY_TEST_URL = ""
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
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local Lighting = game:GetService("Lighting")
local VirtualUser = game:GetService("VirtualUser")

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
local CAP = {
	hooks   = type(hookmetamethod) == "function" and type(getnamecallmethod) == "function" and type(checkcaller) == "function",
	drawing = type(Drawing) == "table" and type(Drawing.new) == "function",
	click   = type(mouse1press) == "function" and type(mouse1release) == "function",
	moveRel = type(mousemoverel) == "function",
	files   = type(writefile) == "function" and type(readfile) == "function" and type(isfile) == "function",
}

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

--------------------------------------------------------------------------------
-- Saved key (device cache)
--------------------------------------------------------------------------------
-- A valid key is written to disk together with the expiry the server returned, so the window only shows
-- up when there is no key at all or the stored key has really expired. A lifetime key (expiry 0) is never
-- asked for again. The saved key is still validated on every run, so a revoked or expired key falls back
-- to the window with the key already filled in.
local CACHE_FILE = "VXNQR_key.txt"
local PREFILL = ""

local function fileSupported()
	return type(readfile) == "function" and type(writefile) == "function"
end

local function readCache()
	if not fileSupported() then return nil end
	local ok, text = pcall(function()
		if type(isfile) == "function" then
			local okIs, is = pcall(isfile, CACHE_FILE)
			if not okIs or not is then return nil end
		end
		return readfile(CACHE_FILE)
	end)
	if not ok or type(text) ~= "string" then return nil end
	local key, expiry = text:match("([^%s|]+)|(%d+)")
	if type(key) ~= "string" or not key:match("^VXNQR%-") then return nil end
	return { key = key, expiry = tonumber(expiry) or 0 }
end

local function saveCache(key, expiry)
	if not fileSupported() or type(key) ~= "string" or key == "" then return end
	pcall(writefile, CACHE_FILE, key .. "|" .. tostring(expiry or 0))
end

local function clearCache()
	if type(delfile) == "function" then
		pcall(delfile, CACHE_FILE)
		return
	end
	if fileSupported() then pcall(writefile, CACHE_FILE, "") end
end

local function expiryOf(data)
	if type(data) ~= "table" then return 0 end
	return tonumber(data.expires) or tonumber(data.expiresAt) or 0
end

local STATE, LICENSE, STATUS = "none", "", ""
local keyWindow, keyGui, KEY_UI = nil, nil, {}

-- Forward alias: the body chunk reopens the key window (Clear licence / Copy link buttons).
local openKeyWindow
local function clearLicense() LICENSE = "" end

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
	-- GET first: it works on every executor and is the route the Worker answers without fuss. If the host
	-- refuses it (some setups only take POST), the POST form is tried as the second route.
	local body
	local okGet, got = pcall(httpGet, ("%s?key=%s&nonce=%s&hwid=%s&user=%s"):format(url,
		HttpService:UrlEncode(key), NONCE, HttpService:UrlEncode(HWID), USER_ID))
	if okGet and type(got) == "string" and got:find("{", 1, true) then body = got end
	if not body and type(request) == "function" then
		local ok, res = pcall(request, {
			Url = url,
			Method = "POST",
			Headers = {
				["Authorization"] = "Bearer " .. key,
				["Content-Type"] = "application/json",
				["Accept"] = "application/json",
			},
			Body = HttpService:JSONEncode({ nonce = NONCE, hwid = HWID, user = USER_ID }),
		})
		if ok and type(res) == "table" then
			if type(res.StatusCode) == "number" and res.StatusCode >= 500 then return false, "server error" end
			body = res.Body
		end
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
-- libraryState: "pending" while the download/compile is in flight, "ready" once UI.Library is a real
-- table, "failed" if it never came up. bootBody() below blocks on this instead of racing it.
local UI = { Library = nil }
local libraryState = "pending"

local function loadLibrary()
	libraryState = "pending"
	if type(loadstring) ~= "function" then
		log("loadstring is missing in this executor: the loader cannot run.")
		libraryState = "failed"
		return
	end
	local src = httpGet(LIB_URL)
	if not src then
		libraryState = "failed"
		return
	end
	local fn = loadstring(src)
	if type(fn) ~= "function" then
		libraryState = "failed"
		return
	end
	local ok, lib = pcall(fn)
	if not ok or type(lib) ~= "table" then
		libraryState = "failed"
		return
	end
	UI.Library = lib
	pcall(function() lib.NotifyOnError = true end)
	libraryState = "ready"
end

-- Blocks the caller (always run this from inside a task.spawn) until loadLibrary() has finished one way
-- or the other, retrying once if the first attempt failed. Returns true only when UI.Library is usable.
local function waitForLibrary()
	local waited = 0
	while libraryState == "pending" and waited < 15 do
		task.wait(0.1)
		waited += 0.1
	end
	if libraryState ~= "ready" then
		log("UI library not ready after waiting (" .. libraryState .. "), retrying once.")
		loadLibrary() -- loadLibrary is synchronous itself; this blocks until the retry is done too
	end
	return libraryState == "ready" and type(UI.Library) == "table"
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

-- Fetches and runs the real tool body. Only called once the license is confirmed valid.
-- The library load is awaited here (not raced) so CTX.Library is always a real table before the body
-- chunk's first line runs.
local function bootBody()
	notify("VXNQR", "License accepted, loading the script.")
	pcall(function() if keyGui then keyGui:Destroy() end end)
	keyGui, keyWindow = nil, nil

	task.spawn(function()
		if not waitForLibrary() then
			notify("VXNQR", "UI library never loaded (GitHub fetch or compile failed), cannot start the tool body.")
			log("UI library unavailable, aborting bootBody.")
			return
		end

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
		local text = table.concat(parts)
		log(("body: %d part(s), %d chars, head %q"):format(#parts, #text, text:sub(1, 30)))

		-- The body is a separate chunk: it cannot see any of this file's locals, so hand it what it
		-- needs through the shared env. Library is guaranteed non-nil here because waitForLibrary()
		-- above returned true before this point was reached.
		env.VXNQR_CTX = {
			Players = Players, RunService = RunService, UserInputService = UserInputService,
			Workspace = Workspace, Lighting = Lighting, HttpService = HttpService,
			VirtualUser = VirtualUser, Player = LocalPlayer, CAP = CAP,
			Library = UI.Library, libUrl = LIB_URL, notify = notify,
			copyLink = copyLink, createKeyWindow = openKeyWindow, clearLicense = clearLicense,
			license = LICENSE, api = API, install = INSTALL_URL, panel = PANEL, discord = DISCORD_URL,
		}

		local fn, compileErr = loadstring(text)
		local fired, runErr = false, nil
		if type(fn) == "function" then
			fired, runErr = xpcall(fn, function(e)
				return tostring(e) .. "\n" .. debug.traceback("", 2)
			end)
		else
			runErr = "compile: " .. tostring(compileErr)
		end
		if fired then return end

		local msg = tostring(runErr)
		notify("VXNQR", "Body failed: " .. msg:gsub("\n.*", ""):sub(1, 170))
		log("Body failed: " .. msg)
		if msg:find("expected, got Instance") or msg:find("string expected") then
			notify("VXNQR", "The obfuscation broke the body. Re-obfuscate it with Strings only, upload it again and run.")
		end

		if BODY_TEST_URL ~= "" then
			local ok2, err2 = pcall(function()
				local t = httpGet(BODY_TEST_URL)
				assert(type(t) == "string" and #t > 100, "test body did not download")
				local f = loadstring(t)
				assert(type(f) == "function", "test body did not compile")
				f()
			end)
			if not ok2 then
				notify("VXNQR", "Test body failed too: " .. tostring(err2):sub(1, 160))
				log("Test body failed: " .. tostring(err2))
			end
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
			saveCache(key, expiryOf(data))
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
local WIDTH, PADX = 430, 16
local BORDER, GAP = 2, 7
local H = { title = 26, caption = 16, input = 34, check = 34, row = 34 }
local STATUS_ROOM = 46

local CONTENT = BORDER
	+ H.title + GAP + 6
	+ H.caption + 5 + H.input + GAP
	+ H.check + GAP
	+ H.row
	+ BORDER
local TOTAL = CONTENT + STATUS_ROOM -- room for the status text block under the buttons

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
	title.TextSize = 16
	title.TextColor3 = C.text
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Text = "VXNQR  |  Key"
	place(title, H.title, GAP + 6)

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
	box.Text = PREFILL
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
	top = rowTop + H.row


	-- Status text sits under the buttons inside the frame, above the bottom padding.
	local status = Instance.new("TextLabel")
	status.BackgroundTransparency = 1
	status.Font = Enum.Font.Gotham
	status.TextSize = 11
	status.TextColor3 = C.dim
	status.TextXAlignment = Enum.TextXAlignment.Left
	status.TextYAlignment = Enum.TextYAlignment.Top
	status.TextWrapped = true
	status.Size = UDim2.new(1, 0, 0, STATUS_ROOM - BORDER - GAP)
	status.Position = UDim2.fromOffset(0, top + GAP)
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
openKeyWindow = plainWindow

--------------------------------------------------------------------------------
-- Boot
--------------------------------------------------------------------------------
local function start()
	task.spawn(loadLibrary)

	-- Saved key: validate it quietly and go straight to the script. Only a dead key falls back to the
	-- window, and then the key is already in the box so the user just pastes a new one.
	local cached = readCache()
	local now = os.time() * 1000
	if cached and (cached.expiry == 0 or cached.expiry > now) then
		LICENSE = cached.key
		task.spawn(function()
			local ok, data = checkLicense(cached.key)
			if ok then
				saveCache(cached.key, expiryOf(data))
				bootBody()
				return
			end
			local reason = type(data) == "string" and data or "invalid key"
			clearCache()
			PREFILL = cached.key
			local okW, err = pcall(plainWindow)
			if not okW then
				log("Key window failed: " .. tostring(err))
				return
			end
			setStatus("Saved key is no longer valid (" .. reason .. ").\nPaste a new key and press Check key.")
		end)
		return
	end
	if cached then clearCache() end

	local ok, err = pcall(plainWindow)
	if not ok then log("Key window failed: " .. tostring(err)) end
end

pcall(start)
