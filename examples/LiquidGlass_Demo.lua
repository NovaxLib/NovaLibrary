--[[
	LiquidGlass — LocalScript تجريبي (حطه في StarterPlayerScripts)
	نافذة زجاج Liquid Glass بانكسار حقيقي بـ EditableImage + Raycast.

	الفكرة: الـ raycast غالي والبكسلات رخيصة، فالاتنين منفصلين:
	  1) Grid صغير (~2000 خلية) بنعمله raycast من الكاميرا = ألوان العالم ورا النافذة.
	  2) Lens lookup بيتبني مرة واحدة (bake) فيه الانكسار والإضاءة لكل بكسل.
	  3) كل فريم: (من غير frost) نبني الصورة من الـ lookup -> نكتبها في الـ buffer.
]]

-- ════════════════════════════════════════════════════════════════
-- الإعدادات (عدّل من هنا بسرعة، أو من لوحة الـ sliders جوه اللعبة)
-- ════════════════════════════════════════════════════════════════
local CFG = {
	-- شكل النافذة
	WIN_W  = 300,   -- العرض بالبكسل
	WIN_H  = 190,   -- الطول بالبكسل
	CORNER = 38,    -- نصف قطر الأركان

	-- العدسة (بتتبني مرة وبتتعاد بس لما تغيرها)
	REFRACTION  = 1.1,   -- قوة الانكسار (1.1 = 110%)
	LENS_DEPTH  = 1.0,   -- عمق/سمك العدسة (1.0 = 100%)
	ZOOM        = 0.96,  -- تكبير خفيف جوه العدسة
	RIPPLE      = 2.2,   -- تموّج سائل ناعم (0 = بدون)
	COLOR_SPLIT = 0.06,  -- فصل الألوان (chromatic aberration) عند الحرف فقط
	RIM_LIGHT   = 1.0,   -- شدة لمعة الحرف (fresnel + glare)

	-- بلور ثلجي اختياري (0 = زجاج شفاف بالكامل)
	FROST = 0,

	-- الظلال
	SHADOW = 1.0,        -- شدة الظل (1.0 = عادي، 0 = بدون)

	-- الأداء
	IMG_SCALE  = 3,      -- دقة الصورة: كل بكسل صورة = IMG_SCALE x IMG_SCALE بكسل شاشة (4 خفيف / 3 متوازن / 2 عالي / 1 كامل). Roblox بيكبّرها بنعومة
	CELL_PX    = 3,      -- حجم خلية الـ Grid بالبكسل (6 خفيف / 4 / 3 متوازن / 2 أدق). كل ما قلّ كان الانكسار أنعم وأقل مكعبات
	LIVE_MS    = 4,      -- ميزانية raycast لما الكاميرا ثابتة (ms للفريم)
	MOVING_MS  = 3,      -- ميزانية raycast وقت الحركة (ms للفريم)
	REPAINT_MS = 8,      -- ميزانية burst بعد ما الحركة تقف
	WRITE_MODE = "Always", -- "Always" = كتابة كل فريم | "Smart" = يهدّى المشهد الثابت
	DRIVER     = "RenderStepped", -- أو "Heartbeat"
}

local SCALE_STEPS = { 4, 3, 2, 1 }
local CELL_STEPS = { 6, 4, 3, 2 }

-- ════════════════════════════════════════════════════════════════
-- Services
-- ════════════════════════════════════════════════════════════════
local Players          = game:GetService("Players")
local RunService       = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local AssetService     = game:GetService("AssetService")
local Lighting         = game:GetService("Lighting")
local Workspace        = game:GetService("Workspace")

local player = Players.LocalPlayer
local cam = Workspace.CurrentCamera

local floor, clamp, sqrt, abs, max, min, exp =
	math.floor, math.clamp, math.sqrt, math.abs, math.max, math.min, math.exp

local W, H = CFG.WIN_W, CFG.WIN_H

-- ════════════════════════════════════════════════════════════════
-- بناء الـ GUI
-- ════════════════════════════════════════════════════════════════
do
	local old = player:WaitForChild("PlayerGui"):FindFirstChild("LiquidGlassDemo")
	if old then old:Destroy() end -- لو شغلت السكريبت تاني، امسح النسخة القديمة عشان متتكررش فوق بعض
end
local gui = Instance.new("ScreenGui")
gui.Name = "LiquidGlassDemo"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true -- مهم: عشان إحداثيات الشاشة تطابق ViewportPointToRay
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = player:WaitForChild("PlayerGui")

-- Root: الحاوية اللي بتتسحب (فيها الظلال + النافذة)
local root = Instance.new("Frame")
root.Name = "Root"
root.BackgroundTransparency = 1
root.Size = UDim2.fromOffset(W, H)
root.Parent = gui

-- ─── ظلال متعددة الطبقات (قريبة غامقة + بعيدة منتشرة) ───
-- كل طبقة Frame بأركان دايرية، وبنكدّسها بحجم متزايد وشفافية عالية = شكل blur ناعم
local shadowFrames = {}

local function makeShadowGroup(layers, startExpand, stepExpand, totalAlpha)
	local group = Instance.new("Frame")
	group.BackgroundTransparency = 1
	group.AnchorPoint = Vector2.new(0.5, 0.5)
	group.Position = UDim2.fromOffset(W / 2, H / 2)
	group.Size = UDim2.fromOffset(W, H)
	group.ZIndex = 1
	group.Parent = root
	for i = 1, layers do
		local e = startExpand + (i - 1) * stepExpand
		local f = Instance.new("Frame")
		f.AnchorPoint = Vector2.new(0.5, 0.5)
		f.Position = UDim2.fromScale(0.5, 0.5)
		f.Size = UDim2.new(1, e * 2, 1, e * 2)
		f.BackgroundColor3 = Color3.new(0, 0, 0)
		f.BorderSizePixel = 0
		f.ZIndex = 1
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, CFG.CORNER + e)
		c.Parent = f
		f.Parent = group
		table.insert(shadowFrames, { frame = f, alpha = totalAlpha / layers })
	end
	return group
end

local nearShadow = makeShadowGroup(4, -3, 3, 0.34) -- طبقة قريبة غامقة
local farShadow  = makeShadowGroup(7, 4, 8, 0.24)  -- طبقة بعيدة منتشرة

local function updateShadowColors()
	for _, s in ipairs(shadowFrames) do
		s.frame.BackgroundTransparency = 1 - clamp(s.alpha * CFG.SHADOW, 0, 0.95)
	end
end
updateShadowColors()

-- ─── النافذة نفسها ───
local window = Instance.new("Frame")
window.Name = "Window"
window.Size = UDim2.fromOffset(W, H)
window.BackgroundTransparency = 1
window.BorderSizePixel = 0
window.Active = true -- بتمسك اللمس عشان السحب
window.ZIndex = 2
window.Parent = root
do
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, CFG.CORNER)
	c.Parent = window
end

