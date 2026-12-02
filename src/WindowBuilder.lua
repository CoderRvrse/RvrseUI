-- WindowBuilder.lua
-- Creates and manages the main window structure
-- This is the largest module, responsible for building the entire UI hierarchy

local WindowBuilder = {}

-- The community invite the Discord badge copies, for hubs that do not name
-- their own with `DiscordInvite` in CreateWindow.
--
-- RvrseUI is loaded live by hubs we do not own, so this is the one string in
-- the library that points at somebody's community, and every hub that does not
-- set its own carries it. A never expiring invite is the ONLY kind that belongs
-- here: a 7-day link dies a week after a hub ships, and nobody finds out,
-- because a dead invite looks exactly like a working one until someone taps it.
--
-- Verified permanent when it went in (Discord reports expires_at: null).
-- A hub opts out with `DiscordInvite = false`, and names its own with a string.
-- Defined in UIHelpers so the key window reads the very same value; see
-- UIHelpers.resolveDiscordInvite for why that matters.

-- Dependencies will be injected via Initialize()
local Theme, Animator, State, Config, UIHelpers, Icons, TabBuilder, SectionBuilder, WindowManager, NotificationsService
local Debug, Obfuscation, Hotkeys, Version, Elements, OverlayLayer, Overlay, KeySystem, Particles, Layers

-- Roblox services (will be injected)
local UIS, GuiService, RS, PlayerGui, HttpService, RunService

function WindowBuilder:Initialize(deps)
	-- Inject all dependencies
	Theme = deps.Theme
	Animator = deps.Animator
	State = deps.State
	Config = deps.Config
	UIHelpers = deps.UIHelpers
	Icons = deps.Icons
	TabBuilder = deps.TabBuilder
	SectionBuilder = deps.SectionBuilder
	WindowManager = deps.WindowManager
	NotificationsService = deps.Notifications
	Debug = deps.Debug
	Obfuscation = deps.Obfuscation
	Hotkeys = deps.Hotkeys
	Version = deps.Version
	Elements = deps.Elements
	OverlayLayer = deps.OverlayLayer
	Overlay = deps.Overlay
	KeySystem = deps.KeySystem
	Particles = deps.Particles
	Layers = deps.Layers

	-- Services
	UIS = deps.UIS
	GuiService = deps.GuiService
	RS = deps.RS
	PlayerGui = deps.PlayerGui
	HttpService = deps.HttpService
	RunService = deps.RunService
end

