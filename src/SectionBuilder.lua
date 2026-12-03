-- =========================
-- RvrseUI SectionBuilder Module
-- =========================
-- Section builder that creates SectionAPI with element factory methods
-- Extracted from RvrseUI.lua (lines 2664-2803)
-- Part of RvrseUI v2.13.0 Modular Architecture

local SectionBuilder = {}

-- Creates a Section with all element creation methods
-- Dependencies required:
--   - Theme: Theme module
--   - UIHelpers: {corner, stroke, padding}
--   - Elements: {Button, Toggle, Dropdown, Keybind, Slider, Label, Paragraph, Divider, TextBox, ColorPicker}
--   - Animator: Animation module
--   - RvrseUI: Main RvrseUI instance (for _lockListeners, Flags, Store, _autoSave)
function SectionBuilder.CreateSection(sectionTitle, page, dependencies)
	local Theme = dependencies.Theme
	local helpers = dependencies.UIHelpers or {}
	local corner = helpers.corner or function(inst, radius)
		local c = Instance.new("UICorner")
		-- Accepts number, UDim, or "pill"/"full" sentinel for capsule radii
		if typeof(radius) == "UDim" then
			c.CornerRadius = radius
		elseif radius == "pill" or radius == "full" then
			c.CornerRadius = UDim.new(1, 0)
		else
			c.CornerRadius = UDim.new(0, radius or 12)
		end
		c.Parent = inst
		return c
	end
	local stroke = helpers.stroke or function(inst, color, thickness)
		local s = Instance.new("UIStroke")
		s.Color = color or Color3.fromRGB(45, 45, 55)
		s.Thickness = thickness or 1
		s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		s.LineJoinMode = Enum.LineJoinMode.Round
		s.Parent = inst
		return s
	end
	local padding = helpers.padding or function(inst, inset)
		local pad = Instance.new("UIPadding")
		local offset = UDim.new(0, inset or 12)
		pad.PaddingTop = offset
		pad.PaddingBottom = offset
		pad.PaddingLeft = offset
		pad.PaddingRight = offset
		pad.Parent = inst
		return pad
	end
	local gradient = helpers.gradient or function() end
	local shadow = helpers.shadow or function() end
	local Elements = dependencies.Elements
	local RvrseUI = dependencies.RvrseUI
	local overlayLayer = dependencies.OverlayLayer
	local overlayService = dependencies.Overlay
	local registerSearchableElement = dependencies.registerSearchableElement
	local Lifecycle = dependencies.Lifecycle -- the owning window's cleanup tracker (v4.5.0)

	-- Elements hand their global listeners / overlay panels to the window so
	-- closing the window releases them (no-ops if built outside a window).
	local function track(item)
		if Lifecycle then
			return Lifecycle:Track(item)
		end
		return item
	end
	local function addLockListener(fn)
		if Lifecycle then
			return Lifecycle:AddListener(RvrseUI._lockListeners, fn)
		end
		table.insert(RvrseUI._lockListeners, fn)
		return fn
	end

	local pal3 = Theme:Get()
	local isLightTheme = Theme and Theme.Current == "Light"

	-- Section header
	local sectionHeader = Instance.new("Frame")
	sectionHeader.BackgroundTransparency = 1
	sectionHeader.Size = UDim2.new(1, 0, 0, 28)
	sectionHeader.Parent = page

	local sectionLabel = Instance.new("TextLabel")
	sectionLabel.BackgroundTransparency = 1
	sectionLabel.Size = UDim2.new(1, 0, 1, 0)
	sectionLabel.Font = Enum.Font.GothamBold
	sectionLabel.TextSize = 14
	sectionLabel.TextColor3 = pal3.TextMuted
	sectionLabel.TextXAlignment = Enum.TextXAlignment.Left
	sectionLabel.Text = sectionTitle or "Section"
	sectionLabel.Parent = sectionHeader

	-- Section container
	local container = Instance.new("Frame")
	container.BackgroundTransparency = 1
	container.Size = UDim2.new(1, 0, 0, 0)
	container.AutomaticSize = Enum.AutomaticSize.Y
	container.Parent = page

	local containerLayout = Instance.new("UIListLayout")
	containerLayout.Padding = UDim.new(0, 8)
	containerLayout.SortOrder = Enum.SortOrder.LayoutOrder
	containerLayout.Parent = container

	-- Card factory function (creates base card for elements)
	local function card(height)
		local c = Instance.new("Frame")
		c.BackgroundColor3 = pal3.Elevated
		c.BackgroundTransparency = isLightTheme and 0 or 0.3
		c.BorderSizePixel = 0
		c.Size = UDim2.new(1, 0, 0, height)
		c.Parent = container
		corner(c, 10)
		stroke(c, pal3.Border, 1)
		padding(c, 12)
		return c
	end

	-- ✅ v4.5.2 (phones): a control with a widget on its right (a list button, a
	-- text box, a key) must never cover its own label. The widget keeps its
	-- width while the label still has MIN_LABEL px; on a narrower card it gives
	-- way, down to half the card, and the label gets the rest (cut with "..."
	-- when even that is too short). `gap` = the room between the label's end and
	-- the card's right edge that is not the widget. Wide cards look as before.
	local MIN_LABEL = 110
	local function fitRow(c, label, widget, gap)
		local full = widget.Size.X.Offset
		local function fit()
			local inner = c.AbsoluteSize.X - 24 -- the card's padding: 12 each side
			if inner <= 0 then
				return
			end
			local width = math.min(full, math.max(math.floor(inner * 0.5), inner - MIN_LABEL - gap))
			widget.Size = UDim2.new(0, width, widget.Size.Y.Scale, widget.Size.Y.Offset)
			label.Size = UDim2.new(1, -(width + gap), label.Size.Y.Scale, label.Size.Y.Offset)
		end
		c:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
		fit()
	end

	-- ✅ v4.10.3 (tablets): a TAP is a press and release on the same card with the
	-- finger still and the page not moving. Toggles flipped on the first touch of
	-- a card, so starting a scroll on one -- or touching the page to stop it
	-- gliding -- switched it ("it turns on without even touching it").
	-- TAP_SLOP is how far a finger wobbles on a real tap.
	local TAP_SLOP = 10
	local lastScroll = -math.huge
	page:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
		lastScroll = os.clock()
	end)
	local function onTap(target, fn)
		local pressType, pressPos, pressAt
		target.InputBegan:Connect(function(io)
			local t = io.UserInputType
			if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
				pressType, pressPos, pressAt = t, io.Position, os.clock()
			end
		end)
		target.InputEnded:Connect(function(io)
			if io.UserInputType ~= pressType then
				return
			end
			pressType = nil
			-- the page moved during the press, or was still gliding 0.1 s before it
			if (io.Position - pressPos).Magnitude <= TAP_SLOP and lastScroll < pressAt - 0.1 then
				fn()
			end
		end)
	end

	-- ✅ v4.5.2: a card that holds wrapped text is as tall as its text really is
	-- (it used to guess 50 characters a line, which cut the text on a phone).
	-- ✅ v4.10.1: the height is MEASURED (TextService), never read back from the
	-- label. A wrapped label's TextBounds counts only the lines that fit in it:
	-- in Studio, 2026-11-06, a 4-line status in a 1-line label read 13 px tall
	-- with TextFits false. A card sized from that could shrink but never grow
	-- again, so a paragraph Set to a longer text stayed cut after its first line
	-- ("Collected 529 (484 Wheat, 35 Corn, 6 Carrot, 4"). GetTextSize measures
	-- the whole text at the label's width, whatever the label's height is now.
	-- And again once the label's FONT has loaded: a card made with the window is
	-- measured before Gotham arrives, with a fallback's narrower metrics (the
	-- same text read 338 px wide, then 388), and nothing fires when the real
	-- font lands. GetTextBoundsAsync waits for the font; `token` keeps a late
	-- answer from overwriting a newer text's.
	local TextService = game:GetService("TextService")
	local function fitHeight(c, label, minHeight)
		local token = 0
		local function apply(height)
			c.Size = UDim2.new(1, 0, 0, math.max(minHeight, math.ceil(height) + 24))
		end
		local function fit()
			token += 1
			local mine = token
			local width = label.AbsoluteSize.X
			if width <= 0 then
				apply(label.TextBounds.Y)
				return
			end
			local ok, size = pcall(TextService.GetTextSize, TextService, label.Text, label.TextSize, label.Font,
				Vector2.new(width, math.huge))
			apply(ok and size and size.Y or label.TextBounds.Y)
			task.spawn(function()
				pcall(function()
					local params = Instance.new("GetTextBoundsParams")
					params.Text = label.Text
					params.Font = label.FontFace
					params.Size = label.TextSize
					params.Width = width
					local bounds = TextService:GetTextBoundsAsync(params)
					if bounds and mine == token and c.Parent then
						apply(bounds.Y)
					end
				end)
			end)
		end
		label:GetPropertyChangedSignal("Text"):Connect(fit)
		label:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
		label:GetPropertyChangedSignal("TextBounds"):Connect(fit)
		fit()
	end

	local SectionAPI = {}

	-- Prepare element dependencies
	local function getElementDeps()
		return {
			card = card,
			container = container,
			fitRow = fitRow,
			onTap = onTap,
			fitHeight = fitHeight,
			corner = corner,
			stroke = stroke,
			padding = padding,
			pal3 = pal3,
			Theme = Theme,
			Animator = dependencies.Animator,
			RvrseUI = RvrseUI,
			UIS = dependencies.UIS,
			Icons = dependencies.Icons,
			gradient = gradient,
			shadow = shadow,
			OverlayLayer = overlayLayer,
			Overlay = overlayService,
			registerSearchableElement = registerSearchableElement,
			sectionTitle = sectionTitle,
			tabTitle = dependencies.tabTitle,
			Lifecycle = Lifecycle,
			track = track,
			addLockListener = addLockListener
		}
	end

	-- Element factory methods (delegate to Element modules)
	function SectionAPI:CreateButton(o)
		return Elements.Button.Create(o, getElementDeps())
	end

	function SectionAPI:CreateToggle(o)
		return Elements.Toggle.Create(o, getElementDeps())
	end

		function SectionAPI:CreateDropdown(o)
			o = o or {}
			-- Always use modern multi-select overlay dropdown (unified system as of v4.1.0)
			return Elements.Dropdown.Create(o, getElementDeps())
		end

	function SectionAPI:CreateKeybind(o)
		return Elements.Keybind.Create(o, getElementDeps())
	end

	function SectionAPI:CreateSlider(o)
		return Elements.Slider.Create(o, getElementDeps())
	end

	function SectionAPI:CreateLabel(o)
		return Elements.Label.Create(o, getElementDeps())
	end

	function SectionAPI:CreateParagraph(o)
		return Elements.Paragraph.Create(o, getElementDeps())
	end

	function SectionAPI:CreateDivider(o)
		return Elements.Divider.Create(o, getElementDeps())
	end

	function SectionAPI:CreateTextBox(o)
		return Elements.TextBox.Create(o, getElementDeps())
	end

	function SectionAPI:CreateColorPicker(o)
		return Elements.ColorPicker.Create(o, getElementDeps())
	end

	function SectionAPI:CreateFilterableList(o)
		return Elements.FilterableList.Create(o, getElementDeps())
	end

	-- Section utility methods
	function SectionAPI:Update(newTitle)
		sectionLabel.Text = newTitle or sectionTitle
	end

	function SectionAPI:SetVisible(visible)
		sectionHeader.Visible = visible
		container.Visible = visible
	end

	return SectionAPI
end

-- Initialize method (called by init.lua)
function SectionBuilder:Initialize(deps)
	-- SectionBuilder is ready to use
	-- Dependencies are passed when CreateSection is called
	-- No initialization state needed
end

return SectionBuilder