-- الـ ImageLabel اللي بيعرض الـ EditableImage (ZIndex = -1, Active = false)
local label = Instance.new("ImageLabel")
label.Name = "GlassImage"
label.BackgroundTransparency = 1
label.Size = UDim2.fromScale(1, 1)
label.ZIndex = -1
label.Active = false
label.ScaleType = Enum.ScaleType.Stretch
label.Parent = window
do
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, CFG.CORNER)
	c.Parent = label
end

-- ─── إضاءة الحواف: خط أبيض رفيع متدرج + لمعة الركن العلوي الشمال ───
local rim = Instance.new("Frame")
rim.Name = "Rim"
rim.BackgroundTransparency = 1
rim.Size = UDim2.fromScale(1, 1)
rim.ZIndex = 3
rim.Active = false
rim.Parent = window
do
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, CFG.CORNER)
	c.Parent = rim
	local st = Instance.new("UIStroke")
	st.Color = Color3.new(1, 1, 1)
	st.Thickness = 1.5
	st.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	st.Parent = rim
	local g = Instance.new("UIGradient") -- بيتطبق على الـ stroke
	g.Rotation = 45
	g.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.08),
		NumberSequenceKeypoint.new(0.35, 0.7),
		NumberSequenceKeypoint.new(0.7, 0.88),
		NumberSequenceKeypoint.new(1, 0.4),
	})
	g.Parent = st

	-- لمعة ناعمة في الركن العلوي الشمال
	local glare = Instance.new("Frame")
	glare.BackgroundColor3 = Color3.new(1, 1, 1)
	glare.BorderSizePixel = 0
	glare.Size = UDim2.fromScale(0.6, 0.6)
	glare.Active = false
	glare.ZIndex = 3
	local gc = Instance.new("UICorner")
	gc.CornerRadius = UDim.new(0, CFG.CORNER)
	gc.Parent = glare
	local gg = Instance.new("UIGradient")
	gg.Rotation = 45
	gg.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.72),
		NumberSequenceKeypoint.new(1, 1),
	})
	gg.Parent = glare
	glare.Parent = rim
end

-- ─── عناصر تجريبية فوق الزجاج: عنوان + زرارين ───
local title = Instance.new("TextLabel")
title.BackgroundTransparency = 1
title.Position = UDim2.fromOffset(22, 16)
title.Size = UDim2.new(1, -44, 0, 28)
title.Font = Enum.Font.GothamBold
title.TextSize = 22
title.TextColor3 = Color3.new(1, 1, 1)
title.TextXAlignment = Enum.TextXAlignment.Left
title.Text = "Liquid Glass"
title.ZIndex = 4
title.Parent = window

local info = Instance.new("TextLabel")
info.BackgroundTransparency = 1
info.Position = UDim2.fromOffset(22, 46)
info.Size = UDim2.new(1, -44, 0, 20)
info.Font = Enum.Font.Gotham
info.TextSize = 14
info.TextColor3 = Color3.fromRGB(240, 246, 255)
info.TextXAlignment = Enum.TextXAlignment.Left
info.Text = "اسحبني بإيدك"
info.ZIndex = 4
info.Parent = window

local function makeButton(text, x)
	local b = Instance.new("TextButton")
	b.AutoButtonColor = false
	b.Position = UDim2.new(0, x, 1, -66)
	b.Size = UDim2.fromOffset(120, 44)
	b.BackgroundColor3 = Color3.new(1, 1, 1)
	b.BackgroundTransparency = 0.78
	b.Font = Enum.Font.GothamMedium
	b.TextSize = 16
	b.TextColor3 = Color3.new(1, 1, 1)
	b.Text = text
	b.ZIndex = 5
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(1, 0)
	c.Parent = b
	local s = Instance.new("UIStroke")
	s.Color = Color3.new(1, 1, 1)
	s.Transparency = 0.55
	s.Thickness = 1
	s.Parent = b
	b.Parent = window
	return b
end

local btnA = makeButton("Count: 0", 22)
local btnB = makeButton("Toggle", W - 142)
local count, toggled = 0, false
btnA.Activated:Connect(function()
	count += 1
	btnA.Text = "Count: " .. count
end)
btnB.Activated:Connect(function()
	toggled = not toggled
	btnB.BackgroundTransparency = toggled and 0.45 or 0.78
	btnB.Text = toggled and "ON" or "Toggle"
end)

-- ════════════════════════════════════════════════════════════════
-- حالة الـ Engine
-- ════════════════════════════════════════════════════════════════
local realGlass = true  -- لو false بنشتغل بالشكل البديل (simulated)

-- أبعاد الصورة
local S, ow, oh = 4, 1, 1
local img, buf

-- الـ Grid
local cellPx = 4
local GX, GY, NC = 1, 1, 1
local cellW, cellH = 1, 1
local gr, gg, gb = {}, {}, {}   -- ألوان العالم الخام
local ar, ag, ab = {}, {}, {}   -- array ثانوي للـ shift
local tr, tg, tb = {}, {}, {}   -- مؤقت للـ blur
local fr, fg, fb = {}, {}, {}   -- بعد الـ frost

-- الـ Lens lookup (بيتبني في bake)
local idxP, wP, idxR, wR, idxB, wB, adA, caF = {}, {}, {}, {}, {}, {}, {}, {}

-- طوابير أخذ العينات
local stale, staleFlag = {}, {}
local hot, hotFlag, hotCount, hotMax = {}, {}, 0, 1
local order, cursor = {}, 1

-- تتبع الحركة
local lastCF, lastDir, lastWX, lastWY
local accX, accY = 0, 0
local movingLeft, curSpatial, repaintLeft = 0, false, 0

-- حالة عامة
local winX, winY = 0, 0
local rebakeRequested, lastBake = false, 0
local forceWrite, dirty, idleFrames, flip = true, false, 0, false
local costEMA, slowCount = 0, 0
local mode = "repaint"
local sunDir, ambient = Vector3.new(0, 1, 0), Color3.new(0.5, 0.5, 0.5)

-- إحصائيات (للـ status)
local stats = { steps = 0, writes = 0, rays = 0, moving = 0, t = os.clock(), text = "" }

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.FilterDescendantsInstances = {}

-- ════════════════════════════════════════════════════════════════
-- أدوات
-- ════════════════════════════════════════════════════════════════
local function smooth(t)
	return t * t * (3 - 2 * t)
end

local function gcd(a, b)
	while b ~= 0 do
		a, b = b, a % b
	end
	return a
end

-- الشكل البديل لو الـ EditableImage مش شغال أو الـ Governor قفل الزجاج
local function useFallback(reason)
	realGlass = false
	if reason then
		warn("[LiquidGlass] رجعنا للشكل البديل: " .. tostring(reason))
	end
	label.Visible = false
	window.BackgroundColor3 = Color3.fromRGB(210, 228, 255)
	window.BackgroundTransparency = 0.72
end

