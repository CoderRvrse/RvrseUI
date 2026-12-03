-- tools/build.lua
-- Pure Luau build script that reconstructs the RvrseUI monolith

local Modules = {
    "src/Version.lua",
    "src/Debug.lua",
    "src/Obfuscation.lua",
    "src/Icons.lua",
    "src/LucideIcons.lua",
    "src/lucide-icons-data.lua",
    "src/Theme.lua",
    "src/Animator.lua",
    "src/State.lua",
    "src/UIHelpers.lua",
    "src/Config.lua",
    "src/WindowManager.lua",
    "src/Hotkeys.lua",
    "src/Notifications.lua",
    "src/Layers.lua",
    "src/Overlay.lua",
    "src/KeySystem.lua",
    "src/Particles.lua",
    "src/Elements/Button.lua",
    "src/Elements/Toggle.lua",
    "src/Elements/Dropdown.lua",
    "src/Elements/Slider.lua",
    "src/Elements/Keybind.lua",
    "src/Elements/TextBox.lua",
    "src/Elements/ColorPicker.lua",
    "src/Elements/Label.lua",
    "src/Elements/Paragraph.lua",
    "src/Elements/Divider.lua",
    "src/Elements/FilterableList.lua",
    "src/SectionBuilder.lua",
    "src/TabBuilder.lua",
    "src/WindowBuilder.lua"
}

-- The version and build id come from VERSION.json, NOT from a literal here and
-- NOT from the clock. build.js does the same, and these two builders must keep
-- producing identical output -- see CRITICAL WARNING #0.
--
-- A wall-clock timestamp made every rebuild "change" the file, which meant a
-- diff could never answer "does the committed monolith match its sources?".
-- That is exactly how this header kept saying v4.5.2 for five releases.
local function versionInfo()
	local f = assert(io.open("VERSION.json", "r"), "VERSION.json not found -- run from the repo root")
	local raw = f:read("*a")
	f:close()
	local full = raw:match('"full"%s*:%s*"([^"]+)"')
	local build = raw:match('"build"%s*:%s*"([^"]+)"')
	assert(full and build, "VERSION.json is missing version.full or version.build")
	return full, build
end

local VERSION_FULL, VERSION_BUILD = versionInfo()

local HEADER = [[-- RvrseUI v]] .. VERSION_FULL .. [[ | Modern Professional UI Framework
-- Compiled from modular architecture (build ]] .. VERSION_BUILD .. [[)

-- Features: Lucide icon system, Organic Particle System, Unified Dropdowns, ColorPicker, Key System, Spring Animations, FilterableList, Lifecycle API
-- API: CreateWindow → CreateTab → CreateSection → {All 11 Elements}
-- Extras: Spore Bubble particles, Notify system, Theme switcher, LockGroup, Drag-to-move, Config persistence

-- 🏗️ ARCHITECTURE: This file is compiled from 31 modular files
-- Source: https://github.com/CoderRvrse/RvrseUI/tree/main/src
-- For modular version, use: require(script.init) instead of this file
]]

local SERVICES = [[

local TweenService = game:GetService("TweenService")
local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local RS = game:GetService("RunService")
local GuiService = game:GetService("GuiService")
local HttpService = game:GetService("HttpService")
local CoreGui = game:GetService("CoreGui")

local LP = Players.LocalPlayer
local PlayerGui = LP:WaitForChild("PlayerGui")
local Mouse = LP:GetMouse()

local RvrseUI = {}
]]