-- Extract all the CreateWindow logic from RvrseUI.lua lines 1293-3922
function WindowBuilder:CreateWindow(RvrseUI, cfg, host)
	cfg = cfg or {}

	-- ✅ v4.6.0: CreateWindow{ AlwaysOnTop = true } moves RvrseUI's screens out of
	-- PlayerGui into the executor's hidden folder / CoreGui: above every game
	-- screen whatever its DisplayOrder, and out of the game's sight. Off by
	-- default: hubs that look for the window in PlayerGui keep working.
	if Layers and cfg.AlwaysOnTop ~= nil then
		Layers:SetOnTop(cfg.AlwaysOnTop == true)
	end

	-- Closing the last window tears the shared services down (no trace left);
	-- bring them back if this script opens a new window afterwards.
	if Overlay and Overlay.Revive then
		Overlay:Revive()
	end
	if Hotkeys and Hotkeys.Init then
		Hotkeys:Init()
	end

	-- ============================================
	-- KEY SYSTEM VALIDATION (BLOCKING)
	-- ============================================
	if cfg.KeySystem then
		Debug.printf("[KeySystem] Key system enabled, processing...")

		-- Process key system (BLOCKS until validated or failed)
		local success, message = KeySystem:Process(cfg, function(validated, msg)
			Debug.printf("[KeySystem] Validation result: %s - %s", tostring(validated), msg or "nil")
		end)

		if not success then
			Debug.printf("[KeySystem] Key validation failed: %s", tostring(message or "No attempts remaining"))
			-- Why the window is not opening: the player closed the key window, or
			-- the key was refused once too often. Passed to whatever was hooked to
			-- the window's close so a shutdown can say which it was.
			local closeReason = message or KeySystem.ClosedReason
			
			-- Return a dummy window object with no-op methods to prevent script errors
			-- This allows user scripts to continue without crashing
			local DummySection = {
				CreateButton = function() return {} end,
				CreateToggle = function() return {} end,
				CreateSlider = function() return {} end,
				CreateDropdown = function() return {} end,
				CreateKeybind = function() return {} end,
				CreateTextBox = function() return {} end,
				CreateColorPicker = function() return {} end,
				CreateLabel = function() return {} end,
				CreateParagraph = function() return {} end,
				CreateDivider = function() return {} end,
				CreateFilterableList = function() return {} end
			}
			local DummyTab = {
				CreateSection = function() return DummySection end
			}
			local DummyWindow = {
				CreateTab = function() return DummyTab end,
				Show = function() end,
				Destroy = function() end,
				SetTheme = function() end,
				Minimize = function() end,
				Restore = function() end,
				-- The window never opened, so anything hooked to its close must run
				-- NOW -- this is the call that arms a hub's shutdown. While this was
				-- a no-op, a player who closed the key window (or ran out of
				-- attempts) left the hub's own loops running with nothing able to
				-- stop them: the hub had been refused, but it had not stopped.
				OnClose = function(_, fn)
					if type(fn) ~= "function" then
						return
					end
					local ok, err = pcall(fn, closeReason)
					if not ok then
						warn("[RvrseUI] close hook error:", err)
					end
				end,
				Track = function(_, item) return item end,
				IsDestroyed = function() return true end,

				-- EVERY method the real window has must exist here too, or a hub
				-- that calls one CRASHES the moment a player closes the key
				-- window. That is not hypothetical: SelectTab was missing, and on
				-- a real device closing the key screen gave
				--
				--   attempt to call missing method 'SelectTab' of table
				--
				-- straight after "[RvrseUI] Key system: key window closed". Every
				-- hub that calls Window:SelectTab (UniversalHub v2 does, and it
				-- has since 4.5.1) died there -- and anything the hub meant to do
				-- after that line, INCLUDING ARMING ITS SHUTDOWN, never ran.
				--
				-- TestTheDummyWindowCanDoEverythingARealOneCan (the `dummyparity`
				-- headless scenario) compares this table against the real window
				-- and fails if a new method is ever added without one here.
				SelectTab = function() return false end,
				SetTitle = function() end,
				Hide = function() end,
				SetIcon = function() end,
				SetTokenIcon = function() end,
				GetTokenIcon = function() return nil end
			}
			warn("[RvrseUI] Key system: " .. tostring(closeReason) .. " - window not opened")
			return DummyWindow
		end

		Debug.printf("[KeySystem] Key validated successfully, proceeding to window creation")
	end

	local overlayLayer = Overlay and Overlay:GetLayer() or OverlayLayer

	-- ============================================
	-- LIFECYCLE (v4.5.0)
	-- Everything this window starts — global input/Heartbeat listeners, overlay
	-- panels, lock listeners, and whatever the script hands to Window:Track() —
	-- is registered here and released by ONE teardown, however the window
	-- closes: X button, Window:Destroy(), RvrseUI:Destroy() or the destroy key.
	-- ============================================
	local Lifecycle = {
		destroyed = false,
		reason = nil,
		turnOffToggles = cfg.TurnOffTogglesOnClose == true,
		_items = {},
		_closeCallbacks = {},
		_toggleOffs = {},
	}

	local function releaseItem(item)
		local kind = typeof(item)
		if kind == "RBXScriptConnection" then
			if item.Connected then
				item:Disconnect()
			end
		elseif kind == "Instance" then
			item:Destroy()
		elseif kind == "thread" then
			if item ~= coroutine.running() and coroutine.status(item) ~= "dead" then
				task.cancel(item)
			end
		elseif kind == "function" then
			item()
		elseif kind == "table" then
			if type(item.Disconnect) == "function" then
				item:Disconnect()
			elseif type(item.Destroy) == "function" then
				item:Destroy()
			end
		end
	end

	-- Track a connection, Instance, thread, cleanup function, or any object with
	-- :Disconnect()/:Destroy(). Released when the window closes (immediately if
	-- it already has).
	function Lifecycle:Track(item)
		if item == nil then
			return item
		end
		if self.destroyed then
			local ok, err = pcall(releaseItem, item)
			if not ok then
				warn("[RvrseUI] cleanup error:", err)
			end
			return item
		end
		table.insert(self._items, item)
		return item
	end

	-- Add fn to a shared listener list (e.g. RvrseUI._lockListeners) and take it
	-- back out when this window closes, so other windows never call into it.
	function Lifecycle:AddListener(list, fn)
		table.insert(list, fn)
		self:Track(function()
			local index = table.find(list, fn)
			if index then
				table.remove(list, index)
			end
		end)
		return fn
	end

	-- Toggles register how to switch themselves off (used by TurnOffTogglesOnClose)
	function Lifecycle:RegisterToggleOff(fn)
		table.insert(self._toggleOffs, fn)
	end

	function Lifecycle:ReleaseAll()
		local items = self._items
		self._items = {}
		for i = #items, 1, -1 do
			local ok, err = pcall(releaseItem, items[i])
			if not ok then
				warn("[RvrseUI] cleanup error:", err)
			end
		end
	end

	if type(cfg.OnClose) == "function" then
		table.insert(Lifecycle._closeCallbacks, cfg.OnClose)
	end

	local teardownWindow -- assigned once the window is built (forward-declared for the X button)
	local windowCustomHost = nil -- ScreenGui made for cfg.Container; removed with the window

	Debug.printf("=== CREATEWINDOW THEME DEBUG ===")

	-- IMPORTANT: Load saved theme FIRST before applying precedence
	if RvrseUI.ConfigurationSaving and RvrseUI.ConfigurationFileName then
		local fullPath = RvrseUI.ConfigurationFileName
		if RvrseUI.ConfigurationFolderName then
			fullPath = RvrseUI.ConfigurationFolderName .. "/" .. RvrseUI.ConfigurationFileName
		end

		Debug.printf("🔍 PRE-LOAD VERIFICATION (CreateWindow)")
		Debug.printf("PRE-LOAD PATH:", fullPath)
		Debug.printf("CONFIG INSTANCE:", tostring(RvrseUI))

		if type(readfile) ~= "function" then
			Debug.printf("[FS] readfile unavailable - skipping config pre-load")
		else
			local success, existingConfig = pcall(readfile, fullPath)
			if success and existingConfig then
				local decodeOk, decoded = pcall(HttpService.JSONDecode, HttpService, existingConfig)
				if decodeOk and typeof(decoded) == "table" then
					Debug.printf("PRE-LOAD VALUE: _RvrseUI_Theme =", decoded._RvrseUI_Theme or "nil")
					if decoded._RvrseUI_Theme then
						RvrseUI._savedTheme = decoded._RvrseUI_Theme
						Debug.printf("✅ Pre-loaded saved theme from config:", RvrseUI._savedTheme)
					end
				else
					Debug.printf("PRE-LOAD: JSON decode failed:", decoded)
				end
			else
				Debug.printf("PRE-LOAD readfile failed:", existingConfig)
			end
		end
	end

	Debug.printf("RvrseUI._savedTheme:", RvrseUI._savedTheme)
	Debug.printf("cfg.Theme:", cfg.Theme)
	Debug.printf("Theme.Current before:", Theme.Current)

	-- Deterministic precedence: saved theme wins, else cfg.Theme, else default
	local finalTheme = RvrseUI._savedTheme or cfg.Theme or "Dark"
	local source = RvrseUI._savedTheme and "saved" or (cfg.Theme and "cfg") or "default"

	-- Apply theme (does NOT mark dirty - this is initialization)
	Theme:Apply(finalTheme)

	Debug.printf("🎯 FINAL THEME APPLICATION")
	Debug.printf("✅ Applied theme (source=" .. source .. "):", finalTheme)
	Debug.printf("Theme.Current after:", Theme.Current)
	Debug.printf("Theme._dirty:", Theme._dirty)

	-- Assert valid theme
	assert(Theme.Current == "Dark" or Theme.Current == "Light", "Invalid Theme.Current at end of init: " .. tostring(Theme.Current))

	local pal = Theme:Get()

	-- Configuration system setup
	local autoSaveEnabled = true

	if cfg.ConfigurationSaving then
		if typeof(cfg.ConfigurationSaving) == "string" then
			RvrseUI.ConfigurationSaving = true
			RvrseUI.ConfigurationFileName = cfg.ConfigurationSaving .. ".json"
			RvrseUI.ConfigurationFolderName = "RvrseUI/Configs"
			Debug.printf("📂 Named profile mode:", cfg.ConfigurationSaving)
		elseif typeof(cfg.ConfigurationSaving) == "table" then
			RvrseUI.ConfigurationSaving = cfg.ConfigurationSaving.Enabled or true
			RvrseUI.ConfigurationFileName = cfg.ConfigurationSaving.FileName or "RvrseUI_Config.json"
			RvrseUI.ConfigurationFolderName = cfg.ConfigurationSaving.FolderName
			autoSaveEnabled = cfg.ConfigurationSaving.AutoSave ~= false
			Debug.printf("Configuration saving enabled:", RvrseUI.ConfigurationFolderName and (RvrseUI.ConfigurationFolderName .. "/" .. RvrseUI.ConfigurationFileName) or RvrseUI.ConfigurationFileName)
		elseif cfg.ConfigurationSaving == true then
			local lastConfig, lastTheme = RvrseUI:GetLastConfig()
			if lastConfig then
				Debug.printf("📂 Auto-loading last config:", lastConfig)
				local folder, file = lastConfig:match("^(.*)/([^/]+)$")
				if folder and file then
					RvrseUI.ConfigurationFolderName = folder
					RvrseUI.ConfigurationFileName = file
				else
					RvrseUI.ConfigurationFolderName = nil
					RvrseUI.ConfigurationFileName = lastConfig
				end
				RvrseUI.ConfigurationSaving = true

				if lastTheme then
					RvrseUI._savedTheme = lastTheme
					Debug.printf("📂 Overriding theme with last saved:", lastTheme)
				end
			else
				RvrseUI.ConfigurationSaving = true
				RvrseUI.ConfigurationFileName = "RvrseUI_Config.json"
				Debug.printf("📂 No last config, using default")
			end
		end
	end

	Config.ConfigurationSaving = RvrseUI.ConfigurationSaving
	Config.ConfigurationFileName = RvrseUI.ConfigurationFileName
	Config.ConfigurationFolderName = RvrseUI.ConfigurationFolderName
	Config.AutoSaveEnabled = autoSaveEnabled
	RvrseUI.AutoSaveEnabled = autoSaveEnabled

	local name = cfg.Name or "RvrseUI"
	local toggleKey = UIHelpers.coerceKeycode(cfg.ToggleUIKeybind or "K")
	RvrseUI.UI:BindToggleKey(toggleKey)

	local escapeKey = cfg.EscapeKey or Enum.KeyCode.Backspace
	if type(escapeKey) == "string" then
		escapeKey = UIHelpers.coerceKeycode(escapeKey)
	end
	RvrseUI.UI:BindEscapeKey(escapeKey)

	-- Container selection
	local windowHost = host

	if cfg.Container then
		local customHost = Instance.new("ScreenGui")
		customHost.Name = "_TestModule_" .. name:gsub("%s", "")
		customHost.ResetOnSpawn = false
		customHost.IgnoreGuiInset = false
		customHost.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
		customHost.DisplayOrder = cfg.DisplayOrder or 100000

		local containerTarget = nil

		if typeof(cfg.Container) == "string" then
			local containerMap = {
				["PlayerGui"] = PlayerGui,
				["CoreGui"] = game:GetService("CoreGui"),
				["StarterGui"] = game:GetService("StarterGui"),
				["ReplicatedFirst"] = game:GetService("ReplicatedFirst"),
			}
			containerTarget = containerMap[cfg.Container]
		elseif typeof(cfg.Container) == "Instance" then
			containerTarget = cfg.Container
		end

		if containerTarget then
			customHost.Parent = containerTarget
			windowHost = customHost
			windowCustomHost = customHost
			Debug.printf("Container set to:", cfg.Container)
		else
			warn("[RvrseUI] Invalid container specified, using default PlayerGui")
		end
	end

	-- Detect mobile/tablet
	local isMobile = UIS.TouchEnabled and not UIS.MouseEnabled
	local baseWidth = 580
	local baseHeight = 480

	-- ✅ v4.5.2: the window FITS THE SCREEN. A phone held sideways (almost every
	-- Roblox game) is about 750x380, and Roblox's top bar takes the top 58 of
	-- that: the old fixed 380x520 phone window was tall and narrow, ran 140px off
	-- the bottom and sat in the top bar. Now the window asks for 580x480 (a touch
	-- screen held upright: 380x520) and takes at most the room below the top bar,
	-- less a margin, and it is fitted again when the screen changes size.
	local SCREEN_MARGIN = isMobile and 8 or 20
	local MIN_WINDOW_WIDTH, MIN_WINDOW_HEIGHT = 300, 220

	-- Root window
	local root = Instance.new("Frame")
	root.Name = Obfuscation.getObfuscatedName("window")
	root.AnchorPoint = Vector2.new(0, 0)  -- ✅ EXPLICIT top-left anchor (never assume default)
	root.Size = UDim2.new(0, baseWidth, 0, baseHeight)

	-- The screen the window lives on, in the window host's own pixels: the host's
	-- size (on a phone with a notch that is the safe area, narrower than the
	-- camera's view), else the camera's.
	local function getViewportSize()
		local ok, hostSize = pcall(function()
			return windowHost.AbsoluteSize
		end)
		if ok and typeof(hostSize) == "Vector2" and hostSize.X > 0 and hostSize.Y > 0 then
			return hostSize
		end
		local camera = workspace.CurrentCamera
		if camera and camera.ViewportSize then
			return camera.ViewportSize
		end
		return Vector2.new(baseWidth, baseHeight)
	end

	-- How far down Roblox's top bar reaches into the host (0 for a host that is
	-- already placed below it).
	local function getTopInset()
		local top = 0
		pcall(function()
			if windowHost:IsA("ScreenGui") and windowHost.IgnoreGuiInset then
				top = GuiService:GetGuiInset().Y
			end
		end)
		return top
	end

	-- The window's size for this screen.
	local function getFittedSize()
		local viewport = getViewportSize()
		local top = getTopInset()
		local wantWidth, wantHeight = baseWidth, baseHeight
		if isMobile and viewport.Y > viewport.X then
			wantWidth, wantHeight = 380, 520
		elseif isMobile then
			-- v4.10.3: a touch screen held sideways gets a landscape window (a tablet's
			-- 580x480 filled nine tenths of the room below the bar). A phone stays room-limited.
			wantWidth, wantHeight = 640, 384
		end
		local width = math.min(wantWidth, viewport.X - SCREEN_MARGIN * 2)
		local height = math.min(wantHeight, viewport.Y - top - SCREEN_MARGIN * 2)
		return UDim2.fromOffset(math.max(MIN_WINDOW_WIDTH, math.floor(width)), math.max(MIN_WINDOW_HEIGHT, math.floor(height)))
	end

	-- Centred in the room below the top bar.
	local function getCenteredPosition(size)
		local viewport = getViewportSize()
		local top = getTopInset()
		local width = size.X.Offset
		local height = size.Y.Offset
		local centerX = math.max(0, math.floor((viewport.X - width) / 2))
		local centerY = math.max(top, math.floor(top + (viewport.Y - top - height) / 2))
		return UDim2.fromOffset(centerX, centerY)
	end

	local function toScreenOffset(udim)
		local viewport = getViewportSize()
		local x = math.floor((udim.X.Scale or 0) * viewport.X + udim.X.Offset)
		local y = math.floor((udim.Y.Scale or 0) * viewport.Y + udim.Y.Offset)
		return UDim2.fromOffset(x, y)
	end

	-- Clamp position to keep window fully on-screen, below the top bar.
	-- `padding` = the gap kept from each edge (default: the screen margin).
	local function clampToScreen(position, size, padding)
		local viewport = getViewportSize()
		local top = getTopInset()
		local pos = toScreenOffset(position)
		local width = size.X.Offset
		local height = size.Y.Offset
		padding = padding or SCREEN_MARGIN

		local maxX = viewport.X - width - padding
		local maxY = viewport.Y - height - padding

		-- Clamp X and Y within bounds (a window bigger than the room keeps its
		-- top-left corner on the screen)
		local clampedX = math.max(padding, math.min(pos.X.Offset, maxX))
		local clampedY = math.max(top + padding, math.min(pos.Y.Offset, maxY))

		return UDim2.fromOffset(clampedX, clampedY)
	end

	root.Size = getFittedSize()
	root.Position = getCenteredPosition(root.Size)
	root.BackgroundColor3 = pal.Bg
	root.BackgroundTransparency = 1  -- TRANSPARENT - let children show through
	root.BorderSizePixel = 0
	root.Visible = false
	root.ClipsDescendants = false
	root.ZIndex = 100
	root.Parent = windowHost
	UIHelpers.corner(root, 16)
	UIHelpers.stroke(root, pal.Accent, 2)

	-- ✅ v4.6.0: while this window is on screen the mouse is free (first-person
	-- games lock it) and, if the game hid the pointer, RvrseUI draws its own.
	-- CreateWindow{ UnlockMouse = false } leaves the mouse to the game.
	if Layers and cfg.UnlockMouse ~= false then
		Layers:AttachWindow(windowHost, root, function(item)
			return Lifecycle:Track(item)
		end)
	end

	local lastWindowSize = root.Size
	local lastWindowPosition = root.Position

	local function rememberWindowPosition(pos)
		if typeof(pos) ~= "UDim2" then
			return
		end
		lastWindowPosition = pos
		RvrseUI._lastWindowPosition = pos
	end

	if typeof(RvrseUI._lastWindowPosition) == "UDim2" then
		-- Where the last window was left, kept on this screen.
		root.Position = clampToScreen(RvrseUI._lastWindowPosition, root.Size)
		rememberWindowPosition(root.Position)
	else
		rememberWindowPosition(lastWindowPosition)
	end

	local function createHeaderIcon(button, opts)
		opts = opts or {}

		button.Text = ""

		local holder = Instance.new("Frame")
		holder.Name = "Icon"
		holder.BackgroundTransparency = 1
		holder.AnchorPoint = Vector2.new(0.5, 0.5)
		holder.Position = UDim2.new(0.5, 0, 0.5, 0)
		holder.Size = UDim2.new(0, opts.size or 18, 0, opts.size or 18)
		holder.ZIndex = (button.ZIndex or 1) + 1
		holder.ClipsDescendants = true
		holder.Parent = button

		local iconInstance = nil
		local currentColor = opts.color or pal.Accent
		local currentIcon = nil
		local fallbackText = opts.fallbackText
		local fallbackColor = opts.fallbackColor

		local function clearIcon()
			if iconInstance then
				iconInstance:Destroy()
				iconInstance = nil
			end
			for _, child in ipairs(holder:GetChildren()) do
				child:Destroy()
			end
		end

		local function showFallback()
			if fallbackText then
				button.Text = fallbackText
				button.TextColor3 = fallbackColor or currentColor
			else
				button.Text = ""
			end
		end

		local function hideFallback()
			button.Text = ""
		end

		local function setFallback(text, color)
			fallbackText = text
			if color ~= nil then
				fallbackColor = color
			end

			if not iconInstance then
				showFallback()
			end
		end

		local function applyColor(color)
			currentColor = color or currentColor
			if iconInstance then
				if iconInstance:IsA("ImageLabel") then
					iconInstance.ImageColor3 = currentColor
				else
					iconInstance.TextColor3 = currentColor
				end
			else
				if fallbackText then
					button.TextColor3 = fallbackColor or currentColor
				end
			end
		end

		local function applyIcon(icon, color)
			if color then
				currentColor = color
			end
			currentIcon = icon

			clearIcon()

			if not Icons or not icon then
				iconInstance = nil
				showFallback()
				return
			end

			local iconValue, iconType = Icons:Resolve(icon)
			if iconType == "image" and typeof(iconValue) == "string" then
				local img = Instance.new("ImageLabel")
				img.BackgroundTransparency = 1
				img.Size = UDim2.new(1, 0, 1, 0)
				img.Image = iconValue
				img.ImageColor3 = currentColor
				img.Parent = holder
				iconInstance = img
			elseif iconType == "sprite" and typeof(iconValue) == "table" then
				local img = Instance.new("ImageLabel")
				img.BackgroundTransparency = 1
				img.Size = UDim2.new(1, 0, 1, 0)
				img.Image = "rbxassetid://" .. iconValue.id
				img.ImageRectSize = iconValue.imageRectSize
				img.ImageRectOffset = iconValue.imageRectOffset
				img.ImageColor3 = currentColor
				img.Parent = holder
				iconInstance = img
			elseif iconValue and iconType == "text" then
				local lbl = Instance.new("TextLabel")
				lbl.BackgroundTransparency = 1
				lbl.Size = UDim2.new(1, 0, 1, 0)
				lbl.Font = Enum.Font.GothamBold
				lbl.TextScaled = false
				lbl.TextSize = opts.textSize or 16
				lbl.TextColor3 = currentColor
				lbl.Text = tostring(iconValue)
				lbl.TextXAlignment = Enum.TextXAlignment.Center
				lbl.TextYAlignment = Enum.TextYAlignment.Center
				lbl.Parent = holder
				iconInstance = lbl
			else
				currentIcon = nil
			end

			if iconInstance then
				hideFallback()
			else
				showFallback()
			end
		end

		setFallback(fallbackText, fallbackColor)

		return {
			SetIcon = applyIcon,
			SetColor = applyColor,
			SetFallback = setFallback,
			GetIcon = function() return currentIcon end,
			GetHolder = function() return holder end
		}
	end

	-- Inner mask to control clipping during minimize animations
	local panelMask = Instance.new("Frame")
	panelMask.Name = "PanelMask"
	panelMask.BackgroundColor3 = pal.Card
	panelMask.BackgroundTransparency = 0.2
	panelMask.BorderSizePixel = 0
	panelMask.Size = UDim2.new(1, 0, 1, 0)
	panelMask.Position = UDim2.new(0, 0, 0, 0)
	panelMask.ZIndex = 100
	panelMask.ClipsDescendants = false
	panelMask.Parent = root
	UIHelpers.corner(panelMask, 16)

	-- Particle background layer (below content, above glass)
	local particleLayer = Instance.new("Frame")
	particleLayer.Name = "ParticleLayer"
	particleLayer.BackgroundTransparency = 1
	particleLayer.BorderSizePixel = 0
	particleLayer.Size = UDim2.new(1, 0, 1, 0)
	particleLayer.Position = UDim2.new(0, 0, 0, 0)
	particleLayer.ZIndex = 50 -- Below content (100+), above root background
	particleLayer.ClipsDescendants = false -- Allow particles to drift freely
	particleLayer.Parent = panelMask

	-- Initialize particle system for this window
	if Particles then
		Particles:SetLayer(particleLayer)
	end

	-- Header bar with gloss effect
	local header = Instance.new("Frame")
	header.Size = UDim2.new(1, 0, 0, 52)
	header.BackgroundColor3 = pal.Card
	header.BackgroundTransparency = 0
	header.BorderSizePixel = 0
	header.Parent = panelMask
	UIHelpers.addGloss(header, Theme)
	UIHelpers.corner(header, 16)

	-- Gradient overlay on header
	local headerGradient = Instance.new("UIGradient")
	headerGradient.Color = ColorSequence.new{
		ColorSequenceKeypoint.new(0, pal.Primary),
		ColorSequenceKeypoint.new(0.5, pal.Accent),
		ColorSequenceKeypoint.new(1, pal.Secondary),
	}
	headerGradient.Rotation = 90
	headerGradient.Transparency = NumberSequence.new{
		NumberSequenceKeypoint.new(0, 0.7),
		NumberSequenceKeypoint.new(1, 0.7),
	}
	headerGradient.Parent = header

	-- Header border
	local headerStroke = Instance.new("UIStroke")
	headerStroke.Color = pal.BorderGlow
	headerStroke.Thickness = 1
	headerStroke.Transparency = 0.5
	headerStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	headerStroke.LineJoinMode = Enum.LineJoinMode.Round
	headerStroke.Parent = header

	local headerDivider = Instance.new("Frame")
	headerDivider.BackgroundColor3 = pal.Divider
	headerDivider.BackgroundTransparency = 0.5
	headerDivider.BorderSizePixel = 0
	headerDivider.Position = UDim2.new(0, 12, 1, -1)
	headerDivider.Size = UDim2.new(1, -24, 0, 1)
	headerDivider.Parent = header

	-- Content region beneath header
	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.BorderSizePixel = 0
	content.Position = UDim2.new(0, 0, 0, header.Size.Y.Offset)
	content.Size = UDim2.new(1, 0, 1, -header.Size.Y.Offset)
	content.Parent = panelMask
	content.ClipsDescendants = false

	local defaultRootClip = root.ClipsDescendants
	local defaultPanelClip = panelMask.ClipsDescendants
	local defaultContentClip = content.ClipsDescendants
	local defaultParticleClip = particleLayer.ClipsDescendants

	-- ═══════════════════════════════════════════════════════════════
	-- SIMPLE DRAG SYSTEM - Window Header (Classic Roblox Pattern)
	-- ═══════════════════════════════════════════════════════════════

	local dragging = false
	local dragInput = nil
	local dragStart = nil
	local startPos = nil
	local isAnimating = false  -- Blocks drag during minimize/restore animations

	-- Helper to update window position
	local function updateWindowPosition(input)
		local delta = input.Position - dragStart
		-- ✅ v4.5.2: the window can't be dragged off the screen (on a phone a
		-- window dragged away is lost: there is no mouse to get it back with).
		local newPos = clampToScreen(UDim2.new(
			startPos.X.Scale,
			startPos.X.Offset + delta.X,
			startPos.Y.Scale,
			startPos.Y.Offset + delta.Y
		), root.Size, 0)
		root.Position = newPos
		rememberWindowPosition(newPos)
	end

	-- Start dragging when header is clicked
	header.Active = true

	header.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or
		   input.UserInputType == Enum.UserInputType.Touch then

			-- Block drag during animations
			if isAnimating then
				Debug.printf("[DRAG] ⚠️ Drag blocked - animation in progress")
				return
			end

			dragging = true
			dragStart = input.Position
			startPos = root.Position

			-- Throttle particles during drag
			if Particles and not isMinimized then
				Particles:SetState("dragging")
			end

			Debug.printf("[DRAG] Started - mouse: (%.1f, %.1f), window: %s",
				input.Position.X, input.Position.Y, tostring(root.Position))

			input.Changed:Connect(function()
				if input.UserInputState == Enum.UserInputState.End then
					dragging = false

					-- Restore idle particles after drag
					if Particles and not isMinimized then
						Particles:SetState("idle")
					end

					Debug.printf("[DRAG] Finished - window: %s", tostring(root.Position))
					rememberWindowPosition(root.Position)
				end
			end)
		end
	end)

	-- Track input changes
	header.InputChanged:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseMovement or
		   input.UserInputType == Enum.UserInputType.Touch then
			dragInput = input
		end
	end)

	-- Update position during drag
	Lifecycle:Track(UIS.InputChanged:Connect(function(input)
		if input == dragInput and dragging then
			updateWindowPosition(input)
		end
	end))

	-- Icon
	local iconHolder = Instance.new("Frame")
	iconHolder.BackgroundTransparency = 1
	iconHolder.Position = UDim2.new(0, 16, 0.5, -16)
	iconHolder.Size = UDim2.new(0, 32, 0, 32)
	iconHolder.Parent = header

	if cfg.Icon and cfg.Icon ~= 0 then
		local iconAsset, iconType = Icons.resolveIcon(cfg.Icon)

		if iconType == "image" then
			local img = Instance.new("ImageLabel")
			img.BackgroundTransparency = 1
			img.Image = iconAsset
			img.Size = UDim2.new(1, 0, 1, 0)
			img.ImageColor3 = pal.Accent
			img.Parent = iconHolder
			UIHelpers.corner(img, 8)
		elseif iconType == "sprite" and iconAsset then
			local img = Instance.new("ImageLabel")
			img.BackgroundTransparency = 1
			img.Image = "rbxassetid://" .. iconAsset.id
			img.ImageRectSize = iconAsset.imageRectSize
			img.ImageRectOffset = iconAsset.imageRectOffset
			img.Size = UDim2.new(1, 0, 1, 0)
			img.ImageColor3 = pal.Accent
			img.Parent = iconHolder
			UIHelpers.corner(img, 8)
		elseif iconType == "text" then
			local iconTxt = Instance.new("TextLabel")
			iconTxt.BackgroundTransparency = 1
			iconTxt.Font = Enum.Font.GothamBold
			iconTxt.TextSize = 20
			iconTxt.TextColor3 = pal.Accent
			iconTxt.Text = iconAsset
			iconTxt.Size = UDim2.new(1, 0, 1, 0)
			iconTxt.Parent = iconHolder
		end
	end

	-- Title
	local title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Position = UDim2.new(0, 56, 0, 0)
	title.Size = UDim2.new(1, -120, 1, 0)
	title.Font = Enum.Font.GothamBold
	title.TextSize = 16
	title.TextColor3 = pal.Text
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Text = name
	title.Parent = header

	-- Close button
	local closeBtn = Instance.new("TextButton")
	closeBtn.Name = "CloseButton"
	closeBtn.AnchorPoint = Vector2.new(1, 0.5)
	closeBtn.Position = UDim2.new(1, -12, 0.5, 0)
	closeBtn.Size = UDim2.new(0, 32, 0, 32)
	closeBtn.BackgroundColor3 = pal.Elevated
	closeBtn.BackgroundTransparency = 0
	closeBtn.BorderSizePixel = 0
	closeBtn.Font = Enum.Font.GothamBold
	closeBtn.TextSize = 18
	closeBtn.Text = ""
	closeBtn.TextColor3 = pal.Error
	closeBtn.AutoButtonColor = false
	closeBtn.Parent = header
	UIHelpers.corner(closeBtn, 8)
	UIHelpers.stroke(closeBtn, pal.Error, 1)

	local closeIcon = createHeaderIcon(closeBtn, {
		size = 18,
		color = pal.Error
	})
	closeIcon.SetIcon("lucide://x", pal.Error)

	local closeTooltip = UIHelpers.createTooltip(closeBtn, "Close UI")

	closeBtn.MouseEnter:Connect(function()
		closeTooltip.Visible = true
		local currentPal = Theme:Get()
		Animator:Tween(closeBtn, {BackgroundColor3 = currentPal.Hover}, Animator.Spring.Fast)
	end)
	closeBtn.MouseLeave:Connect(function()
		closeTooltip.Visible = false
		local currentPal = Theme:Get()
		Animator:Tween(closeBtn, {BackgroundColor3 = currentPal.Elevated}, Animator.Spring.Fast)
	end)

	closeBtn.MouseButton1Click:Connect(function()
		Animator:Ripple(closeBtn, 16, 16)
		teardownWindow("close-button")
	end)

	-- Notification Bell Toggle
	local bellToggle = Instance.new("TextButton")
	bellToggle.Name = "BellToggle"
	bellToggle.AnchorPoint = Vector2.new(1, 0.5)
	bellToggle.Position = UDim2.new(1, -52, 0.5, 0)
	bellToggle.Size = UDim2.new(0, 32, 0, 24)
	bellToggle.BackgroundColor3 = pal.Elevated
	bellToggle.BorderSizePixel = 0
	bellToggle.Font = Enum.Font.GothamBold
	bellToggle.TextSize = 14
	bellToggle.Text = ""
	bellToggle.TextColor3 = pal.Success
	bellToggle.AutoButtonColor = false
	bellToggle.Parent = header
	UIHelpers.corner(bellToggle, 12)
	UIHelpers.stroke(bellToggle, pal.Border, 1)

	local bellTooltip = UIHelpers.createTooltip(bellToggle, "Notifications: ON")

	local bellIcon = createHeaderIcon(bellToggle, {
		size = 18,
		color = pal.Success
	})

	if RvrseUI.NotificationsEnabled == nil then
		RvrseUI.NotificationsEnabled = true
	end

	local function syncBellIcon()
		local currentPal = Theme:Get()
		if bellToggle:FindFirstChild("Glow") then
			bellToggle.Glow:Destroy()
		end

		if RvrseUI.NotificationsEnabled then
			bellIcon.SetIcon("lucide://bell", currentPal.Success)
			bellIcon.SetColor(currentPal.Success)
			bellToggle.TextColor3 = currentPal.Success
			bellTooltip.Text = "  Notifications: ON  "
			UIHelpers.addGlow(bellToggle, currentPal.Success, 1.5)
		else
			bellIcon.SetIcon("lucide://bell-off", currentPal.Error)
			bellIcon.SetColor(currentPal.Error)
			bellToggle.TextColor3 = currentPal.Error
			bellTooltip.Text = "  Notifications: OFF  "
		end
	end

	syncBellIcon()

	bellToggle.MouseEnter:Connect(function()
		bellTooltip.Visible = true
		local currentPal = Theme:Get()
		Animator:Tween(bellToggle, {BackgroundColor3 = currentPal.Hover}, Animator.Spring.Fast)
	end)
	bellToggle.MouseLeave:Connect(function()
		bellTooltip.Visible = false
		local currentPal = Theme:Get()
		Animator:Tween(bellToggle, {BackgroundColor3 = currentPal.Elevated}, Animator.Spring.Fast)
	end)

	bellToggle.MouseButton1Click:Connect(function()
		RvrseUI.NotificationsEnabled = not RvrseUI.NotificationsEnabled
		syncBellIcon()
		Animator:Ripple(bellToggle, 25, 12)
	end)

	-- Minimize button
	local minimizeBtn = Instance.new("TextButton")
	minimizeBtn.Name = "MinimizeButton"
	minimizeBtn.AnchorPoint = Vector2.new(1, 0.5)
	minimizeBtn.Position = UDim2.new(1, -132, 0.5, 0)
	minimizeBtn.Size = UDim2.new(0, 32, 0, 24)
	minimizeBtn.BackgroundColor3 = pal.Elevated
	minimizeBtn.BorderSizePixel = 0
	minimizeBtn.Font = Enum.Font.GothamBold
	minimizeBtn.TextSize = 18
	minimizeBtn.Text = ""
	minimizeBtn.TextColor3 = pal.Accent
	minimizeBtn.AutoButtonColor = false
	minimizeBtn.Parent = header
	UIHelpers.corner(minimizeBtn, 12)
	UIHelpers.stroke(minimizeBtn, pal.Border, 1)

	local minimizeIcon = createHeaderIcon(minimizeBtn, {
		size = 18,
		color = pal.Accent
	})
	minimizeIcon.SetIcon("lucide://minus", pal.Accent)

	local minimizeTooltip = UIHelpers.createTooltip(minimizeBtn, "Minimize to Controller")

	minimizeBtn.MouseEnter:Connect(function()
		minimizeTooltip.Visible = true
		local currentPal = Theme:Get()
		Animator:Tween(minimizeBtn, {BackgroundColor3 = currentPal.Hover}, Animator.Spring.Fast)
	end)
	minimizeBtn.MouseLeave:Connect(function()
		minimizeTooltip.Visible = false
		local currentPal = Theme:Get()
		Animator:Tween(minimizeBtn, {BackgroundColor3 = currentPal.Elevated}, Animator.Spring.Fast)
	end)

	-- Theme Toggle Pill
	local themeToggle = Instance.new("TextButton")
	themeToggle.Name = "ThemeToggle"
	themeToggle.AnchorPoint = Vector2.new(1, 0.5)
	themeToggle.Position = UDim2.new(1, -92, 0.5, 0)
	themeToggle.Size = UDim2.new(0, 32, 0, 24)
	themeToggle.BackgroundColor3 = pal.Elevated
	themeToggle.BorderSizePixel = 0
	themeToggle.Font = Enum.Font.GothamBold
	themeToggle.TextSize = 14
	themeToggle.Text = ""
	themeToggle.TextColor3 = pal.Accent
	themeToggle.AutoButtonColor = false
	themeToggle.Parent = header
	UIHelpers.corner(themeToggle, 12)
	UIHelpers.stroke(themeToggle, pal.Border, 1)

	local themeIcon = createHeaderIcon(themeToggle, {
		size = 18,
		color = pal.Accent
	})

	local themeTooltip = UIHelpers.createTooltip(themeToggle, "Theme: " .. Theme.Current)

	themeToggle.MouseEnter:Connect(function()
		themeTooltip.Visible = true
		local currentPal = Theme:Get()
		Animator:Tween(themeToggle, {BackgroundColor3 = currentPal.Hover}, Animator.Spring.Fast)
	end)
	themeToggle.MouseLeave:Connect(function()
		themeTooltip.Visible = false
		local currentPal = Theme:Get()
		Animator:Tween(themeToggle, {BackgroundColor3 = currentPal.Elevated}, Animator.Spring.Fast)
	end)

	-- Footer bar: the Discord badge and the version chip, side by side
	--
	-- These used to be two separate little tiles stacked on top of each other in
	-- the corner, 16 and 14 pixels tall. On a phone that is unreadable and very
	-- nearly unhittable -- the owner's word was "too hard click and read" -- and
	-- two floating tiles read as debris rather than as part of the window. One
	-- bar, with each half its own button and a divider between them, is legible,
	-- is obviously a thing you can press, and grows on touch devices where the
	-- pointer is a thumb.
	-- The bar lines up with the tab rail: same width as a tab button, same left
	-- edge, so it reads as the bottom of that column rather than as a separate
	-- thing of its own size. Both widths come off `railWidth` for that reason --
	-- write 64 here and it silently stops matching the day the rail changes.
	local railWidth = 80 -- Narrower for icon-only design
	local tabWidth = railWidth - 16 -- TabBuilder: tabBtn.Size = (1, -16, 0, 56)

	-- Trimmed a little from the first fitted size, and sat down on the window's
	-- own bottom line rather than floating above it. The phone keeps the larger
	-- of each number: a thumb needs the room a mouse does not.
	local footH = isMobile and 26 or 20
	local discordW = isMobile and 26 or 22
	-- The bar lines up with the tab rail, but the VERSION STRING sets the floor.
	-- "v4.10.0" is a character longer than "v4.9.0", and on the first double-digit
	-- minor the chip silently stopped fitting its own text -- a fixed width is a
	-- bug with a date on it. Gotham Bold runs about 0.55 of its TextSize per
	-- character, so measure the text the chip will actually hold and let the bar
	-- grow past the rail only when it has to. Short versions still line up.
	local versionSize = isMobile and 11 or 10
	local versionText = "v" .. Version.Full
	local versionNeeded = math.ceil(#versionText * versionSize * 0.55) + 4
	local barW = math.max(tabWidth - 6, discordW + versionNeeded)
	local versionW = barW - discordW
	local footGap = 3 -- the sliver left between the bar and the window's edge

	local discordInvite = UIHelpers.resolveDiscordInvite(cfg)
	local showDiscord = discordInvite ~= nil

	local footer = Instance.new("Frame")
	footer.Name = Obfuscation.getObfuscatedName("footer")
	footer.BackgroundColor3 = pal.Card
	footer.BackgroundTransparency = 0.25
	footer.BorderSizePixel = 0
	footer.Position = UDim2.new(0, 8, 1, -(footH + footGap))
	footer.Size = UDim2.new(0, barW, 0, footH)
	-- ABOVE the tab rail. The rail is `Size = (0, railWidth, 1, 0)` -- full
	-- height, and the bar sits in the same corner, so without this the bar is
	-- drawn underneath it and reads as a smudge behind the tab icons.
	footer.ZIndex = root.ZIndex + 5
	footer.Parent = root
	UIHelpers.corner(footer, 6)
	UIHelpers.stroke(footer, pal.Border, 1)

	-- Version chip: the right-hand half, or the whole bar when there is no invite.
	local versionBadge = Instance.new("TextButton")
	versionBadge.Name = Obfuscation.getObfuscatedName("badge")
	versionBadge.BackgroundTransparency = 1
	versionBadge.Position = UDim2.new(0, showDiscord and discordW or 0, 0, 0)
	versionBadge.Size = UDim2.new(0, showDiscord and versionW or barW, 1, 0)
	versionBadge.Font = Enum.Font.GothamBold
	versionBadge.TextSize = versionSize
	versionBadge.TextColor3 = pal.Accent
	versionBadge.Text = versionText
	versionBadge.AutoButtonColor = false
	versionBadge.ZIndex = footer.ZIndex + 1
	versionBadge.Parent = footer

	local versionTooltip = UIHelpers.createTooltip(versionBadge, string.format(
		"Version: %s | Build: %s | Hash: %s | Channel: %s",
		Version.Full,
		Version.Build,
		Version.Hash,
		Version.Channel
	))

	versionBadge.MouseEnter:Connect(function()
		versionTooltip.Visible = true
		Animator:Tween(footer, {BackgroundTransparency = 0.05}, Animator.Spring.Fast)
	end)
	versionBadge.MouseLeave:Connect(function()
		versionTooltip.Visible = false
		Animator:Tween(footer, {BackgroundTransparency = 0.25}, Animator.Spring.Fast)
	end)

	versionBadge.MouseButton1Click:Connect(function()
		if NotificationsService and NotificationsService.Notify then
			local info = RvrseUI:GetVersionInfo()
			NotificationsService:Notify({
				Title = "RvrseUI " .. RvrseUI:GetVersionString(),
				Message = string.format("Hash: %s | Channel: %s", info.Hash, info.Channel),
				Duration = 4,
				Type = "info"
			})
		end
	end)

	-- Discord half: the left end of the bar, in blurple so it reads as itself.
	--
	-- Roblox cannot open a browser, so the only thing this can usefully do is
	-- put the invite on the clipboard. The notification repeats the invite in
	-- full on purpose: an executor with no clipboard function at all still
	-- leaves the player something they can read and type.
	if showDiscord then
		local discordBadge = Instance.new("TextButton")
		discordBadge.Name = Obfuscation.getObfuscatedName("badge")
		discordBadge.BackgroundColor3 = Color3.fromRGB(88, 101, 242)  -- Discord blurple
		discordBadge.BackgroundTransparency = 0.15
		discordBadge.BorderSizePixel = 0
		discordBadge.Position = UDim2.new(0, 0, 0, 0)
		discordBadge.Size = UDim2.new(0, discordW, 1, 0)
		discordBadge.Text = ""
		discordBadge.AutoButtonColor = false
		discordBadge.ZIndex = footer.ZIndex + 1
		discordBadge.Parent = footer
		UIHelpers.corner(discordBadge, 6)

		-- Square off the inner edge so the two halves meet flush instead of
		-- leaving a rounded notch in the middle of the bar.
		local joiner = Instance.new("Frame")
		joiner.BackgroundColor3 = discordBadge.BackgroundColor3
		joiner.BackgroundTransparency = discordBadge.BackgroundTransparency
		joiner.BorderSizePixel = 0
		joiner.Position = UDim2.new(1, -6, 0, 0)
		joiner.Size = UDim2.new(0, 6, 1, 0)
		joiner.ZIndex = discordBadge.ZIndex
		joiner.Parent = discordBadge

		local divider = Instance.new("Frame")
		divider.BackgroundColor3 = pal.Border
		divider.BackgroundTransparency = 0.4
		divider.BorderSizePixel = 0
		divider.Position = UDim2.new(0, discordW, 0, 4)
		divider.Size = UDim2.new(0, 1, 1, -8)
		divider.ZIndex = footer.ZIndex + 2
		divider.Parent = footer

		local badgeIcon, badgeIconType = Icons.resolveIcon(cfg.DiscordIcon or "icon://chat")
		if badgeIconType == "image" or badgeIconType == "sprite" then
			local img = Instance.new("ImageLabel")
			img.BackgroundTransparency = 1
			img.AnchorPoint = Vector2.new(0.5, 0.5)
			img.Position = UDim2.new(0.5, 0, 0.5, 0)
			img.Size = UDim2.new(0, footH - 10, 0, footH - 10)
			img.ImageColor3 = Color3.fromRGB(255, 255, 255)
			if badgeIconType == "sprite" then
				img.Image = "rbxassetid://" .. badgeIcon.id
				img.ImageRectSize = badgeIcon.imageRectSize
				img.ImageRectOffset = badgeIcon.imageRectOffset
			else
				img.Image = badgeIcon
			end
			img.ZIndex = discordBadge.ZIndex + 1
			img.Parent = discordBadge
		else
			discordBadge.Font = Enum.Font.GothamBold
			discordBadge.TextSize = isMobile and 14 or 12
			discordBadge.TextColor3 = Color3.fromRGB(255, 255, 255)
			discordBadge.Text = tostring(badgeIcon)
		end

		-- The invite drawer: slides DOWN out of the bar and past the bottom edge
		-- of the hub, showing the invite itself.
		--
		-- A 28-pixel icon in a corner cannot tell anyone what it does, and the
		-- owner's reading of the fixed bar was that it "still falls short and
		-- blends in" -- you cannot tell you are on the invite link. A tooltip is
		-- no answer either: there is no hover on a phone. So the drawer shows the
		-- actual address, moves when you touch it so the control obviously
		-- belongs to you, and says "Copied" in its own body rather than only in a
		-- notification that may be off somewhere else on screen.
		--
		-- It hangs OUTSIDE the window on purpose. There are 8 pixels between the
		-- bar and the bottom edge, nowhere near enough, and both `root` and
		-- `content` have ClipsDescendants = false, so it is free to overhang.
		local inviteText = discordInvite:gsub("^https?://", "")
		local drawerH = isMobile and 26 or 22
		local drawerW = math.max(barW, (isMobile and 7 or 6) * #inviteText + 20)

		local drawer = Instance.new("TextLabel")
		drawer.Name = Obfuscation.getObfuscatedName("badge")
		drawer.BackgroundColor3 = Color3.fromRGB(88, 101, 242)
		drawer.BackgroundTransparency = 1
		drawer.BorderSizePixel = 0
		drawer.AnchorPoint = Vector2.new(0, 0)
		drawer.Position = UDim2.new(0, 0, 1, 0)
		drawer.Size = UDim2.new(0, drawerW, 0, 0)
		drawer.Font = Enum.Font.GothamBold
		drawer.TextSize = isMobile and 11 or 10
		drawer.TextColor3 = Color3.fromRGB(255, 255, 255)
		drawer.TextTransparency = 1
		drawer.TextTruncate = Enum.TextTruncate.AtEnd
		drawer.Text = inviteText
		drawer.ClipsDescendants = true
		drawer.ZIndex = footer.ZIndex + 3
		drawer.Parent = footer
		UIHelpers.corner(drawer, 6)

		-- Each open/close gets a number, so a "Copied" state that is still
		-- waiting to time out cannot close a drawer the player has since opened
		-- again, or touch one whose window has been destroyed underneath it.
		local drawerTurn = 0
		local drawerUp = false

		-- Which way it opens, and how wide, worked out EVERY time rather than
		-- once at build.
		--
		-- Hanging below the window is fine on a desktop and fine on a phone held
		-- upright, but a phone held SIDEWAYS leaves about eight pixels between
		-- the window and the bottom of the screen -- the drawer would open almost
		-- entirely off-screen, which to the player is identical to it not working.
		-- So when there is no room below, it opens upward into the window
		-- instead. Recomputing also means rotating the phone, or a resize, cannot
		-- strand it: the next open is measured afresh.
		local function measureDrawer()
			local vp = getViewportSize()
			local bottom = root.AbsolutePosition.Y + root.AbsoluteSize.Y
			local fits = (bottom + 6 + drawerH) <= (vp.Y - 4)
			-- Never wider than the window it hangs off, or it runs off the side of
			-- a narrow screen.
			local maxW = math.max(120, root.AbsoluteSize.X - 16)
			return not fits, math.min(drawerW, maxW)
		end

		local function openDrawer(copied)
			drawerTurn += 1
			local mine = drawerTurn
			local up, w = measureDrawer()
			drawerUp = up
			drawer.Text = copied and "Copied - paste it in your browser" or inviteText
			drawer.BackgroundColor3 = copied and pal.Success or Color3.fromRGB(88, 101, 242)
			Animator:Tween(drawer, {
				Size = UDim2.new(0, w, 0, drawerH),
				Position = up and UDim2.new(0, 0, 0, -(drawerH + 6)) or UDim2.new(0, 0, 1, 6),
				BackgroundTransparency = 0.05,
				TextTransparency = 0,
			}, copied and Animator.Spring.Bounce or Animator.Spring.Snappy)
			return mine
		end
		local function closeDrawer()
			drawerTurn += 1
			Animator:Tween(drawer, {
				Size = UDim2.new(0, drawer.Size.X.Offset, 0, 0),
				-- Collapse back into the edge it came out of, or it slides sideways.
				Position = drawerUp and UDim2.new(0, 0, 0, 0) or UDim2.new(0, 0, 1, 0),
				BackgroundTransparency = 1,
				TextTransparency = 1,
			}, Animator.Spring.Snappy)
		end

		discordBadge.MouseEnter:Connect(function()
			Animator:Tween(discordBadge, {BackgroundTransparency = 0}, Animator.Spring.Fast)
			Animator:Tween(joiner, {BackgroundTransparency = 0}, Animator.Spring.Fast)
			Animator:Tween(footer, {BackgroundTransparency = 0.05}, Animator.Spring.Fast)
			openDrawer(false)
		end)
		discordBadge.MouseLeave:Connect(function()
			Animator:Tween(discordBadge, {BackgroundTransparency = 0.15}, Animator.Spring.Fast)
			Animator:Tween(joiner, {BackgroundTransparency = 0.15}, Animator.Spring.Fast)
			Animator:Tween(footer, {BackgroundTransparency = 0.25}, Animator.Spring.Fast)
			closeDrawer()
		end)

		discordBadge.MouseButton1Click:Connect(function()
			local copied = UIHelpers.copyText(discordInvite)

			-- On a phone there is no hover, so the tap has to do both jobs: open
			-- the drawer AND report what happened. It closes itself afterwards,
			-- because a touch never sends MouseLeave.
			local mine = openDrawer(copied)
			if not copied then
				drawer.Text = "No clipboard - " .. inviteText
			end
			task.delay(copied and 2.5 or 5, function()
				if drawer.Parent and drawerTurn == mine then
					closeDrawer()
				end
			end)

			if NotificationsService and NotificationsService.Notify then
				NotificationsService:Notify({
					Title = copied and "Discord invite copied" or "Discord invite",
					Message = copied
						and (discordInvite .. " - paste it into your browser")
						or (discordInvite .. " (your executor has no clipboard, so type it in)"),
					Duration = 6,
					Type = copied and "success" or "info"
				})
			end
		end)
	end

	-- Sleek vertical icon-only tab rail
	local tabBar = Instance.new("ScrollingFrame")
	tabBar.Name = "TabRail"
	tabBar.BackgroundColor3 = pal.Card
	tabBar.BackgroundTransparency = 0.05
	tabBar.BorderSizePixel = 0
	tabBar.Position = UDim2.new(0, 0, 0, 0)
	tabBar.Size = UDim2.new(0, railWidth, 1, 0)
	tabBar.CanvasSize = UDim2.new(0, 0, 0, 0)
	tabBar.AutomaticCanvasSize = Enum.AutomaticSize.Y
	tabBar.ScrollBarThickness = 3
	tabBar.ScrollBarImageColor3 = pal.Border
	tabBar.ScrollBarImageTransparency = 0.5
	tabBar.ScrollingDirection = Enum.ScrollingDirection.Y
	tabBar.ElasticBehavior = Enum.ElasticBehavior.Never
	tabBar.ClipsDescendants = true
	tabBar.Parent = content
	UIHelpers.corner(tabBar, 12)

	-- Subtle gradient on tab rail
	local tabRailGradient = Instance.new("UIGradient")
	tabRailGradient.Color = ColorSequence.new{
		ColorSequenceKeypoint.new(0, pal.Primary),
		ColorSequenceKeypoint.new(0.5, pal.Accent),
		ColorSequenceKeypoint.new(1, pal.Secondary),
	}
	tabRailGradient.Rotation = 90
	tabRailGradient.Transparency = NumberSequence.new{
		NumberSequenceKeypoint.new(0, 0.9),
		NumberSequenceKeypoint.new(1, 0.9),
	}
	tabRailGradient.Parent = tabBar

	-- Border stroke
	local tabRailStroke = Instance.new("UIStroke")
	tabRailStroke.Color = pal.BorderGlow
	tabRailStroke.Thickness = 1
	tabRailStroke.Transparency = 0.6
	tabRailStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	tabRailStroke.LineJoinMode = Enum.LineJoinMode.Round
	tabRailStroke.Parent = tabBar

	local tabPadding = Instance.new("UIPadding")
	tabPadding.PaddingTop = UDim.new(0, 12)
	tabPadding.PaddingBottom = UDim.new(0, 12)
	tabPadding.PaddingLeft = UDim.new(0, 12)
	tabPadding.PaddingRight = UDim.new(0, 8)
	tabPadding.Parent = tabBar

	local tabLayout = Instance.new("UIListLayout")
	tabLayout.Padding = UDim.new(0, 8)
	tabLayout.FillDirection = Enum.FillDirection.Vertical
	tabLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	tabLayout.VerticalAlignment = Enum.VerticalAlignment.Top
	tabLayout.SortOrder = Enum.SortOrder.LayoutOrder
	tabLayout.Parent = tabBar

	-- Body container
	local body = Instance.new("Frame")
	body.BackgroundColor3 = pal.Elevated
	body.BackgroundTransparency = 0.1
	body.BorderSizePixel = 0
	body.Position = UDim2.new(0, railWidth + 16, 0, 16)
	body.Size = UDim2.new(1, -(railWidth + 28), 1, -32)
	body.Parent = content
	UIHelpers.corner(body, 16)
	UIHelpers.stroke(body, pal.Border, 1)

	local bodyPadding = Instance.new("UIPadding")
	bodyPadding.PaddingTop = UDim.new(0, 20)
	bodyPadding.PaddingBottom = UDim.new(0, 20)
	bodyPadding.PaddingLeft = UDim.new(0, 24)
	bodyPadding.PaddingRight = UDim.new(0, 24)
	bodyPadding.Parent = body

	local function describeFrame(label, inst)
		if not Debug:IsEnabled() or not inst then
			return
		end

		local ok, info = pcall(function()
			local absPos = inst.AbsolutePosition
			local absSize = inst.AbsoluteSize
			local bg = inst.BackgroundColor3 or Color3.new(0, 0, 0)
			return string.format(
				"%s visible=%s z=%d clips=%s pos=(%d,%d) size=(%d,%d) alpha=%.2f rgb=(%d,%d,%d)",
				label,
				tostring(inst.Visible),
				inst.ZIndex or 0,
				tostring(inst.ClipsDescendants),
				math.floor(absPos.X),
				math.floor(absPos.Y),
				math.floor(absSize.X),
				math.floor(absSize.Y),
				inst.BackgroundTransparency or 0,
				math.floor(bg.R * 255 + 0.5),
				math.floor(bg.G * 255 + 0.5),
				math.floor(bg.B * 255 + 0.5)
			)
		end)

		if ok and info then
			Debug.printf("[LAYOUT] %s", info)
		end
	end

	local function snapshotLayout(stage)
		if not Debug:IsEnabled() then
			return
		end

		Debug.printf("[LAYOUT] --- %s ---", stage)
		describeFrame("root", root)
		describeFrame("panelMask", panelMask)
		describeFrame("header", header)
		describeFrame("content", content)
		describeFrame("tabRail", tabBar)
		describeFrame("body", body)
		describeFrame("splash", splash)
		describeFrame("overlay", overlayLayer)
		if overlayLayer then
			for _, child in ipairs(overlayLayer:GetChildren()) do
				describeFrame("overlay." .. child.Name, child)
			end
		end
	end

	-- Splash screen
	local splash
	local splashHidden = false
	-- The window becoming visible is a one-off event, but Show() is not: RvrseUI
	-- reveals the window itself (the task.defer at the end of this builder) AND
	-- hubs are told to call Window:Show() last, so Show() legitimately arrives
	-- twice on launch. Without this flag the reveal ran twice -- two particle
	-- bursts, two layout snapshots and two log lines in every user's console.
	-- setHidden(true) clears it, so hiding and showing again reveals properly.
	local rootRevealed = false
	splash = Instance.new("Frame")
	splash.BackgroundColor3 = pal.Elevated
	splash.BorderSizePixel = 0
	splash.Position = body.Position
	splash.Size = body.Size
	splash.ZIndex = 999
	splash.Parent = content
	UIHelpers.corner(splash, 16)

	local splashTitle = Instance.new("TextLabel")
	splashTitle.BackgroundTransparency = 1
	splashTitle.Position = UDim2.new(0, 24, 0, 24)
	splashTitle.Size = UDim2.new(1, -48, 0, 32)
	splashTitle.Font = Enum.Font.GothamBold
	splashTitle.TextSize = 22
	splashTitle.TextColor3 = pal.Text
	splashTitle.TextXAlignment = Enum.TextXAlignment.Left
	splashTitle.Text = cfg.LoadingTitle or name
	splashTitle.Parent = splash

	local splashSub = Instance.new("TextLabel")
	splashSub.BackgroundTransparency = 1
	splashSub.Position = UDim2.new(0, 24, 0, 60)
	splashSub.Size = UDim2.new(1, -48, 0, 22)
	splashSub.Font = Enum.Font.Gotham
	splashSub.TextSize = 14
	splashSub.TextColor3 = pal.TextSub
	splashSub.TextXAlignment = Enum.TextXAlignment.Left
	splashSub.Text = cfg.LoadingSubtitle or "Loading..."
	splashSub.Parent = splash

	-- Loading bar
	local loadingBar = Instance.new("Frame")
	loadingBar.BackgroundColor3 = pal.Border
	loadingBar.BorderSizePixel = 0
	loadingBar.Position = UDim2.new(0, 24, 0, 100)
	loadingBar.Size = UDim2.new(1, -48, 0, 4)
	loadingBar.Parent = splash
	UIHelpers.corner(loadingBar, 2)

	local loadingFill = Instance.new("Frame")
	loadingFill.BackgroundColor3 = pal.Accent
	loadingFill.BorderSizePixel = 0
	loadingFill.Size = UDim2.new(0, 0, 1, 0)
	loadingFill.Parent = loadingBar
	UIHelpers.corner(loadingFill, 2)
	UIHelpers.gradient(loadingFill, 90, {pal.Accent, pal.AccentHover})

	Animator:Tween(loadingFill, {Size = UDim2.new(1, 0, 1, 0)}, TweenInfo.new(0.8, Enum.EasingStyle.Quad, Enum.EasingDirection.Out))

	task.defer(function()
		snapshotLayout("initial-build")
	end)

	local hideSplashAndShowRoot = function()
		if splash and splash.Parent then
			if not splashHidden then
				pcall(function()
					Animator:Tween(splash, {BackgroundTransparency = 1}, Animator.Spring.Fast)
					task.wait(0.2)
				end)
			end
			-- Destroy splash completely to prevent blocking
			if splash then
				pcall(function() splash:Destroy() end)
				splash = nil
			end
			splashHidden = true
		end

		root.Visible = true

		-- Everything below is the REVEAL itself and must happen once per
		-- appearance, not once per Show() call. See rootRevealed above.
		if rootRevealed then
			return
		end
		rootRevealed = true

		-- Start particle system with expand burst on initial show
		if Particles then
			Particles:Play("expand")
			-- Transition to idle after burst (300-450ms)
			task.delay(math.random() * (0.45 - 0.3) + 0.3, function()
				if Particles then
					Particles:SetState("idle")
				end
			end)
		end

		task.defer(function()
			snapshotLayout("post-show")
		end)
		Debug.printf("✨ UI visible - all settings applied")
	end

	-- Mobile chip
	local chip = Instance.new("TextButton")
	chip.Text = cfg.ShowText or "RvrseUI"
	chip.Font = Enum.Font.GothamMedium
	chip.TextSize = 13
	chip.TextColor3 = pal.Text
	chip.BackgroundColor3 = pal.Card
	chip.Size = UDim2.new(0, 120, 0, 36)
	chip.AnchorPoint = Vector2.new(1, 0)
	chip.Position = UDim2.new(1, -16, 0, 16)
	chip.Visible = false
	chip.Parent = host
	UIHelpers.corner(chip, 18)
	UIHelpers.stroke(chip, pal.Border, 1)

	local function setHidden(hidden)
		if hidden and Overlay then
			Overlay:HideBlocker(true)
		end
		if hidden then
			-- Showing it again is a fresh appearance, so let the reveal run.
			rootRevealed = false
		end
		root.Visible = not hidden
		chip.Visible = hidden
	end

	chip.MouseButton1Click:Connect(function() setHidden(false) end)

	-- Gaming Controller Minimize Chip
	local controllerChip = Instance.new("TextButton")
	controllerChip.Name = Obfuscation.getObfuscatedName("chip")
	controllerChip.Font = Enum.Font.GothamBold
	controllerChip.TextSize = 20
	controllerChip.BackgroundColor3 = pal.Card
	controllerChip.BackgroundTransparency = 0.1
	controllerChip.Size = UDim2.new(0, 50, 0, 50)
	controllerChip.AnchorPoint = Vector2.new(0.5, 0.5)
	controllerChip.Position = UDim2.new(0.5, 0, 0.5, 0)
	controllerChip.Visible = false
	controllerChip.ZIndex = 200
	controllerChip.Parent = host
	UIHelpers.corner(controllerChip, 25)

	local chipIconFallback = cfg.ControllerIconFallback or cfg.TokenIconFallback or RvrseUI._tokenIconFallback or "🎮"
	local chipIconOverrideColor = cfg.ControllerIconColor or cfg.TokenIconColor or RvrseUI._tokenIconColor

	local function resolveConfigTokenIcon()
		if cfg.ControllerIcon ~= nil then
			return cfg.ControllerIcon
		end
		if cfg.TokenIcon ~= nil then
			return cfg.TokenIcon
		end
		if RvrseUI._tokenIcon ~= nil then
			return RvrseUI._tokenIcon
		end
		return nil
	end

	local chipIconRequested = resolveConfigTokenIcon()
	if chipIconRequested == nil then
		chipIconRequested = "lucide://gamepad-2"
	end
	local function resolveChipColor()
		return chipIconOverrideColor or Theme:Get().Accent
	end

	controllerChip.Text = chipIconFallback
	controllerChip.TextColor3 = resolveChipColor()

	local chipStroke = UIHelpers.stroke(controllerChip, resolveChipColor(), 2)
	local chipGlow = UIHelpers.addGlow(controllerChip, resolveChipColor(), 4)

	local controllerChipIcon = createHeaderIcon(controllerChip, {
		size = 26,
		textSize = 22,
		color = resolveChipColor(),
		fallbackText = chipIconFallback,
		fallbackColor = chipIconOverrideColor
	})

	local chipIconState = {
		icon = chipIconRequested,
		colorOverride = chipIconOverrideColor,
		fallback = chipIconFallback
	}

	local function applyControllerChipVisuals()
		local color = chipIconState.colorOverride or Theme:Get().Accent
		controllerChipIcon.SetFallback(chipIconState.fallback, chipIconState.colorOverride or color)
		controllerChipIcon.SetIcon(chipIconState.icon, color)
		controllerChipIcon.SetColor(color)
		controllerChip.TextColor3 = color
		if chipStroke then
			chipStroke.Color = color
		end
		if chipGlow and chipGlow.Parent then
			chipGlow.Color = color
		end
	end

	local function setChipIcon(icon, opts)
		opts = opts or {}

		if icon ~= nil then
			if icon == false then
				chipIconState.icon = nil
			else
				chipIconState.icon = icon
			end
		end

		if opts.UseThemeColor then
			chipIconState.colorOverride = nil
		elseif opts.Color ~= nil then
			chipIconState.colorOverride = opts.Color
		end

		if opts.Fallback ~= nil then
			chipIconState.fallback = opts.Fallback
		end

		applyControllerChipVisuals()
	end

	setChipIcon(chipIconRequested, {
		Color = chipIconOverrideColor,
		Fallback = chipIconFallback,
		UseThemeColor = chipIconOverrideColor == nil
	})

	-- Add rotating shine effect
	local chipShine = Instance.new("Frame")
	chipShine.Name = "Shine"
	chipShine.BackgroundTransparency = 1
	chipShine.Size = UDim2.new(1, 0, 1, 0)
	chipShine.Position = UDim2.new(0, 0, 0, 0)
	chipShine.ZIndex = 210
	chipShine.Parent = controllerChip
	UIHelpers.corner(chipShine, 25)

	local shineGradient = Instance.new("UIGradient")
	shineGradient.Name = "ShineGradient"
	shineGradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.3, 0.8),
		NumberSequenceKeypoint.new(0.5, 0.6),
		NumberSequenceKeypoint.new(0.7, 0.8),
		NumberSequenceKeypoint.new(1, 1)
	})
	shineGradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 255, 255)),
		ColorSequenceKeypoint.new(0.5, pal.Accent),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 255, 255))
	})
	shineGradient.Rotation = 0
	shineGradient.Parent = chipShine

	local shineRotation
	shineRotation = RS.Heartbeat:Connect(function()
		if controllerChip.Visible and shineGradient then
			shineGradient.Rotation = (shineGradient.Rotation + 2) % 360
		end
	end)
	Lifecycle:Track(shineRotation)

	-- Particle background layer for controller chip (circular, behind icon)
	local chipParticleLayer = Instance.new("Frame")
	chipParticleLayer.Name = "ChipParticleLayer"
	chipParticleLayer.BackgroundTransparency = 1
	chipParticleLayer.BorderSizePixel = 0
	chipParticleLayer.Size = UDim2.new(1, 0, 1, 0)
	chipParticleLayer.Position = UDim2.new(0, 0, 0, 0)
	chipParticleLayer.ZIndex = 190 -- Below chip content (200), above background
	chipParticleLayer.ClipsDescendants = true -- Clip to circular chip boundary
	chipParticleLayer.Parent = controllerChip
	UIHelpers.corner(chipParticleLayer, 25) -- Match chip corner radius

	-- Enhanced particle flow system for minimize/restore transitions
	local function createParticleFlow(startPos, endPos, count, duration, flowType)
		for i = 1, count do
			local particle = Instance.new("Frame")
			particle.Size = UDim2.new(0, math.random(2, 12), 0, math.random(2, 12))
			particle.BackgroundColor3 = pal.Accent
			particle.BackgroundTransparency = math.random(40, 70) / 100
			particle.BorderSizePixel = 0
			particle.Position = UDim2.new(0, startPos.X, 0, startPos.Y)
			particle.ZIndex = 999
			particle.Parent = host
			UIHelpers.corner(particle, math.random(2, 6))

			local delay = (i / count) * (duration * 0.7)
			task.delay(delay, function()
				if not particle or not particle.Parent then return end

				if flowType == "spread" then
					local angle = (i / count) * math.pi * 2
					local spreadRadius = math.random(300, 450)
					local spreadX = endPos.X + math.cos(angle) * spreadRadius
					local spreadY = endPos.Y + math.sin(angle) * spreadRadius
					local midX = (startPos.X + spreadX) / 2 + math.random(-80, 80)
					local midY = (startPos.Y + spreadY) / 2 + math.random(-80, 80)

					Animator:Tween(particle, {
						Position = UDim2.new(0, midX, 0, midY),
						BackgroundTransparency = 0.2,
						Size = UDim2.new(0, math.random(8, 14), 0, math.random(8, 14))
					}, TweenInfo.new(duration * 0.5, Enum.EasingStyle.Sine, Enum.EasingDirection.Out))

					task.wait(duration * 0.5)
					if not particle or not particle.Parent then return end

					Animator:Tween(particle, {
						Position = UDim2.new(0, spreadX, 0, spreadY),
						BackgroundTransparency = 0.3,
						Size = UDim2.new(0, math.random(6, 10), 0, math.random(6, 10))
					}, TweenInfo.new(duration * 0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut))

					task.wait(duration * 0.45)
					if not particle or not particle.Parent then return end

					local orbitX = spreadX + math.random(-30, 30)
					local orbitY = spreadY + math.random(-30, 30)
					Animator:Tween(particle, {
						Position = UDim2.new(0, orbitX, 0, orbitY),
						BackgroundTransparency = 0.6,
						Size = UDim2.new(0, math.random(4, 8), 0, math.random(4, 8))
					}, TweenInfo.new(duration * 0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut))

					task.wait(duration * 0.3)
					if not particle or not particle.Parent then return end

					Animator:Tween(particle, {
						BackgroundTransparency = 1,
						Size = UDim2.new(0, 2, 0, 2)
					}, TweenInfo.new(duration * 0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out))

					task.wait(duration * 0.25)
					if particle and particle.Parent then
						particle:Destroy()
					end
				else
					local angle = (i / count) * math.pi * 2
					local gatherRadius = math.random(300, 450)
					local gatherStartX = startPos.X + math.cos(angle) * gatherRadius
					local gatherStartY = startPos.Y + math.sin(angle) * gatherRadius

					particle.Position = UDim2.new(0, gatherStartX, 0, gatherStartY)
					particle.BackgroundTransparency = 0.6
					particle.Size = UDim2.new(0, math.random(4, 10), 0, math.random(4, 10))

					local midX = (gatherStartX + endPos.X) / 2 + math.random(-80, 80)
					local midY = (gatherStartY + endPos.Y) / 2 + math.random(-80, 80)

					Animator:Tween(particle, {
						Position = UDim2.new(0, midX, 0, midY),
						BackgroundTransparency = 0.2,
						Size = UDim2.new(0, math.random(8, 12), 0, math.random(8, 12))
					}, TweenInfo.new(duration * 0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.In))

					task.wait(duration * 0.45)
					if not particle or not particle.Parent then return end

					Animator:Tween(particle, {
						Position = UDim2.new(0, endPos.X, 0, endPos.Y),
						BackgroundTransparency = 0.1,
						Size = UDim2.new(0, math.random(5, 8), 0, math.random(5, 8))
					}, TweenInfo.new(duration * 0.5, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut))

					task.wait(duration * 0.5)
					if not particle or not particle.Parent then return end

					Animator:Tween(particle, {
						Position = UDim2.new(0, endPos.X, 0, endPos.Y),
						BackgroundTransparency = 1,
						Size = UDim2.new(0, 1, 0, 1)
					}, TweenInfo.new(duration * 0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.In))

					task.wait(duration * 0.25)
					if particle and particle.Parent then
						particle:Destroy()
					end
				end
			end)
		end
	end

	local isMinimized = false
	-- isAnimating already declared at top with drag variables (line 330)

	-- Prevent content from spilling outside the window shell while the minimize/restore
	-- animation runs (the Profiles tab previously leaked the body frame when shrinking).
	local function applyMinimizeClipping()
		root.ClipsDescendants = true
		panelMask.ClipsDescendants = true
		content.ClipsDescendants = true
		particleLayer.ClipsDescendants = true
	end

	local function restoreDefaultClipping()
		if not isMinimized then
			root.ClipsDescendants = defaultRootClip
			panelMask.ClipsDescendants = defaultPanelClip
			content.ClipsDescendants = defaultContentClip
			particleLayer.ClipsDescendants = defaultParticleClip
		end
	end

	local function minimizeWindow()
		if isMinimized or isAnimating then return end
		isMinimized = true
		isAnimating = true  -- ✅ LOCK drag during animation
		lastWindowSize = root.Size
		rememberWindowPosition(root.Position)
		if Overlay then
			Overlay:HideBlocker(true)
		end
		applyMinimizeClipping()
		Animator:Ripple(minimizeBtn, 16, 12)
		snapshotLayout("pre-minimize")

		if Particles then
			Particles:Stop(true)
		end

		local chipTargetPos = UDim2.new(0.5, 0, 0.5, 0)
		if RvrseUI._controllerChipPosition then
			local saved = RvrseUI._controllerChipPosition
			chipTargetPos = UDim2.new(saved.XScale, saved.XOffset, saved.YScale, saved.YOffset)
		end

		local chipTargetOffset = toScreenOffset(chipTargetPos)

		controllerChip.Position = chipTargetPos

		local minimizeTween = Animator:Tween(root, {
			Size = UDim2.new(0, 20, 0, 20),
			Position = chipTargetOffset,
			BackgroundTransparency = 1,
			Rotation = 0
		}, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut))

		minimizeTween.Completed:Wait()

		if not isMinimized then
			restoreDefaultClipping()
			isAnimating = false
			return
		end

		root.Visible = false
		root.Size = getFittedSize()
		root.Position = chipTargetOffset
		root.Rotation = 0

		controllerChip.Visible = true
		controllerChip.Size = UDim2.new(0, 0, 0, 0)

		if Particles then
			Particles:SetLayer(chipParticleLayer)
			Particles:Play("idle")
		end

		local chipGrowTween = Animator:Tween(controllerChip, {
			Size = UDim2.new(0, 50, 0, 50)
		}, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out))

		chipGrowTween.Completed:Wait()
		isAnimating = false
		Debug.printf("[MINIMIZE] ✅ Animation complete - drag unlocked")
	end

	local function restoreWindow()
		if not isMinimized or isAnimating then return end
		isMinimized = false
		isAnimating = true  -- ✅ LOCK drag during animation
		applyMinimizeClipping()
		Animator:Ripple(controllerChip, 25, 25)

		if Particles then
			Particles:Stop(true)
		end

		-- Calculate chip center position BEFORE shrinking
		local chipCenterPos = toScreenOffset(controllerChip.Position)

		local shrinkTween = Animator:Tween(controllerChip, {
			Size = UDim2.new(0, 0, 0, 0)
		}, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut))

		shrinkTween.Completed:Wait()
		controllerChip.Visible = false

		-- Fitted to the screen as it is NOW (it may have turned while minimized).
		local targetSize = getFittedSize()
		local fallbackPos = getCenteredPosition(targetSize)
		local storedPos = typeof(RvrseUI._lastWindowPosition) == "UDim2" and RvrseUI._lastWindowPosition or nil
		local targetPos = storedPos or lastWindowPosition or fallbackPos

		-- Clamp chip position and target position to stay on-screen
		local clampedChipPos = clampToScreen(chipCenterPos, targetSize)
		local clampedTargetPos = clampToScreen(targetPos, targetSize)

		-- Spawn window at clamped chip center, then animate to clamped original position
		root.Visible = true
		root.Size = targetSize
		root.Position = clampedChipPos
		root.Rotation = 0
		root.BackgroundTransparency = 1

		if Particles then
			Particles:SetLayer(particleLayer)
			Particles:Play("expand")
		end

		-- Animate FROM clamped chip center TO clamped original position
		local restoreTween = Animator:Tween(root, {
			Position = clampedTargetPos,
			BackgroundTransparency = 1
		}, TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out))

		task.defer(function()
			snapshotLayout("post-restore")
		end)

		restoreTween.Completed:Wait()
		task.wait(0.05)
		isAnimating = false
		lastWindowSize = targetSize
		rememberWindowPosition(clampedTargetPos)
		Debug.printf("[RESTORE] ✅ Animation complete - drag unlocked")

		task.delay(0.25, function()
			if Particles and not isMinimized then
				Particles:SetState("idle")
			end
		end)

		task.delay(0.05, restoreDefaultClipping)
	end

	-- ✅ v4.5.2: the screen changed size (a phone turned, a resized game window):
	-- the open window is fitted again and kept on the screen. A minimized one
	-- is fitted when it comes back (restoreWindow). The host is shared by every
	-- window, so its signal is tracked: it must not outlive this window.
	local function refitWindow()
		if isMinimized or isAnimating or not root.Parent then
			return
		end
		local size = getFittedSize()
		root.Size = size
		root.Position = clampToScreen(root.Position, size)
		lastWindowSize = size
		rememberWindowPosition(root.Position)
	end
	pcall(function()
		Lifecycle:Track(windowHost:GetPropertyChangedSignal("AbsoluteSize"):Connect(refitWindow))
	end)

	minimizeBtn.MouseButton1Click:Connect(minimizeWindow)

	-- ═══════════════════════════════════════════════════════════════
	-- SIMPLE DRAG SYSTEM - Controller Chip (Classic Roblox Pattern)
	-- ═══════════════════════════════════════════════════════════════

	local chipDragging = false
	local chipWasDragged = false
	local chipDragInput = nil
	local chipDragStart = nil
	local chipStartPos = nil

	-- Helper to update chip position
	local function updateChipPosition(input)
		local delta = input.Position - chipDragStart
		controllerChip.Position = UDim2.new(
			chipStartPos.X.Scale,
			chipStartPos.X.Offset + delta.X,
			chipStartPos.Y.Scale,
			chipStartPos.Y.Offset + delta.Y
		)
	end

	-- Restore window on click (only if not dragged)
	controllerChip.MouseButton1Click:Connect(function()
		if not chipWasDragged then
			restoreWindow()
		end
		chipWasDragged = false
	end)

	-- Start chip drag
	controllerChip.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or
		   input.UserInputType == Enum.UserInputType.Touch then

			-- Block drag during animations
			if isAnimating then
				Debug.printf("[CHIP DRAG] ⚠️ Drag blocked - animation in progress")
				return
			end

			chipDragging = true
			chipWasDragged = false
			chipDragStart = input.Position
			chipStartPos = controllerChip.Position

			-- Throttle particles during chip drag
			if Particles and isMinimized then
				Particles:SetState("dragging")
			end

			Debug.printf("[CHIP DRAG] Started - mouse: (%.1f, %.1f), chip: %s",
				input.Position.X, input.Position.Y, tostring(controllerChip.Position))

			input.Changed:Connect(function()
				if input.UserInputState == Enum.UserInputState.End then
					chipDragging = false

					-- Restore idle particles after drag
					if Particles and isMinimized then
						Particles:SetState("idle")
					end

					-- Save final position
					RvrseUI._controllerChipPosition = {
						XScale = controllerChip.Position.X.Scale,
						XOffset = controllerChip.Position.X.Offset,
						YScale = controllerChip.Position.Y.Scale,
						YOffset = controllerChip.Position.Y.Offset
					}

					Debug.printf("[CHIP DRAG] Finished - chip: %s", tostring(controllerChip.Position))
				end
			end)
		end
	end)

	-- Track input changes
	controllerChip.InputChanged:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseMovement or
		   input.UserInputType == Enum.UserInputType.Touch then
			chipDragInput = input
		end
	end)

	-- Update position during drag
	Lifecycle:Track(UIS.InputChanged:Connect(function(input)
		if input == chipDragInput and chipDragging then
			chipWasDragged = true  -- Mark as dragged so click doesn't restore
			updateChipPosition(input)
		end
	end))

	if RvrseUI._controllerChipPosition then
		local savedPos = RvrseUI._controllerChipPosition
		controllerChip.Position = UDim2.new(
			savedPos.XScale,
			savedPos.XOffset,
			savedPos.YScale,
			savedPos.YOffset
		)
	end

	-- Save and restore window position
	local windowData = {
		isMinimized = function() return isMinimized end,
		restoreFunction = restoreWindow,
		minimizeFunction = minimizeWindow,
		destroyFunction = nil
	}
	RvrseUI.UI:RegisterToggleTarget(root, windowData)

	-- Tab management
	local activePage
	local tabs = {}

	local WindowAPI = {}
	function WindowAPI:SetTitle(t) title.Text = t or name end
	function WindowAPI:Hide() setHidden(true) end

	function WindowAPI:SetIcon(newIcon)
		if not newIcon then return end

		for _, child in ipairs(iconHolder:GetChildren()) do
			if child:IsA("ImageLabel") or child:IsA("TextLabel") then
				child:Destroy()
			end
		end

		local iconAsset, iconType = Icons.resolveIcon(newIcon)

		if iconType == "image" then
			local img = Instance.new("ImageLabel")
			img.BackgroundTransparency = 1
			img.Image = iconAsset
			img.Size = UDim2.new(1, 0, 1, 0)
			img.ImageColor3 = pal.Accent
			img.Parent = iconHolder
			UIHelpers.corner(img, 8)
		elseif iconType == "sprite" and iconAsset then
			local img = Instance.new("ImageLabel")
			img.BackgroundTransparency = 1
			img.Image = "rbxassetid://" .. iconAsset.id
			img.ImageRectSize = iconAsset.imageRectSize
			img.ImageRectOffset = iconAsset.imageRectOffset
			img.Size = UDim2.new(1, 0, 1, 0)
			img.ImageColor3 = pal.Accent
			img.Parent = iconHolder
			UIHelpers.corner(img, 8)
		elseif iconType == "text" then
			local iconTxt = Instance.new("TextLabel")
			iconTxt.BackgroundTransparency = 1
			iconTxt.Font = Enum.Font.GothamBold
			iconTxt.TextSize = 20
			iconTxt.TextColor3 = pal.Accent
			iconTxt.Text = iconAsset
			iconTxt.Size = UDim2.new(1, 0, 1, 0)
			iconTxt.Parent = iconHolder
		end
	end

	function WindowAPI:SetTokenIcon(tokenIcon, opts)
		opts = opts or {}

		if opts.Reset then
			local resetIcon = RvrseUI._tokenIcon
			if resetIcon == nil then
				resetIcon = "lucide://gamepad-2"
			end
			setChipIcon(resetIcon, {
				Color = RvrseUI._tokenIconColor,
				Fallback = RvrseUI._tokenIconFallback,
				UseThemeColor = RvrseUI._tokenIconColor == nil
			})
		else
			local applyOpts = {}

			if opts.Color == false then
				applyOpts.UseThemeColor = true
			elseif opts.Color ~= nil then
				applyOpts.Color = opts.Color
			end

			if opts.UseThemeColor then
				applyOpts.UseThemeColor = true
			end

			if opts.Fallback ~= nil then
				applyOpts.Fallback = opts.Fallback
			end

			setChipIcon(tokenIcon, applyOpts)
		end

		return chipIconState.icon, chipIconState.colorOverride, chipIconState.fallback
	end

	function WindowAPI:GetTokenIcon()
		return chipIconState.icon, chipIconState.colorOverride, chipIconState.fallback
	end

	-- The ONE way a window closes (X button, Window:Destroy(), RvrseUI:Destroy(),
	-- destroy key). Safe to call any number of times; only the first counts.
	teardownWindow = function(reason)
		if Lifecycle.destroyed then
			return false
		end
		Lifecycle.destroyed = true
		Lifecycle.reason = reason or "destroy"
		Debug.printf("[LIFECYCLE] Closing window '%s' (%s)", name, Lifecycle.reason)

		-- 1. TurnOffTogglesOnClose / per-toggle TurnOffOnClose: ON toggles run their
		--    own OnChanged(false) so the script undoes its features. Saved
		--    configs keep the ON state.
		for _, turnOff in ipairs(Lifecycle._toggleOffs) do
			local ok, err = pcall(turnOff, Lifecycle.turnOffToggles)
			if not ok then
				warn("[RvrseUI] TurnOffTogglesOnClose error:", err)
			end
		end

		-- 2. Tell the script (OnClose callbacks run once each, isolated from each other)
		for _, callback in ipairs(Lifecycle._closeCallbacks) do
			task.spawn(function()
				local ok, err = pcall(callback, Lifecycle.reason)
				if not ok then
					warn("[RvrseUI] OnClose callback error:", err)
				end
			end)
		end

		-- 3. Release everything this window started (listeners, loops, panels, script items)
		Lifecycle:ReleaseAll()

		-- 4. Leave the shared registries (only THIS window)
		RvrseUI.UI:UnregisterToggleTarget(root)
		local index = table.find(RvrseUI._windows, WindowAPI)
		if index then
			table.remove(RvrseUI._windows, index)
		end
		if Overlay then
			Overlay:HideBlocker(true)
		end
		if Particles and Particles.GetLayer then
			local layer = Particles:GetLayer()
			if layer == particleLayer or layer == chipParticleLayer then
				Particles:Stop(true)
				Particles:SetLayer(nil)
			end
		end

		-- 5. Fade out, then remove this window's instances; the last window also
		--    removes RvrseUI's shared host, overlay, hotkeys and particle loop.
		Animator:Tween(root, {BackgroundTransparency = 1}, Animator.Spring.Fast)
		Animator:Tween(chip, {BackgroundTransparency = 1}, Animator.Spring.Fast)
		task.delay(0.3, function()
			for _, inst in ipairs({ root, chip, controllerChip, windowCustomHost }) do
				if inst and inst.Parent then
					inst:Destroy()
				end
			end
			if WindowBuilder:CountOpenWindows(RvrseUI) == 0 then
				WindowBuilder:TeardownShared({
					RvrseUI = RvrseUI,
					Host = host,
					Overlay = Overlay,
					Layers = Layers,
					Hotkeys = Hotkeys,
					Particles = Particles,
				})
				Debug.printf("Interface destroyed - No trace remaining")
			else
				Debug.printf("Window closed: %s", tostring(name))
			end
		end)
		return true
	end

	-- Close this window. Does not yield; OnClose callbacks fire right away.
	function WindowAPI:Destroy(reason)
		teardownWindow(type(reason) == "string" and reason or "destroy")
	end

	-- Run callback(reason) once when this window closes, however it closes.
	-- reason: "close-button" | "destroy" | "destroy-key" | "rvrseui-destroy"
	function WindowAPI:OnClose(callback)
		assert(type(callback) == "function", "[RvrseUI] Window:OnClose expects a function")
		if Lifecycle.destroyed then
			task.spawn(callback, Lifecycle.reason)
			return
		end
		table.insert(Lifecycle._closeCallbacks, callback)
	end

	-- Hand RvrseUI something to clean up when this window closes:
	-- RBXScriptConnection, Instance, thread, function, or object with :Disconnect()/:Destroy().
	-- Returns the item, so `local conn = Window:Track(signal:Connect(fn))` works.
	function WindowAPI:Track(item)
		return Lifecycle:Track(item)
	end

	function WindowAPI:IsDestroyed()
		return Lifecycle.destroyed
	end

	windowData.destroyFunction = function()
		teardownWindow("destroy-key")
	end

	local firstShowCompleted = false

	function WindowAPI:Show()
		setHidden(false)

		if not firstShowCompleted then
			firstShowCompleted = true
			hideSplashAndShowRoot()

			task.defer(function()
				if RvrseUI.ConfigurationSaving and RvrseUI.ConfigurationFileName then
					Debug.printf("📂 Loading configuration (after elements created)...")
					local success, message = RvrseUI:LoadConfiguration()
					if success then
						Debug.printf("✅ Configuration loaded successfully")
					else
						-- A real failure the developer needs to see, so it stays
						-- visible -- but through warn(), which is Roblox's channel
						-- for it, not a bare print in everyone's output.
						warn("[RvrseUI] Config load warning:", message)
					end
					task.wait(0.1)
				end
			end)
		else
			hideSplashAndShowRoot()
		end
	end

	-- CreateTab uses TabBuilder module
	function WindowAPI:CreateTab(t)
		return TabBuilder.CreateTab(t, {
			Theme = Theme,
			UIHelpers = UIHelpers,
			Animator = Animator,
			Icons = Icons,
			SectionBuilder = SectionBuilder,
			tabBar = tabBar,
			body = body,
			tabs = tabs,
			activePage = activePage,
			RvrseUI = RvrseUI,
			Elements = Elements,
			UIS = UIS,
			OverlayLayer = overlayLayer,
			Overlay = Overlay,
			Lifecycle = Lifecycle
		})
	end

	-- Switch to a tab from code, the same as clicking it. `target` is the tab's
	-- position (1 = the first tab created), its Title, or the tab CreateTab returned.
	-- Returns true when a tab was selected. An unknown target warns and returns false
	-- instead of erroring, so a bad call can never stop the script that made it.
	function WindowAPI:SelectTab(target)
		if Lifecycle.destroyed then
			return false
		end
		local kind = typeof(target)
		for index, tabData in ipairs(tabs) do
			if (kind == "number" and index == target)
				or (kind == "string" and tabData.title == target)
				or (kind == "table" and tabData.api == target) then
				tabData.activate()
				return true
			end
		end
		warn("[RvrseUI] Window:SelectTab: no tab matches " .. tostring(target))
		return false
	end

	if RvrseUI.ConfigurationSaving and cfg.ConfigurationManager ~= false then
		task.defer(function()
			local ok, err = pcall(function()
				local managerOptions = typeof(cfg.ConfigurationManager) == "table" and cfg.ConfigurationManager or {}
				local tabTitle = managerOptions.TabName or "Profiles"
				local tabIcon = managerOptions.Icon or "folder"
				local sectionTitle = managerOptions.SectionTitle or "Configuration Profiles"
				local profilePlaceholder = managerOptions.NewProfilePlaceholder or "my_profile"
				local dropdownPlaceholder = managerOptions.DropdownPlaceholder or "Select profile"

				local function safeNotify(title, message, kind)
					local notifyPayload = {
						Title = title or "Profiles",
						Message = message or "",
						Duration = 3,
						Type = kind or "info"
					}
					local okNotify = pcall(function()
						return RvrseUI:Notify(notifyPayload)
					end)
					if not okNotify then
						-- Last resort: Notify itself threw, so the message would
						-- otherwise be lost. Only fires on a real failure.
						warn("[RvrseUI]", notifyPayload.Title .. ":", notifyPayload.Message)
					end
				end

				local function trim(str)
					return (str:gsub("^%s+", ""):gsub("%s+$", ""))
				end

				local function containsValue(list, value)
					for _, item in ipairs(list) do
						if item == value then
							return true
						end
					end
					return false
				end

				local profilesTab = WindowAPI:CreateTab({
					Title = tabTitle,
					Icon = tabIcon
				})
				local profileSection = profilesTab:CreateSection(sectionTitle)

				local folderLabel = profileSection:CreateLabel({
					Text = "Folder: " .. (RvrseUI.ConfigurationFolderName or "(workspace)")
				})

				local activeLabel = profileSection:CreateLabel({
					Text = "Active Profile: " .. (RvrseUI.ConfigurationFileName or "none")
				})

				local selectedProfile = RvrseUI.ConfigurationFileName
				local lastProfileList = {}
				local profilesDropdown

				local function updateLabels(profileName)
					folderLabel:Set("Folder: " .. (RvrseUI.ConfigurationFolderName or "(workspace)"))
					activeLabel:Set("Active Profile: " .. (profileName or "none"))
				end

				local function gatherProfiles()
					local list, warning = RvrseUI:ListProfiles()
					list = list or {}
					table.sort(list)
					return list, warning
				end

					local function refreshProfiles(target, opts)
						opts = opts or {}
						local list, warning = gatherProfiles()
						lastProfileList = list
						Debug.printf("[Profiles] refresh count=%d", #list)
						if profilesDropdown then
							profilesDropdown:Refresh(list)
						end
						if warning and not opts.suppressWarning and managerOptions.SuppressWarnings ~= true then
							safeNotify("Profiles", tostring(warning), "warning")
						end

						local resolveTarget = target
					if resolveTarget and not containsValue(list, resolveTarget) then
						resolveTarget = nil
					end
					if not resolveTarget and selectedProfile and containsValue(list, selectedProfile) then
						resolveTarget = selectedProfile
					end
					if not resolveTarget and list[1] then
						resolveTarget = list[1]
					end

					selectedProfile = resolveTarget
						if resolveTarget and profilesDropdown then
							profilesDropdown:Set({resolveTarget}, true)
							updateLabels(resolveTarget)
						else
							updateLabels(nil)
						end

					return list
				end

				local function applyProfile(profileName, opts)
					opts = opts or {}
					if not profileName or profileName == "" then
						safeNotify("Profiles", "No profile selected", "warning")
						return false
					end

					local base = profileName:gsub("%.json$", "")
					local setOk, setMsg = RvrseUI:SetConfigProfile(base)
					if not setOk then
						safeNotify("Profiles", tostring(setMsg), "error")
						return false
					end

					local loadOk, loadMsg = RvrseUI:LoadConfigByName(base)
					if loadOk then
						selectedProfile = profileName
						refreshProfiles(profileName, {suppressWarning = true})
						if not opts.muteNotify then
							safeNotify("Profiles", "Loaded " .. profileName, "success")
						end
						return true
					else
						safeNotify("Profiles", "Load failed: " .. tostring(loadMsg), "error")
						return false
					end
				end

					profilesDropdown = profileSection:CreateDropdown({
						Text = "Profiles",
						Values = {},
						PlaceholderText = dropdownPlaceholder,
						Overlay = false,
						CurrentOption = selectedProfile and {selectedProfile} or nil,
						OnOpen = function()
							refreshProfiles(selectedProfile, {suppressWarning = true})
						end,
						OnChanged = function(values)
						if type(values) ~= "table" or #values == 0 then
							return
						end

						local chosen = values[#values]
						if chosen == nil then
							return
						end

						-- If the last value matches the previous selection, look for another candidate
						if chosen == selectedProfile and #values > 1 then
							for _, candidate in ipairs(values) do
								if candidate ~= selectedProfile then
									chosen = candidate
									break
								end
							end
						end

						-- Collapse the multi-select array down to the resolved choice
						profilesDropdown:Set({chosen}, true)

						if not containsValue(lastProfileList, chosen) then
							return
						end

						if chosen == selectedProfile then
							updateLabels(chosen)
							return
						end

						if applyProfile(chosen) and profilesDropdown then
							profilesDropdown:Set({chosen}, true)
							profilesDropdown:SetOpen(false)
						else
							-- Revert visual selection on failure
							if selectedProfile then
								profilesDropdown:Set({selectedProfile}, true)
							else
								profilesDropdown:ClearAll()
							end
						end
					end
				})

				local newProfileName = ""
					local nameInput = profileSection:CreateTextBox({
						Text = "New Profile",
						Placeholder = profilePlaceholder,
						OnChanged = function(value)
							newProfileName = trim(value or "")
						end
					})

					profileSection:CreateButton({
						Text = "Refresh Profiles",
						Icon = "lucide://refresh-ccw",
						Callback = function()
							refreshProfiles(selectedProfile)
							safeNotify("Profiles", "Profile list refreshed", "info")
						end
					})

					profileSection:CreateButton({
						Text = "Save Current",
						Icon = "lucide://save",
						Callback = function()
							local okSave, saveMsg = RvrseUI:SaveConfiguration()
							if okSave then
								local active = RvrseUI.ConfigurationFileName or selectedProfile
								safeNotify("Profiles", "Saved to " .. tostring(active or "config"), "success")
							refreshProfiles(active, {suppressWarning = true})
						else
							safeNotify("Profiles", "Save failed: " .. tostring(saveMsg), "error")
						end
					end
					})

					profileSection:CreateButton({
						Text = "Save As",
						Icon = "lucide://folder-plus",
						Callback = function()
							local trimmed = trim(newProfileName)
							if trimmed == "" then
								safeNotify("Profiles", "Enter a profile name first", "warning")
								return
						end
						local okSaveAs, saveAsMsg = RvrseUI:SaveConfigAs(trimmed)
						if okSaveAs then
							local fileName = trimmed:gsub("%.json$", "") .. ".json"
							safeNotify("Profiles", "Saved " .. fileName, "success")
							refreshProfiles(fileName, {suppressWarning = true})
							if managerOptions.ClearNameAfterSave ~= false then
								newProfileName = ""
								nameInput:Set("")
							end
						else
							safeNotify("Profiles", "Save As failed: " .. tostring(saveAsMsg), "error")
						end
					end
					})

					profileSection:CreateButton({
						Text = "Load Selected",
						Icon = "lucide://download",
						Callback = function()
							if not selectedProfile then
								safeNotify("Profiles", "No profile selected", "warning")
								return
							end
						applyProfile(selectedProfile, {muteNotify = false})
					end
					})

					profileSection:CreateButton({
						Text = "Delete Profile",
						Icon = "lucide://trash-2",
						Callback = function()
							if not selectedProfile then
								safeNotify("Profiles", "No profile selected", "warning")
								return
						end
						local base = selectedProfile:gsub("%.json$", "")
						local okDelete, deleteMsg = RvrseUI:DeleteProfile(base)
						if okDelete then
							safeNotify("Profiles", "Deleted " .. selectedProfile, "warning")
							selectedProfile = nil
							refreshProfiles(nil, {suppressWarning = true})
						else
							safeNotify("Profiles", "Delete failed: " .. tostring(deleteMsg), "error")
						end
					end
				})

				profileSection:CreateToggle({
					Text = "Auto Save",
					TurnOffOnClose = false, -- a saved preference, not a feature: never switch it off on close
					State = RvrseUI:IsAutoSaveEnabled(),
					OnChanged = function(state)
						RvrseUI:SetAutoSaveEnabled(state)
						safeNotify("Profiles", state and "Auto save enabled" or "Auto save disabled", state and "info" or "warning")
					end
				})

				refreshProfiles(selectedProfile, {suppressWarning = true})
			end)
			if not ok then
				warn("[RvrseUI] Config manager initialization failed:", err)
			end
		end)
	end

	-- Welcome notifications
	if NotificationsService and NotificationsService.Notify then
		if not cfg.DisableBuildWarnings then
			NotificationsService:Notify({
				Title = "RvrseUI v2.0",
				Message = "Modern UI loaded successfully",
				Duration = 2,
				Type = "success"
			})
		end
		if not cfg.DisableRvrseUIPrompts then
			NotificationsService:Notify({
				Title = "Tip",
				Message = "Press " .. toggleKey.Name .. " to toggle UI",
				Duration = 3,
				Type = "info"
			})
		end
	end

	-- Pill sync and theme toggle (lines 3816-3916)
	local function syncPillFromTheme()
		local t = Theme.Current
		local currentPal = Theme:Get()
		local iconName = t == "Dark" and "lucide://moon" or "lucide://sun"
		themeIcon.SetIcon(iconName, currentPal.Accent)
		themeIcon.SetColor(currentPal.Accent)
		themeToggle.TextColor3 = currentPal.Accent
		themeToggle.BackgroundColor3 = currentPal.Elevated
		themeTooltip.Text = "  Theme: " .. t .. "  "
		UIHelpers.stroke(themeToggle, currentPal.Border, 1)
	end

	themeToggle.MouseButton1Click:Connect(function()
		local newTheme = Theme.Current == "Dark" and "Light" or "Dark"
		Theme:Switch(newTheme)

		local newPal = Theme:Get()

		syncPillFromTheme()

		panelMask.BackgroundColor3 = newPal.Card
		UIHelpers.stroke(root, newPal.Border, 1.5)

		header.BackgroundColor3 = newPal.Elevated
		UIHelpers.stroke(header, newPal.Border, 1)
		headerDivider.BackgroundColor3 = newPal.Divider
		title.TextColor3 = newPal.Text

		minimizeBtn.BackgroundColor3 = newPal.Elevated
		minimizeIcon.SetColor(newPal.Accent)
		UIHelpers.stroke(minimizeBtn, newPal.Border, 1)

		themeToggle.BackgroundColor3 = newPal.Elevated
		themeToggle.TextColor3 = newPal.Accent
		UIHelpers.stroke(themeToggle, newPal.Border, 1)

		bellToggle.BackgroundColor3 = newPal.Elevated
		UIHelpers.stroke(bellToggle, newPal.Border, 1)
		syncBellIcon()

		closeBtn.BackgroundColor3 = newPal.Elevated
		closeIcon.SetColor(newPal.Error)
		UIHelpers.stroke(closeBtn, newPal.Border, 1)

		controllerChip.BackgroundColor3 = newPal.Card
		applyControllerChipVisuals()

		tabBar.BackgroundColor3 = newPal.Card
		UIHelpers.stroke(tabBar, newPal.Border, 1)
		tabBar.ScrollBarImageColor3 = newPal.Border

		body.BackgroundColor3 = newPal.Elevated
		UIHelpers.stroke(body, newPal.Border, 1)

		-- Update splash screen elements only if they still exist (destroyed after init)
		if splash and splash.Parent then
			splash.BackgroundColor3 = newPal.Elevated
		end
		if loadingBar and loadingBar.Parent then
			loadingBar.BackgroundColor3 = newPal.Border
		end
		if loadingFill and loadingFill.Parent then
			loadingFill.BackgroundColor3 = newPal.Accent
			local loadingGradient = loadingFill:FindFirstChildOfClass("UIGradient")
			if loadingGradient then
				loadingGradient.Color = ColorSequence.new(newPal.Accent, newPal.AccentHover)
			end
		end

		for _, tabData in ipairs(tabs) do
			local isActive = tabData.btn:GetAttribute("Active") == true
			tabData.btn.BackgroundColor3 = isActive and newPal.Active or newPal.Card
			tabData.btn.TextColor3 = isActive and newPal.Text or newPal.TextSub
			tabData.indicator.BackgroundColor3 = newPal.Accent
			tabData.page.ScrollBarImageColor3 = newPal.Border

			if tabData.icon then
				tabData.icon.ImageColor3 = isActive and newPal.Text or newPal.TextSub
			end
		end

		snapshotLayout("theme-switch")

		Animator:Ripple(themeToggle, 25, 12)

		if RvrseUI.ConfigurationSaving then
			RvrseUI:_autoSave()
		end

		if NotificationsService and NotificationsService.Notify then
			NotificationsService:Notify({
				Title = "Theme Changed",
				Message = "Switched to " .. newTheme .. " mode",
				Duration = 2,
				Type = "info"
			})
		end
	end)

	task.defer(syncPillFromTheme)

	table.insert(RvrseUI._windows, WindowAPI)

	task.defer(function()
		if not Lifecycle.destroyed then
			WindowAPI:Show()
		end
	end)

	return WindowAPI
end

-- Windows that are still open (closing removes a window from RvrseUI._windows)
function WindowBuilder:CountOpenWindows(RvrseUI)
	local open = 0
	for _, window in ipairs(RvrseUI._windows) do
		if type(window) == "table" and type(window.IsDestroyed) == "function" and not window:IsDestroyed() then
			open += 1
		end
	end
	return open
end

-- Remove RvrseUI's shared pieces once no window is open: the host ScreenGui
-- (notifications), the overlay ScreenGui and its listeners, the hotkey
-- listener and the particle loop. Idempotent; CreateWindow() rebuilds them.
-- shared = { RvrseUI, Host, Overlay, Layers, Hotkeys, Particles } (all optional)
function WindowBuilder:TeardownShared(shared)
	if shared.Host and shared.Host.Parent then
		shared.Host:Destroy()
	end
	if shared.Overlay and shared.Overlay.Teardown then
		shared.Overlay:Teardown()
	end
	if shared.Layers and shared.Layers.Teardown then
		shared.Layers:Teardown()
	end
	if shared.Hotkeys and shared.Hotkeys.Teardown then
		shared.Hotkeys:Teardown()
	end
	if shared.Particles and shared.Particles.Teardown then
		shared.Particles:Teardown()
	end
	local RvrseUI = shared.RvrseUI
	if RvrseUI then
		if RvrseUI._lockListeners then
			table.clear(RvrseUI._lockListeners)
		end
		if RvrseUI._themeListeners then
			table.clear(RvrseUI._themeListeners)
		end
	end
end

return WindowBuilder