-- probe: نجرّب EditableImage صغير 4×4 جوه pcall قبل أي حاجة
local function probe()
	local ok = pcall(function()
		local e = AssetService:CreateEditableImage({ Size = Vector2.new(4, 4) })
		local b = buffer.create(4 * 4 * 4)
		for i = 0, 15 do
			buffer.writeu32(b, i * 4, 0xFF0000FF)
		end
		e:WritePixelsBuffer(Vector2.zero, Vector2.new(4, 4), b)
		e:Destroy()
	end)
	return ok
end

-- ════════════════════════════════════════════════════════════════
-- 1) أبعاد الصورة + الـ Grid
-- ════════════════════════════════════════════════════════════════
local function setupImageDims()
	-- S = حجم بكسل الصورة بالنسبة لبكسل الشاشة
	S = clamp(floor(CFG.IMG_SCALE), 1, 14)
	ow, oh = math.ceil(W / S), math.ceil(H / S)
end

local function createImage()
	if img then
		pcall(function() img:Destroy() end)
	end
	setupImageDims()
	buf = buffer.create(ow * oh * 4)
	img = AssetService:CreateEditableImage({ Size = Vector2.new(ow, oh) })
	label.ImageContent = Content.fromObject(img)
	label.ResampleMode = Enum.ResamplerMode.Default -- تكبير ناعم (bilinear) مش pixelated
end