local INIT_SECTION = [[

-- ============================================
-- MODULE INITIALIZATION (compiled from init.lua)
-- ============================================

Obfuscation:Initialize()
Theme:Initialize()
Animator:Initialize(TweenService)
State:Initialize()

local function configLogger(...)
    if Debug and Debug.Print then
        Debug:Print(...)
    else
        print("[RvrseUI]", ...)
    end
end

Config:Init({
    State = State,
    Theme = Theme,
    dprintf = configLogger
})

UIHelpers:Initialize({
    Animator = Animator,
    Theme = Theme,
    Icons = Icons,
    PlayerGui = PlayerGui
})

LucideIcons:Initialize({
    HttpService = HttpService,
    Debug = Debug
})

Icons:Initialize({
    LucideIcons = LucideIcons
})

Elements = {
    Button = Button,
    Toggle = Toggle,
    Dropdown = Dropdown,
    Slider = Slider,
    Keybind = Keybind,
    TextBox = TextBox,
    ColorPicker = ColorPicker,
    Label = Label,
    Paragraph = Paragraph,
    Divider = Divider,
    FilterableList = FilterableList
}

RvrseUI.NotificationsEnabled = true

-- Where RvrseUI's screens live: PlayerGui at the top orders (AlwaysOnTop moves them)
Layers:Initialize({
    UIS = UIS,
    RunService = RS,
    GuiService = GuiService,
    PlayerGui = PlayerGui,
    CoreGui = CoreGui,
    Debug = Debug
})

local DEFAULT_HOST = Instance.new("ScreenGui")
DEFAULT_HOST.Name = Obfuscation.getObfuscatedName("gui")
DEFAULT_HOST.ResetOnSpawn = false
DEFAULT_HOST.IgnoreGuiInset = true
DEFAULT_HOST.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
Layers:Mount(DEFAULT_HOST, Layers.HOST)

local DEFAULT_OVERLAY = Instance.new("Frame")
DEFAULT_OVERLAY.Name = "RvrseUI_Overlay"
DEFAULT_OVERLAY.BackgroundTransparency = 1
DEFAULT_OVERLAY.BorderSizePixel = 0
DEFAULT_OVERLAY.ClipsDescendants = false
DEFAULT_OVERLAY.Visible = false
DEFAULT_OVERLAY.ZIndex = 20000
DEFAULT_OVERLAY.Size = UDim2.new(1, 0, 1, 0)
DEFAULT_OVERLAY.Parent = DEFAULT_HOST

Overlay:Initialize({
    PlayerGui = Layers:GetParent(),
    DisplayOrder = Layers.OVERLAY,
    Layers = Layers,
    OverlayFrame = DEFAULT_OVERLAY,
    Debug = Debug
})

Notifications:Initialize({
    host = DEFAULT_HOST,
    Theme = Theme,
    Animator = Animator,
    UIHelpers = UIHelpers,
    RvrseUI = RvrseUI,
    Icons = Icons
})

Hotkeys:Initialize({
    UIS = UIS,
    Debug = Debug
})

WindowManager:Initialize()

KeySystem:Initialize({
    Theme = Theme,
    Animator = Animator,
    UIHelpers = UIHelpers,
    Debug = Debug,
    Obfuscation = Obfuscation,
    -- The key window names the build it belongs to, so a player can read it
    -- back when something is wrong.
    Version = Version,
    -- ...and draws the SAME Discord mark the main window draws. Without this
    -- the key window had no icon set to reach and fell back to a bare dot,
    -- while the main window showed a real mark two windows apart.
    Icons = Icons
})

Particles:Initialize({
    Theme = Theme,
    RunService = RS
})
]]