local function buildOrder()
	-- الـ sweep: lattice خشن الأول (x,y زوجيين) وبعدين الباقي،
	-- وكل مجموعة بخطوة أولية نسبيًا مع عددها عشان تتوزع على الشاشة
	local coarse, fine = {}, {}
	for y = 0, GY - 1 do
		for x = 0, GX - 1 do
			local i = y * GX + x + 1
			if x % 2 == 0 and y % 2 == 0 then
				coarse[#coarse + 1] = i
			else
				fine[#fine + 1] = i
			end
		end
	end
	local function scatter(list)
		local n = #list
		local out = {}
		if n == 0 then return out end
		local s = max(1, floor(n * 0.618))
		while gcd(s, n) ~= 1 do s += 1 end
		for k = 0, n - 1 do
			out[#out + 1] = list[(k * s) % n + 1]
		end
		return out
	end
	order = {}
	for _, v in ipairs(scatter(coarse)) do order[#order + 1] = v end
	for _, v in ipairs(scatter(fine)) do order[#order + 1] = v end
	cursor = 1
end

local function setupGrid()
	cellPx = max(2, floor(CFG.CELL_PX))
	GX, GY = math.ceil(W / cellPx) + 1, math.ceil(H / cellPx) + 1
	NC = GX * GY
	cellW, cellH = W / (GX - 1), H / (GY - 1)
	hotMax = max(1, floor(NC / 3))
	stale, hot = {}, {}
	hotCount = 0
	for i = 1, NC do
		-- لون البداية: رمادي مزرق
		gr[i], gg[i], gb[i] = 128, 140, 166
		ar[i], ag[i], ab[i] = 128, 140, 166
		tr[i], tg[i], tb[i] = 0, 0, 0
		fr[i], fg[i], fb[i] = 128, 140, 166
		staleFlag[i], hotFlag[i] = false, false
	end
	buildOrder()
end

-- ════════════════════════════════════════════════════════════════
-- 2) أخذ عينات العالم (raycast)
-- ════════════════════════════════════════════════════════════════
local function sampleWorld(sx, sy)
	local ray = cam:ViewportPointToRay(sx, sy)
	local origin, dir = ray.Origin, ray.Direction
	local skips = 0
	while true do
		local hit = Workspace:Raycast(origin, dir * 900, rayParams)
		if not hit then
			-- سما: تدرج من الأفق للأعلى حسب dir.Y
			local a = clamp(dir.Y * 1.6, 0, 1)
			return 176 + (86 - 176) * a, 204 + (140 - 204) * a, 236 + (214 - 236) * a
		end
		local inst = hit.Instance
		local isTerrain = inst:IsA("Terrain")
		-- الأجزاء الشفافة (> 0.85) بنتخطاها ونكمل ray من بعدها (لحد 3 مرات)
		if not isTerrain and inst.Transparency > 0.85 and skips < 3 then
			skips += 1
			origin = hit.Position + dir * 0.05
		else
			local col
			if isTerrain then
				col = Workspace.Terrain:GetMaterialColor(hit.Material)
			else
				col = inst.Color
			end
			-- shade = 0.45 + 0.55 * max(0, normal·sun)  + 0.15 * Ambient
			local shade = 0.45 + 0.55 * max(0, hit.Normal:Dot(sunDir))
			local r = col.R * 255 * shade + ambient.R * 38.25
			local g = col.G * 255 * shade + ambient.G * 38.25
			local b = col.B * 255 * shade + ambient.B * 38.25
			return min(r, 255), min(g, 255), min(b, 255)
		end
	end
end

-- عينة خلية واحدة، وبترجع d = متوسط الفرق المطلق (قبل الخلط)
local function sampleCell(i, k)
	local gx = (i - 1) % GX
	local gy = (i - 1) // GX
	local r, g, b = sampleWorld(winX + gx * cellW, winY + gy * cellH)
	local or_, og, ob = gr[i], gg[i], gb[i]
	local d = (abs(r - or_) + abs(g - og) + abs(b - ob)) / 3
	-- الخلط: new = old + (sample - old) * k
	gr[i] = or_ + (r - or_) * k
	gg[i] = og + (g - og) * k
	gb[i] = ob + (b - ob) * k
	return d
end

local NB = { {0,0},{1,0},{-1,0},{0,1},{0,-1},{2,0},{-2,0},{0,2},{0,-2} }
local function markHot(i)
	-- الخلية المتغيرة + جيرانها على مسافة 1 و2 (يمين/شمال/فوق/تحت)
	local gx, gy = (i - 1) % GX, (i - 1) // GX
	for n = 1, 9 do
		local x, y = gx + NB[n][1], gy + NB[n][2]
		if x >= 0 and y >= 0 and x < GX and y < GY then
			local j = y * GX + x + 1
			if not hotFlag[j] and hotCount < hotMax then
				hotFlag[j] = true
				hotCount += 1
				hot[#hot + 1] = j
			end
		end
	end
end

-- بيشتغل لحد ما الميزانية تخلص. الأولوية: stale ثم hot ثم sweep
local function pump(budgetMs, k)
	local t0 = os.clock()
	local limit = budgetMs / 1000
	local rays, dSum, changed = 0, 0, false
	repeat
		local i, isStale
		local ns = #stale
		if ns > 0 then
			i = stale[ns]; stale[ns] = nil
			staleFlag[i] = false
			isStale = true
		elseif #hot > 0 then
			local nh = #hot
			i = hot[nh]; hot[nh] = nil
			hotFlag[i] = false
			hotCount -= 1
		else
			i = order[cursor]
			cursor = cursor % NC + 1
		end
		local d = sampleCell(i, isStale and 1 or k)
		rays += 1
		dSum += d
		if d > 2 then changed = true end
		if d > 8 and not isStale then
			markHot(i) -- جسم متحرك: كثّف الـ rays حواليه
		end
	until os.clock() - t0 >= limit
	return rays, dSum / rays, changed
end

local function shiftGrid(nx, ny)
	-- الصورة بتتزاحف بعدد خلايا صحيح من غير rays. الخلايا الداخلة من برة = stale
	for y = 0, GY - 1 do
		local sy = y - ny
		for x = 0, GX - 1 do
			local sx = x - nx
			local j = y * GX + x + 1
			local inside = sx >= 0 and sx < GX and sy >= 0 and sy < GY
			local s
			if inside then
				s = sy * GX + sx + 1
			else
				s = clamp(sy, 0, GY - 1) * GX + clamp(sx, 0, GX - 1) + 1
				if not staleFlag[j] then
					staleFlag[j] = true
					stale[#stale + 1] = j
				end
			end
			ar[j], ag[j], ab[j] = gr[s], gg[s], gb[s]
		end
	end
	gr, ar = ar, gr
	gg, ag = ag, gg
	gb, ab = ab, gb
end

-- ════════════════════════════════════════════════════════════════
-- 3) الـ Lens bake (الانكسار + إضاءة الحرف) — مرة واحدة
-- ════════════════════════════════════════════════════════════════
local function putLookup(qx, qy, idxArr, wArr, i)
	local fx = clamp(qx / W * (GX - 1), 0, GX - 1.001)
	local fy = clamp(qy / H * (GY - 1), 0, GY - 1.001)
	local x0, y0 = floor(fx), floor(fy)
	local ux, uy = fx - x0, fy - y0 -- bilinear خطي: من غير plateaus بتعمل شكل مكعبات
	idxArr[i] = y0 * GX + x0 + 1
	local b = i * 4
	wArr[b - 3] = (1 - ux) * (1 - uy)
	wArr[b - 2] = ux * (1 - uy)
	wArr[b - 1] = (1 - ux) * uy
	wArr[b] = ux * uy
end

local function bake()
	local cx, cy = W / 2, H / 2
	local hx, hy = W / 2, H / 2
	local r = min(CFG.CORNER, hx, hy)
	local dk = 0.3 * CFG.LENS_DEPTH
	-- T = سمك العدسة
	local T = clamp(min(W, H) * dk, 8, 44 * dk / 0.3)
	local ref, zoom, rip = CFG.REFRACTION, CFG.ZOOM, CFG.RIPPLE
	local split, rimK = CFG.COLOR_SPLIT, CFG.RIM_LIGHT
	local LX, LY = -0.62, -0.78 -- اتجاه الإضاءة: من فوق شمال
	local pxW, pxH = W / ow, H / oh

	for yy = 0, oh - 1 do
		for xx = 0, ow - 1 do
			local i = yy * ow + xx + 1
			local px, py = (xx + 0.5) * pxW, (yy + 0.5) * pxH
			local dx, dy = px - cx, py - cy
			local sx = dx < 0 and -1 or 1
			local sy = dy < 0 and -1 or 1

			-- signed distance لمستطيل بأركان دايرية
			local qx, qy = abs(dx) - (hx - r), abs(dy) - (hy - r)
			local mx, my = max(qx, 0), max(qy, 0)
			local sdf = sqrt(mx * mx + my * my) + min(max(qx, qy), 0) - r
			local t = clamp(-sdf / T, 0, 1) -- 0 عند الحرف، 1 جوه بعيد عنه

			-- الـ normal: عند الأركان من مركز الدايرة، وعلى الأطراف عمودي على الحرف (تنعيم 14px)
			local kx, ky = max(qx + 14, 0), max(qy + 14, 0)
			local nl = sqrt(kx * kx + ky * ky)
			local nx, ny = 0, 0
			if nl > 1e-4 then
				nx, ny = sx * kx / nl, sy * ky / nl
			end

			-- bend: قوي عند الحرف وبيختفي جوه
			local bend = (1 - smooth(t)) ^ 2.1 * T * ref
			-- تموّج سائل ناعم
			local rx = rip * math.sin(py * 0.052 + px * 0.021)
			local ry = rip * math.cos(px * 0.047 - py * 0.019)
			-- نقطة المصدر: تكبير خفيف + إزاحة بالـ normal + ripple
			local bx, by = cx + dx * zoom + rx, cy + dy * zoom + ry

			putLookup(bx - nx * bend, by - ny * bend, idxP, wP, i)

			-- chromatic aberration عند الحرف بس (t < 0.45)
			if t < 0.45 and split > 0 then
				caF[i] = true
				local br, bb = bend * (1 + split), bend * (1 - split)
				putLookup(bx - nx * br, by - ny * br, idxR, wR, i)
				putLookup(bx - nx * bb, by - ny * bb, idxB, wB, i)
			else
				caF[i] = false
			end

			-- إضاءة الحرف: fresnel + glare
			local rimV = 1 - t
			local d = nx * LX + ny * LY
			adA[i] = 255 * rimK * (rimV ^ 3 * 0.2
				+ (max(0, d) ^ 5 + 0.5 * max(0, -d) ^ 5) * rimV ^ 2 * 0.45)
		end
	end
	lastBake = os.clock()
end

-- ════════════════════════════════════════════════════════════════
-- 5) Frost على الـ Grid (قبل الـ rebuild، فالانكسار فوق صورة متبلورة)
-- ════════════════════════════════════════════════════════════════
local function blurH(src, dst, rad)
	local n = 2 * rad + 1
	for y = 0, GY - 1 do
		local base = y * GX + 1
		local sum = 0
		for i = -rad, rad do
			sum += src[base + clamp(i, 0, GX - 1)]
		end
		for x = 0, GX - 1 do
			dst[base + x] = sum / n
			sum += src[base + min(x + rad + 1, GX - 1)] - src[base + max(x - rad, 0)]
		end
	end
end

local function blurV(src, dst, rad)
	local n = 2 * rad + 1
	for x = 0, GX - 1 do
		local sum = 0
		for i = -rad, rad do
			sum += src[clamp(i, 0, GY - 1) * GX + x + 1]
		end
		for y = 0, GY - 1 do
			dst[y * GX + x + 1] = sum / n
			sum += src[min(y + rad + 1, GY - 1) * GX + x + 1] - src[max(y - rad, 0) * GX + x + 1]
		end
	end
end

-- ════════════════════════════════════════════════════════════════
-- 4) بناء الصورة كل فريم من الـ Grid (من غير raycast)
-- ════════════════════════════════════════════════════════════════
local function applyFrost()
	local f = CFG.FROST
	local rad = floor(f * 5 + 0.5) -- 3 عند 60% ، 1 عند 10%
	if rad > 0 then
		blurH(gr, tr, rad); blurV(tr, fr, rad)
		blurH(gg, tg, rad); blurV(tg, fg, rad)
		blurH(gb, tb, rad); blurV(tb, fb, rad)
	else
		for i = 1, NC do
			fr[i], fg[i], fb[i] = gr[i], gg[i], gb[i]
		end
	end
	-- veil: طبقة ثلجية فاتحة مايلة للأزرق
	local v = f * 0.34
	if v > 0 then
		local iv = 1 - v
		local vr, vg, vb = 226 * v, 238 * v, 252 * v
		for i = 1, NC do
			fr[i] = fr[i] * iv + vr
			fg[i] = fg[i] * iv + vg
			fb[i] = fb[i] * iv + vb
		end
	end
end


local ALPHA = 255 * 16777216

local function rebuild()
	-- FROST = 0: الصورة بتتبني من الـ Grid مباشرة (زجاج صافي). لو أكبر من 0: بلور + veil على الـ Grid الأول
	local useF = CFG.FROST > 0.005
	if useF then applyFrost() end
	local fr, fg, fb = useF and fr or gr, useF and fg or gg, useF and fb or gb
	local gx1 = GX
	local gx2 = GX + 1
	for i = 1, ow * oh do
		local b4 = i * 4
		local ad = adA[i]
		local g = idxP[i]
		local R, G, B
		local wa, wb, wc, wd = wP[b4 - 3], wP[b4 - 2], wP[b4 - 1], wP[b4]
		if caF[i] then
			-- عند الحرف: كل قناة ليها lookup خاص
			local gR = idxR[i]
			local gB = idxB[i]
			R = fr[gR] * wR[b4 - 3] + fr[gR + 1] * wR[b4 - 2] + fr[gR + gx1] * wR[b4 - 1] + fr[gR + gx2] * wR[b4]
			G = fg[g] * wa + fg[g + 1] * wb + fg[g + gx1] * wc + fg[g + gx2] * wd
			B = fb[gB] * wB[b4 - 3] + fb[gB + 1] * wB[b4 - 2] + fb[gB + gx1] * wB[b4 - 1] + fb[gB + gx2] * wB[b4]
		else
			-- جوه: lookup واحد للـ 3 قنوات (أسرع)
			R = fr[g] * wa + fr[g + 1] * wb + fr[g + gx1] * wc + fr[g + gx2] * wd
			G = fg[g] * wa + fg[g + 1] * wb + fg[g + gx1] * wc + fg[g + gx2] * wd
			B = fb[g] * wa + fb[g + 1] * wb + fb[g + gx1] * wc + fb[g + gx2] * wd
		end
		R = floor(clamp(R + ad, 0, 255) + 0.5)
		G = floor(clamp(G + ad, 0, 255) + 0.5)
		B = floor(clamp(B + ad, 0, 255) + 0.5)
		buffer.writeu32(buf, (i - 1) * 4, R + G * 256 + B * 65536 + ALPHA)
	end
end

local function writeImage()
	rebuild()
	img:WritePixelsBuffer(Vector2.zero, Vector2.new(ow, oh), buf)
	-- Force redraw: تبديل بسيط في الشفافية عشان Roblox يعيد رفع التكستشر
	flip = not flip
	label.ImageTransparency = flip and 0.004 or 0
	stats.writes += 1
end

-- ════════════════════════════════════════════════════════════════
-- 6 + 7 + 8) خطوة الزجاج: تتبع الحركة + الأوضاع + الطوابير
-- ════════════════════════════════════════════════════════════════
local function glassStep(dt)
	local t0 = os.clock()
	cam = Workspace.CurrentCamera
	sunDir = Lighting:GetSunDirection()
	ambient = Lighting.Ambient

	local cf = cam.CFrame
	local center = Vector2.new(winX + W / 2, winY + H / 2)
	local moved, spatial = false, false

	if lastCF then
		if cf ~= lastCF or winX ~= lastWX or winY ~= lastWY then
			moved = true
			-- حركة مكانية (parallax)؟ الدوران لوحده بنتوقعه، لكن المكان بيبوّظ كل الخلايا
			spatial = (cf.Position - lastCF.Position).Magnitude > 0.002
			-- نفس النقطة البعيدة اللي كانت ورا مركز النافذة، بتظهر دلوقتي فين؟
			-- (بيغطي دوران الكاميرا + سحب النافذة مع بعض)
			local p = cam:WorldToViewportPoint(cf.Position + lastDir * 500)
			if p.Z > 0 then
				accX = clamp(accX + (p.X - center.X), -W, W)
				accY = clamp(accY + (p.Y - center.Y), -H, H)
			end
		end
	end
	lastDir = cam:ViewportPointToRay(center.X, center.Y).Direction
	lastCF, lastWX, lastWY = cf, winX, winY

	-- حوّل الإزاحة لعدد خلايا صحيح واحتفظ بالباقي
	local nx = accX >= 0 and floor(accX / cellW) or -floor(-accX / cellW)
	local ny = accY >= 0 and floor(accY / cellH) or -floor(-accY / cellH)
	if nx ~= 0 or ny ~= 0 then
		accX -= nx * cellW
		accY -= ny * cellH
		shiftGrid(nx, ny)
	end

	if moved then
		movingLeft = max(movingLeft, spatial and 10 or 6)
		curSpatial = spatial or curSpatial
	end

	-- اختيار الوضع
	local budget, k
	if movingLeft > 0 then
		mode = "moving"
		budget = CFG.MOVING_MS * (curSpatial and 2 or 1)
		k = curSpatial and 0.85 or 0.6
		movingLeft -= 1
		stats.moving += 1
		if movingLeft == 0 then
			repaintLeft = NC -- sweep كامل بعد ما الحركة تقف
			curSpatial = false
		end
	elseif repaintLeft > 0 then
		mode = "repaint"
		budget, k = CFG.REPAINT_MS, 0.7
	else
		mode = "live"
		budget = CFG.LIVE_MS * (hotCount > 0 and 1.6 or 1)
		k = 0.55
	end

	local rays, _, changed = pump(budget, k)
	stats.rays += rays
	if mode == "repaint" then repaintLeft -= rays end
	if changed then dirty = true end

	-- إعادة الـ bake بحد أقصى كل 90ms وقت السحب بالـ sliders
	if rebakeRequested and os.clock() - lastBake >= 0.09 then
		rebakeRequested = false
		bake()
		forceWrite = true
	end

	-- قرار الكتابة (Smart بيهدّى المشهد الثابت: كل 8 فريمات لو مفيش تغيير)
	local doWrite = forceWrite or CFG.WRITE_MODE == "Always" or moved or dirty
		or mode ~= "live"
	if not doWrite then
		idleFrames += 1
		if idleFrames >= 8 then doWrite = true end
	end
	if doWrite then
		writeImage()
		idleFrames, forceWrite, dirty = 0, false, false
	end

	-- 10) الـ Governor: متوسط متحرك لتكلفة الخطوة
	local cost = (os.clock() - t0) * 1000
	costEMA = costEMA * 0.92 + cost * 0.08
	if costEMA > 16 then
		slowCount += 1
	else
		slowCount = max(0, slowCount - 2)
	end
	if slowCount > 90 then
		useFallback("الخطوة تقيلة (" .. string.format("%.1f", costEMA) .. "ms)")
	end
end

-- ════════════════════════════════════════════════════════════════
-- سحب النافذة باللمس (ناعم) + حركة الظلال
-- ════════════════════════════════════════════════════════════════
local vp = cam.ViewportSize
local pos = Vector2.new(vp.X / 2 - W / 2, vp.Y / 2 - H / 2)
local target = pos
local vel = Vector2.zero
local lift = 0
local dragging, dragInput, dragStart, startPos = false, nil, nil, nil

window.InputBegan:Connect(function(input)
	local t = input.UserInputType
	if t == Enum.UserInputType.Touch or t == Enum.UserInputType.MouseButton1 then
		dragging, dragInput = true, input
		dragStart, startPos = input.Position, target
	end
end)

UserInputService.InputChanged:Connect(function(input)
	if dragging and (input == dragInput or input.UserInputType == Enum.UserInputType.MouseMovement) then
		local d = input.Position - dragStart
		local v = cam.ViewportSize
		target = Vector2.new(
			clamp(startPos.X + d.X, 0, max(0, v.X - W)),
			clamp(startPos.Y + d.Y, 0, max(0, v.Y - H))
		)
	end
end)

UserInputService.InputEnded:Connect(function(input)
	if dragging and dragInput and input.UserInputType == dragInput.UserInputType then
		dragging = false
	end
end)

local function updateWindow(dt)
	-- smoothing أسّي: إحساس سحب قوي وناعم
	local a = 1 - exp(-dt * 22)
	local newPos = pos:Lerp(target, a)
	local raw = (newPos - pos) / max(dt, 1e-3)
	vel = vel:Lerp(raw, 1 - exp(-dt * 12))
	pos = newPos
	root.Position = UDim2.fromOffset(pos.X, pos.Y)
	winX, winY = pos.X, pos.Y

	-- الظل بيتأخر مع الحركة، وبيتمدد، وبيبعد لما النافذة "تترفع" وقت اللمس
	lift += ((dragging and 1 or 0) - lift) * (1 - exp(-dt * 10))
	local speed = vel.Magnitude
	local stretch = clamp(speed * 0.01, 0, 12)
	nearShadow.Position = UDim2.fromOffset(
		W / 2 - clamp(vel.X * 0.012, -14, 14),
		H / 2 + 5 + lift * 5 - clamp(vel.Y * 0.012, -14, 14))
	nearShadow.Size = UDim2.fromOffset(W + stretch * 0.5, H + stretch * 0.5)
	farShadow.Position = UDim2.fromOffset(
		W / 2 - clamp(vel.X * 0.03, -30, 30),
		H / 2 + 20 + lift * 14 - clamp(vel.Y * 0.03, -30, 30))
	farShadow.Size = UDim2.fromOffset(W + stretch, H + stretch)
end

-- ════════════════════════════════════════════════════════════════
-- لوحة الـ status + الـ sliders
-- ════════════════════════════════════════════════════════════════
local status = Instance.new("TextLabel")
status.BackgroundTransparency = 1
status.Position = UDim2.fromOffset(8, 6)
status.Size = UDim2.fromOffset(360, 16)
status.Font = Enum.Font.Code
status.TextSize = 12
status.TextColor3 = Color3.new(1, 1, 1)
status.TextStrokeTransparency = 0.5
status.TextXAlignment = Enum.TextXAlignment.Left
status.ZIndex = 10
status.Parent = gui

local gear = Instance.new("TextButton")
gear.Position = UDim2.fromOffset(8, 24)
gear.Size = UDim2.fromOffset(72, 24)
gear.BackgroundColor3 = Color3.fromRGB(20, 24, 32)
gear.BackgroundTransparency = 0.3
gear.Font = Enum.Font.GothamMedium
gear.TextSize = 13
gear.TextColor3 = Color3.new(1, 1, 1)
gear.Text = "Settings"
gear.ZIndex = 10
gear.Parent = gui
Instance.new("UICorner", gear).CornerRadius = UDim.new(0, 8)

local panel = Instance.new("ScrollingFrame")
panel.Position = UDim2.fromOffset(8, 52)
panel.Size = UDim2.fromOffset(230, min(340, vp.Y - 70))
panel.BackgroundColor3 = Color3.fromRGB(20, 24, 32)
panel.BackgroundTransparency = 0.25
panel.BorderSizePixel = 0
panel.CanvasSize = UDim2.new()
panel.AutomaticCanvasSize = Enum.AutomaticSize.Y
panel.ScrollBarThickness = 4
panel.ScrollingDirection = Enum.ScrollingDirection.Y
panel.ElasticBehavior = Enum.ElasticBehavior.Always
panel.ScrollBarImageTransparency = 0.3
panel.Active = true
panel.Visible = false
panel.ZIndex = 10
panel.Parent = gui
Instance.new("UICorner", panel).CornerRadius = UDim.new(0, 10)
do
	local l = Instance.new("UIListLayout")
	l.Padding = UDim.new(0, 4)
	l.Parent = panel
	local p = Instance.new("UIPadding")
	p.PaddingLeft, p.PaddingRight = UDim.new(0, 10), UDim.new(0, 10)
	p.PaddingTop, p.PaddingBottom = UDim.new(0, 8), UDim.new(0, 8)
	p.Parent = panel
end
gear.Activated:Connect(function()
	panel.Visible = not panel.Visible
end)

local activeSliders = {}   -- multi-touch: كل إصبع ليه slider خاص بيه
local glassUp, glassUpMouse = {}, nil   -- بيرجّع الـ knob الزجاجي لحجمه لما الإصبع يتشال
local TweenService = game:GetService("TweenService")
local mouseSlider = nil
-- السحب الأفقي = سلايدر، السحب العمودي = سكرول للوحة (القرار بعد حركة صغيرة)
local pendingTouch = {}
local function beginTouch(input, commit)
	pendingTouch[input] = {x = input.Position.X, y = input.Position.Y, commit = commit}
end
local function pct(v) return string.format("%d%%", floor(v * 100 + 0.5)) end
local function num(v) return string.format("%.1f", v) end

local function makeSlider(name, key, lo, hi, fmt, kind)
	local row = Instance.new("Frame")
	row.Size = UDim2.new(1, 0, 0, 38)
	row.BackgroundTransparency = 1
	row.Active = true
	row.ZIndex = 11
	row.Parent = panel

	local lbl = Instance.new("TextLabel")
	lbl.BackgroundTransparency = 1
	lbl.Size = UDim2.new(1, 0, 0, 16)
	lbl.Font = Enum.Font.Gotham
	lbl.TextSize = 13
	lbl.TextColor3 = Color3.new(1, 1, 1)
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.ZIndex = 12
	lbl.Parent = row

	local track = Instance.new("Frame")
	track.Position = UDim2.fromOffset(0, 24)
	track.Size = UDim2.new(1, 0, 0, 6)
	track.BackgroundColor3 = Color3.fromRGB(90, 96, 110)
	track.BorderSizePixel = 0
	track.ZIndex = 12
	track.Parent = row
	Instance.new("UICorner", track).CornerRadius = UDim.new(1, 0)

	local fill = Instance.new("Frame")
	fill.BackgroundColor3 = Color3.new(1, 1, 1)
	fill.BorderSizePixel = 0
	fill.ZIndex = 13
	fill.Parent = track
	Instance.new("UICorner", fill).CornerRadius = UDim.new(1, 0)

	local function refresh()
		local v = CFG[key]
		lbl.Text = name .. ": " .. fmt(v)
		fill.Size = UDim2.fromScale(clamp((v - lo) / (hi - lo), 0, 1), 1)
	end
	refresh()

	local function setFromX(x)
		local f = clamp((x - track.AbsolutePosition.X) / max(track.AbsoluteSize.X, 1), 0, 1)
		CFG[key] = lo + f * (hi - lo)
		refresh()
		if kind == "bake" then
			rebakeRequested = true
		elseif kind == "frost" then
			forceWrite = true -- معاينة لحظية وانت ماسك السلايدر
		elseif kind == "shadow" then
			updateShadowColors()
		end
	end

	row.InputBegan:Connect(function(input)
		local t = input.UserInputType
		if t == Enum.UserInputType.Touch or t == Enum.UserInputType.MouseButton1 then
			if t == Enum.UserInputType.Touch then
				beginTouch(input, function()
					activeSliders[input] = setFromX
					panel.ScrollingEnabled = false
					setFromX(input.Position.X)
				end)
			else
				mouseSlider = setFromX
				panel.ScrollingEnabled = false
				setFromX(input.Position.X)
			end
		end
	end)
end


-- ─── Frost slider بشكل iOS liquid glass: مسار زجاجي + تعبئة زرقا + knob زجاجي (بيتمدد وانت ماسكه) ───
local lastGlassRow = nil
local function makeGlassSlider(name, key, lo, hi, fmt, kind)
	local row = Instance.new("Frame")
	lastGlassRow = row
	row.Size = UDim2.new(1, 0, 0, 52)
	row.BackgroundTransparency = 1
	row.Active = true
	row.ZIndex = 11
	row.Parent = panel

	local lbl = Instance.new("TextLabel")
	lbl.BackgroundTransparency = 1
	lbl.Size = UDim2.new(1, 0, 0, 16)
	lbl.Font = Enum.Font.Gotham
	lbl.TextSize = 13
	lbl.TextColor3 = Color3.new(1, 1, 1)
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.ZIndex = 12
	lbl.Parent = row

	-- المسار: pill زجاجي (شفاف + حد أبيض رفيع)
	local track = Instance.new("Frame")
	track.Position = UDim2.fromOffset(0, 26)
	track.Size = UDim2.new(1, 0, 0, 14)
	track.BackgroundColor3 = Color3.new(1, 1, 1)
	track.BackgroundTransparency = 0.82
	track.BorderSizePixel = 0
	track.ZIndex = 12
	track.Parent = row
	Instance.new("UICorner", track).CornerRadius = UDim.new(1, 0)
	do
		local st = Instance.new("UIStroke")
		st.Color = Color3.new(1, 1, 1)
		st.Transparency = 0.55
		st.Thickness = 1
		st.Parent = track
	end

	-- التعبئة الزرقا على الشمال (من أول المسار لحد الـ knob)
	local fill = Instance.new("Frame")
	fill.BackgroundColor3 = Color3.fromRGB(10, 132, 255)
	fill.BorderSizePixel = 0
	fill.ZIndex = 13
	fill.Parent = track
	Instance.new("UICorner", fill).CornerRadius = UDim.new(1, 0)
	do
		local g = Instance.new("UIGradient") -- لمعة خفيفة فوق التعبئة
		g.Rotation = 90
		g.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.0),
			NumberSequenceKeypoint.new(0.5, 0.12),
			NumberSequenceKeypoint.new(1, 0.0),
		})
		g.Parent = fill
	end

	-- الـ knob: pill زجاجي شفاف بحد أبيض ولمعة، وبيتمدد وقت اللمس زي iOS
	local KNOB_H, KNOB_W, KNOB_W_DOWN = 26, 38, 56
	local knob = Instance.new("Frame")
	knob.AnchorPoint = Vector2.new(0.5, 0.5)
	knob.Size = UDim2.fromOffset(KNOB_W, KNOB_H)
	knob.BackgroundColor3 = Color3.new(1, 1, 1)
	knob.BackgroundTransparency = 0.45
	knob.BorderSizePixel = 0
	knob.ZIndex = 15
	knob.Parent = track
	Instance.new("UICorner", knob).CornerRadius = UDim.new(1, 0)
	do
		local st = Instance.new("UIStroke")
		st.Color = Color3.new(1, 1, 1)
		st.Transparency = 0.15
		st.Thickness = 1.5
		st.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		st.Parent = knob
		local g = Instance.new("UIGradient") -- زجاج: أفتح من فوق شمال
		g.Rotation = 60
		g.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.0),
			NumberSequenceKeypoint.new(0.5, 0.35),
			NumberSequenceKeypoint.new(1, 0.1),
		})
		g.Parent = knob
	end

	local function refresh()
		local v = CFG[key]
		local f = clamp((v - lo) / (hi - lo), 0, 1)
		lbl.Text = name .. ": " .. fmt(v)
		-- الـ knob مركزه بيتحرك على المسار بحيث ميخرجش برة حدوده
		local w = knob.Size.X.Offset
		local tw = max(track.AbsoluteSize.X, 1)
		local usable = max(tw - w, 1)
		local cx = w / 2 + f * usable
		knob.Position = UDim2.fromOffset(cx, 7)
		fill.Size = UDim2.fromOffset(cx, 14)
	end
	refresh()
	track:GetPropertyChangedSignal("AbsoluteSize"):Connect(refresh)

	local function setFromX(x)
		local w = knob.Size.X.Offset
		local usable = max(track.AbsoluteSize.X - w, 1)
		local f = clamp((x - track.AbsolutePosition.X - w / 2) / usable, 0, 1)
		CFG[key] = lo + f * (hi - lo)
		refresh()
		if kind == "frost" then forceWrite = true end
	end

	local function setDown(down)
		local w = down and KNOB_W_DOWN or KNOB_W
		TweenService:Create(knob, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Size = UDim2.fromOffset(w, KNOB_H),
			BackgroundTransparency = down and 0.6 or 0.45,
		}):Play()
		-- بنحدّث الموضع مع التمدد
		task.delay(0.19, refresh)
	end

	row.InputBegan:Connect(function(input)
		local t = input.UserInputType
		if t == Enum.UserInputType.Touch or t == Enum.UserInputType.MouseButton1 then
			local function upFn() setDown(false) end
			if t == Enum.UserInputType.Touch then
				beginTouch(input, function()
					setDown(true)
					activeSliders[input] = function(x) setFromX(x) end
					glassUp[input] = upFn
					panel.ScrollingEnabled = false
					setFromX(input.Position.X)
				end)
			else
				setDown(true)
				mouseSlider = function(x) setFromX(x) end
				glassUpMouse = upFn
				panel.ScrollingEnabled = false
				setFromX(input.Position.X)
			end
		end
	end)
end

UserInputService.InputChanged:Connect(function(input)
	local pt = pendingTouch[input]
	if pt then
		local dx = math.abs(input.Position.X - pt.x)
		local dy = math.abs(input.Position.Y - pt.y)
		if dx >= 5 and dx > dy then
			pendingTouch[input] = nil
			pt.commit()
		elseif dy >= 7 and dy >= dx then
			pendingTouch[input] = nil -- سكرول للوحة، السلايدر ما يتغيرش
		end
	end
	local f = activeSliders[input]
	if f then
		f(input.Position.X)
	elseif mouseSlider and input.UserInputType == Enum.UserInputType.MouseMovement then
		mouseSlider(input.Position.X)
	end
end)
UserInputService.InputEnded:Connect(function(input)
	local pt = pendingTouch[input]
	if pt then
		pendingTouch[input] = nil
		pt.commit() -- لمسة من غير سحب = نط للقيمة
	end
	if activeSliders[input] then
		activeSliders[input] = nil
		if glassUp[input] then glassUp[input](); glassUp[input] = nil end
	elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
		mouseSlider = nil
		if glassUpMouse then glassUpMouse(); glassUpMouse = nil end
	end
	if next(activeSliders) == nil and not mouseSlider then
		panel.ScrollingEnabled = true
	end
end)