local API_SECTION = [[

-- ============================================
-- MAIN RVRSEUI TABLE & PUBLIC API
-- ============================================

RvrseUI.Version = Version
RvrseUI.NotificationsEnabled = true
RvrseUI.Flags = {}
RvrseUI.Store = State
RvrseUI.UI = Hotkeys

-- Internal state
RvrseUI._windows = {}
RvrseUI._lockListeners = {}
RvrseUI._themeListeners = {}
RvrseUI._savedTheme = nil
RvrseUI._lastWindowPosition = nil
RvrseUI._controllerChipPosition = nil

-- Configuration settings
RvrseUI.ConfigurationSaving = false
RvrseUI.ConfigurationFileName = nil
RvrseUI.ConfigurationFolderName = nil
RvrseUI.AutoSaveEnabled = true

local function isIconLike(value)
    if typeof(value) == "string" then
        if value:match("^lucide://") or value:match("^icon://") or value:match("^rbxassetid://") or value:match("^rbxasset://") then
            return true
        end

        local success, length = pcall(utf8.len, value)
        if success and length and length <= 2 then
            return true
        end
    elseif typeof(value) == "number" then
        return true
    end

    return false
end

function RvrseUI:CreateWindow(cfg)
    local deps = {
        Theme = Theme,
        Animator = Animator,
        State = State,
        Config = Config,
        UIHelpers = UIHelpers,
        Icons = Icons,
        TabBuilder = TabBuilder,
        SectionBuilder = SectionBuilder,
        WindowManager = WindowManager,
        Notifications = Notifications,
        Overlay = Overlay,
        Layers = Layers,
        KeySystem = KeySystem,
        Particles = Particles,
        Debug = Debug,
        Obfuscation = Obfuscation,
        Hotkeys = Hotkeys,
        Version = Version,
        Elements = Elements,
        OverlayLayer = DEFAULT_OVERLAY,
        UIS = UIS,
        GuiService = GuiService,
        RS = RS,
        RunService = RS,
        PlayerGui = PlayerGui,
        HttpService = HttpService
    }

    TabBuilder:Initialize(deps)
    SectionBuilder:Initialize(deps)
    WindowBuilder:Initialize(deps)

    if not DEFAULT_HOST or not DEFAULT_HOST.Parent then
        DEFAULT_HOST = Instance.new("ScreenGui")
        DEFAULT_HOST.Name = Obfuscation.getObfuscatedName("gui")
        DEFAULT_HOST.ResetOnSpawn = false
        DEFAULT_HOST.IgnoreGuiInset = true
        DEFAULT_HOST.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
        Layers:Mount(DEFAULT_HOST, Layers.HOST)

        DEFAULT_OVERLAY = Instance.new("Frame")
        DEFAULT_OVERLAY.Name = "RvrseUI_Overlay"
        DEFAULT_OVERLAY.BackgroundTransparency = 1
        DEFAULT_OVERLAY.BorderSizePixel = 0
        DEFAULT_OVERLAY.ClipsDescendants = false
        DEFAULT_OVERLAY.Visible = false
        DEFAULT_OVERLAY.ZIndex = 20000
        DEFAULT_OVERLAY.Size = UDim2.new(1, 0, 1, 0)
        DEFAULT_OVERLAY.Parent = DEFAULT_HOST

        Notifications:Initialize({
            host = DEFAULT_HOST,
            Theme = Theme,
            Animator = Animator,
            UIHelpers = UIHelpers,
            RvrseUI = RvrseUI,
            Icons = Icons
        })
    end

    return WindowBuilder:CreateWindow(self, cfg, DEFAULT_HOST)
end

function RvrseUI:Notify(options, message, duration, notifType)
    if not self.NotificationsEnabled then return end

    local payload

    if typeof(options) == "table" then
        if table.clone then
            payload = table.clone(options)
        else
            payload = {}
            for k, v in pairs(options) do
                payload[k] = v
            end
        end
    else
        payload = {}

        if isIconLike(options) then
            payload.Icon = options
        elseif typeof(options) == "string" then
            payload.Title = options
        elseif typeof(options) == "number" then
            payload.Duration = options
        end

        if typeof(message) == "table" then
            for k, v in pairs(message) do
                payload[k] = v
            end
        elseif typeof(message) == "string" then
            if payload.Icon and not payload.Title then
                payload.Title = message
            elseif payload.Title then
                payload.Message = message
            else
                payload.Title = message
            end
        elseif typeof(message) == "number" then
            payload.Duration = message
        end

        if typeof(duration) == "number" then
            payload.Duration = duration
        elseif typeof(duration) == "string" then
            payload.Type = duration
        end

        if typeof(notifType) == "string" then
            payload.Type = notifType
        elseif typeof(notifType) == "number" then
            payload.Duration = notifType
        end

        if not payload.Title then
            payload.Title = payload.Message or "Notification"
            if payload.Message == payload.Title then
                payload.Message = nil
            end
        end
    end

    payload.Type = payload.Type or "info"

    return Notifications:Notify(payload)
end

function RvrseUI:Destroy()
    -- Close every window: each fires its OnClose callbacks and releases what it
    -- started; the last one also removes the shared host, overlay, hotkeys and
    -- particle loop. With no window open, remove those shared pieces now.
    local open = {}
    for _, window in ipairs(self._windows) do
        table.insert(open, window)
    end
    for _, window in ipairs(open) do
        if type(window) == "table" and type(window.Destroy) == "function" then
            window:Destroy("rvrseui-destroy")
        end
    end
    if #open == 0 then
        WindowBuilder:TeardownShared({
            RvrseUI = self,
            Host = DEFAULT_HOST,
            Overlay = Overlay,
            Layers = Layers,
            Hotkeys = Hotkeys,
            Particles = Particles
        })
    end
    Debug:Print("All interfaces destroyed")
end

function RvrseUI:ToggleVisibility()
    self.UI:ToggleAllWindows()
end

function RvrseUI:SaveConfiguration()
    return Config:SaveConfiguration(self)
end

function RvrseUI:LoadConfiguration()
    return Config:LoadConfiguration(self)
end

function RvrseUI:SaveConfigAs(profileName)
    return Config:SaveConfigAs(profileName, self)
end

function RvrseUI:LoadConfigByName(profileName)
    return Config:LoadConfigByName(profileName, self)
end

function RvrseUI:_autoSave()
    if self.ConfigurationSaving and Config.AutoSaveEnabled and self.AutoSaveEnabled then
        task.defer(function() self:SaveConfiguration() end)
    end
end

function RvrseUI:GetLastConfig()
    return Config:GetLastConfig()
end

function RvrseUI:SetConfigProfile(profileName)
    return Config:SetConfigProfile(self, profileName)
end

function RvrseUI:ListProfiles()
    return Config:ListProfiles()
end

function RvrseUI:DeleteProfile(profileName)
    return Config:DeleteProfile(profileName)
end

function RvrseUI:SetAutoSaveEnabled(enabled)
    local state = Config:SetAutoSave(enabled)
    self.AutoSaveEnabled = state
    return state
end

function RvrseUI:IsAutoSaveEnabled()
    return self.AutoSaveEnabled
end

function RvrseUI:GetVersionInfo()
    return {
        Full = Version.Full,
        Major = Version.Major,
        Minor = Version.Minor,
        Patch = Version.Patch,
        Build = Version.Build,
        Hash = Version.Hash,
        Channel = Version.Channel
    }
end

function RvrseUI:GetVersionString()
    return Version.Full
end

function RvrseUI:SetTheme(themeName)
    Theme:Switch(themeName)
    if self.ConfigurationSaving then self:_autoSave() end
end

function RvrseUI:GetTheme()
    return Theme.Current
end

function RvrseUI:EnableDebug(enabled)
    if Debug then
        if Debug.SetEnabled then
            Debug:SetEnabled(enabled)
        else
            local flag = enabled and true or false
            Debug.Enabled = flag
            Debug.enabled = flag
        end
    end
end

function RvrseUI:IsDebugEnabled()
    if Debug then
        if Debug.IsEnabled then
            return Debug:IsEnabled()
        end
        return not not (Debug.Enabled or Debug.enabled)
    end
    return false
end

function RvrseUI:GetWindows()
    return self._windows
end

function RvrseUI:MinimizeAll()
    for _, window in ipairs(self._windows) do
        if window.Minimize then window:Minimize() end
    end
end

function RvrseUI:RestoreAll()
    for _, window in ipairs(self._windows) do
        if window.Restore then window:Restore() end
    end
end

Notifications:SetContext(RvrseUI)
]]