do
	-- لو شكل السلايدر الزجاجي فيه أي خطأ، منكسرش اللوحة: نرجع للسلايدر العادي ونطبع الخطأ في الـ Output
	local ok, err = pcall(makeGlassSlider, "Frost", "FROST", 0, 1, pct, "frost")
	if not ok then
		warn("[LiquidGlass] Frost glass slider failed: " .. tostring(err))
		if lastGlassRow then lastGlassRow:Destroy() end
		makeSlider("Frost", "FROST", 0, 1, pct, "frost")
	end
end
makeSlider("Refraction", "REFRACTION", 0, 2, pct, "bake")
makeSlider("Lens depth", "LENS_DEPTH", 0.3, 2, pct, "bake")
makeSlider("Zoom", "ZOOM", 0.85, 1.05, pct, "bake")
makeSlider("Ripple", "RIPPLE", 0, 6, num, "bake")
makeSlider("Color split", "COLOR_SPLIT", 0, 0.2, pct, "bake")
makeSlider("Rim light", "RIM_LIGHT", 0, 2, pct, "bake")
makeSlider("Shadow", "SHADOW", 0, 2, pct, "shadow")
makeSlider("Live budget ms", "LIVE_MS", 1, 10, num, "none")
makeSlider("Moving budget ms", "MOVING_MS", 1, 10, num, "none")