-- Binary mode: on Windows, text mode writes every line ending as CRLF, and
-- the build has to come out byte for byte the same as tools/build.js.
local function readFile(path)
    local file = io.open(path, "rb")
    if not file then
        error("Failed to read module: " .. path)
    end
    local contents = file:read("*all")
    file:close()
    return contents
end

local function writeFile(path, contents)
    local file = io.open(path, "wb")
    if not file then
        error("Failed to write file: " .. path)
    end
    file:write(contents)
    file:close()
end

-- Rewrite s line by line (each line without its "\n"; a CRLF line keeps its "\r").
-- fn returns the new line, or false to drop the line and its newline.
-- This is how tools/build.js's /^.../gm regexes behave; keep the two in sync.
local function mapLines(s, fn)
    local out = {}
    local pos = 1
    while pos <= #s do
        local nl = s:find("\n", pos, true)
        local line = nl and s:sub(pos, nl - 1) or s:sub(pos)
        local replaced = fn(line)
        if replaced ~= false then
            table.insert(out, replaced)
            if nl then
                table.insert(out, "\n")
            end
        end
        pos = nl and nl + 1 or #s + 1
    end
    return table.concat(out)
end

local function sanitizeModule(modulePath, contents)
    -- Remove the leading header comment line
    contents = contents:gsub("^%-%-[^\n]*\n", "", 1)

    -- Module tables become shared globals: local Module = {} -> Module = {}
    contents = mapLines(contents, function(line)
        return (line:gsub("^local (%u[%w_]*) = {}", "%1 = {}"))
    end)

    -- Remove conflicting local RvrseUI declarations (build.js's `.*\n` never
    -- matches a CRLF line, so neither does this)
    contents = mapLines(contents, function(line)
        if line:match("^local RvrseUI") and not line:find("\r", 1, true) then
            return "-- [Removed conflicting local RvrseUI]"
        end
        return line
    end)

    -- Remove the trailing `return Module`
    contents = contents:gsub("\nreturn %u[%w_]*%s*$", "\n")

    if modulePath:match("lucide%-icons%-data%.lua$") then
        local sanitized = mapLines(contents, function(line)
            if line:match("^%-%-") then
                return false
            end
            return line
        end)
        sanitized = sanitized:gsub("^%s+", ""):gsub("^return%s*", "")
        return "\n-- ========================\n-- lucide-icons-data Module\n-- ========================\n\n_G.RvrseUI_LucideIconsData = " .. sanitized .. "\n"
    end

    local moduleName = modulePath:match("([^/]+)%.lua$")
    local marker = "\n-- ========================\n-- " .. moduleName .. " Module\n-- ========================\n\n"
    -- Every module runs inside its own do...end block so its private top-level
    -- locals stay private (see the matching comment in tools/build.js).
    return marker .. "do\n" .. contents:gsub("%s+$", "") .. "\nend\n"
end

local function build()
    local buffer = {HEADER, SERVICES}

    for _, modulePath in ipairs(Modules) do
        print("Packing " .. modulePath)
        local contents = readFile(modulePath)
        table.insert(buffer, sanitizeModule(modulePath, contents))
    end

    table.insert(buffer, INIT_SECTION)
    table.insert(buffer, API_SECTION)
    table.insert(buffer, "\nreturn RvrseUI\n")

    local output = table.concat(buffer, "\n")
    writeFile("RvrseUI.lua", output)
    print("✅ Packed modules into RvrseUI.lua")
end

build()