-- زرار الجودة: 700 -> 1500 -> 3000
local qBtn = Instance.new("TextButton")
qBtn.Size = UDim2.new(1, 0, 0, 30)
qBtn.BackgroundColor3 = Color3.new(1, 1, 1)
qBtn.BackgroundTransparency = 0.8
qBtn.Font = Enum.Font.GothamMedium
qBtn.TextSize = 13
qBtn.TextColor3 = Color3.new(1, 1, 1)
qBtn.ZIndex = 12
qBtn.Parent = panel
Instance.new("UICorner", qBtn).CornerRadius = UDim.new(0, 8)
local function cycle(steps, cur)
	for i, v in ipairs(steps) do
		if v == cur then return steps[i % #steps + 1] end
	end
	return steps[1]
end
-- تغيير الدقة أو حجم الخلية بيعيد بناء الـ Engine كله (grid + صورة + lens)
local function resetEngine()
	if not realGlass then return end
	local ok, err = pcall(function()
		setupGrid()
		createImage()
		bake()
		accX, accY = 0, 0
		repaintLeft = NC
		forceWrite = true
	end)
	if not ok then useFallback(err) end
end
local function qText() qBtn.Text = "Image res: 1/" .. CFG.IMG_SCALE .. " (اضغط)" end
qText()
qBtn.Activated:Connect(function()
	CFG.IMG_SCALE = cycle(SCALE_STEPS, CFG.IMG_SCALE)
	qText()
	resetEngine()
end)

local cellBtn = qBtn:Clone()
cellBtn.Parent = panel
local function cText() cellBtn.Text = "Grid cell: " .. CFG.CELL_PX .. " px (اضغط)" end
cText()
cellBtn.Activated:Connect(function()
	CFG.CELL_PX = cycle(CELL_STEPS, CFG.CELL_PX)
	cText()
	resetEngine()
end)

local wmBtn = qBtn:Clone()
wmBtn.Parent = panel
local function wmText() wmBtn.Text = "Write mode: " .. CFG.WRITE_MODE end
wmText()
wmBtn.Activated:Connect(function()
	CFG.WRITE_MODE = CFG.WRITE_MODE == "Always" and "Smart" or "Always"
	wmText()
end)

local function updateStatus()
	local now = os.clock()
	if now - stats.t >= 1 then
		local e = now - stats.t
		stats.text = string.format("hz %d | writes/s %d | rays/s %d | moving/s %d | %s%s",
			stats.steps / e, stats.writes / e, stats.rays / e, stats.moving / e,
			realGlass and mode or "fallback", realGlass and string.format(" | %.1fms", costEMA) or "")
		status.Text = stats.text
		stats.steps, stats.writes, stats.rays, stats.moving, stats.t = 0, 0, 0, 0, now
	end
end

-- ════════════════════════════════════════════════════════════════
-- التشغيل
-- ════════════════════════════════════════════════════════════════
if not probe() then
	useFallback("EditableImage مش متاح (جرّب تفعيل صلاحياته للتجربة)")
else
	local ok, err = pcall(function()
		setupGrid()
		createImage()
		bake()
		repaintLeft = NC -- أول sweep كامل
	end)
	if not ok then useFallback(err) end
end

-- الـ Driver: RenderStepped (الافتراضي) أو Heartbeat، مع pcall حوالين خطوة الزجاج
local function onFrame(dt)
	dt = min(dt, 0.1)
	updateWindow(dt)
	if realGlass then
		local ok, err = pcall(glassStep, dt)
		if not ok then
			-- أي خطأ بيقفل الزجاج الحقيقي بدل ما يكسر السكريبت
			useFallback(err)
		end
	end
	stats.steps += 1
	updateStatus()
end

if CFG.DRIVER == "Heartbeat" then
	RunService.Heartbeat:Connect(onFrame)
else
	RunService.RenderStepped:Connect(onFrame)
end
