-- Simulateur minimal de l'API Roblox pour exécuter le jeu dans LuaJIT (Lua 5.1).
-- Un seul DataModel partagé par le serveur et un client local ; le réseau est simulé
-- (copie des tables passées dans les remotes). Le temps est virtuel.

local M = {}
M.errors = {}
M.errorSet = {}
M.warnings = {}
M.prints = {}
M.now = 0
M.dataStoreFail = false
M.stores = {}
M.bindToClose = {}
M.touchEnabled = false

local function recordError(msg)
	if not M.errorSet[msg] then
		M.errorSet[msg] = true
		table.insert(M.errors, msg)
	end
end
M.recordError = recordError

---------------------------------------------------------------------------
-- Planificateur (coroutines, temps virtuel)
---------------------------------------------------------------------------
local sleepers = {}

local function drive(co, ...)
	local ok, req = coroutine.resume(co, ...)
	if not ok then
		recordError(debug.traceback(co, tostring(req)))
		return
	end
	if coroutine.status(co) == "dead" then
		return
	end
	if type(req) == "table" and req[1] == "wait" then
		table.insert(sleepers, { co = co, wake = M.now + (req[2] or 0), start = M.now })
	elseif type(req) == "table" and req[1] == "suspend" then
		-- relancée par un signal
	else
		table.insert(sleepers, { co = co, wake = M.now, start = M.now })
	end
end
M.drive = drive

local task = {}
function task.spawn(fn, ...)
	local co = type(fn) == "thread" and fn or coroutine.create(fn)
	drive(co, ...)
	return co
end
function task.defer(fn, ...)
	local co = coroutine.create(fn)
	table.insert(sleepers, { co = co, wake = M.now, start = M.now, args = { n = select("#", ...), ... } })
	return co
end
function task.delay(t, fn, ...)
	local co = coroutine.create(fn)
	table.insert(sleepers, { co = co, wake = M.now + (t or 0), start = M.now, args = { n = select("#", ...), ... } })
	return co
end
function task.wait(t)
	if not coroutine.running() then
		error("task.wait appelé hors d'une coroutine", 2)
	end
	return coroutine.yield({ "wait", t or 0 })
end

---------------------------------------------------------------------------
-- Types de données
---------------------------------------------------------------------------
local function isNaN(x)
	return x ~= x
end

local V3 = { __type = "Vector3" }
local V3m = {}
local function vec3(x, y, z)
	return setmetatable({ X = x, Y = y, Z = z }, V3)
end
V3.__index = function(v, k)
	if k == "Magnitude" then
		return math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
	elseif k == "Unit" then
		local m = math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
		if m == 0 then
			return vec3(0 / 0, 0 / 0, 0 / 0)
		end
		return vec3(v.X / m, v.Y / m, v.Z / m)
	end
	local f = V3m[k]
	if f then
		return f
	end
	error(tostring(k) .. " is not a valid member of Vector3", 2)
end
local function isV3(v)
	return getmetatable(v) == V3
end
V3.__add = function(a, b)
	if not (isV3(a) and isV3(b)) then
		error("Vector3 + : opérande invalide", 2)
	end
	return vec3(a.X + b.X, a.Y + b.Y, a.Z + b.Z)
end
V3.__sub = function(a, b)
	if not (isV3(a) and isV3(b)) then
		error("Vector3 - : opérande invalide", 2)
	end
	return vec3(a.X - b.X, a.Y - b.Y, a.Z - b.Z)
end
V3.__mul = function(a, b)
	if type(a) == "number" then
		return vec3(b.X * a, b.Y * a, b.Z * a)
	elseif type(b) == "number" then
		return vec3(a.X * b, a.Y * b, a.Z * b)
	elseif isV3(a) and isV3(b) then
		return vec3(a.X * b.X, a.Y * b.Y, a.Z * b.Z)
	end
	error("Vector3 * : opérande invalide", 2)
end
V3.__div = function(a, b)
	if type(b) == "number" then
		return vec3(a.X / b, a.Y / b, a.Z / b)
	elseif isV3(b) then
		return vec3(a.X / b.X, a.Y / b.Y, a.Z / b.Z)
	end
	error("Vector3 / : opérande invalide", 2)
end
V3.__unm = function(a)
	return vec3(-a.X, -a.Y, -a.Z)
end
V3.__eq = function(a, b)
	return a.X == b.X and a.Y == b.Y and a.Z == b.Z
end
V3.__tostring = function(v)
	return string.format("%.3f, %.3f, %.3f", v.X, v.Y, v.Z)
end
function V3m.Lerp(a, b, t)
	return a + (b - a) * t
end
function V3m.Dot(a, b)
	return a.X * b.X + a.Y * b.Y + a.Z * b.Z
end
function V3m.Cross(a, b)
	return vec3(a.Y * b.Z - a.Z * b.Y, a.Z * b.X - a.X * b.Z, a.X * b.Y - a.Y * b.X)
end
local Vector3 = {
	new = function(x, y, z)
		x, y, z = x or 0, y or 0, z or 0
		if type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then
			error("Vector3.new : arguments non numériques", 2)
		end
		return vec3(x, y, z)
	end,
}
Vector3.zero = vec3(0, 0, 0)
Vector3.one = vec3(1, 1, 1)
Vector3.xAxis = vec3(1, 0, 0)
Vector3.yAxis = vec3(0, 1, 0)
Vector3.zAxis = vec3(0, 0, 1)

local V2 = { __type = "Vector2" }
V2.__index = function(v, k)
	if k == "Magnitude" then
		return math.sqrt(v.X * v.X + v.Y * v.Y)
	end
	error(tostring(k) .. " is not a valid member of Vector2", 2)
end
V2.__eq = function(a, b)
	return a.X == b.X and a.Y == b.Y
end
local Vector2 = {
	new = function(x, y)
		x, y = x or 0, y or 0
		if type(x) ~= "number" or type(y) ~= "number" then
			error("Vector2.new : arguments non numériques", 2)
		end
		return setmetatable({ X = x, Y = y }, V2)
	end,
}
Vector2.zero = Vector2.new(0, 0)

-- CFrame : position p + matrice 3x3 (lignes) m
local CF = { __type = "CFrame" }
local CFm = {}
local function cframe(px, py, pz, m)
	return setmetatable({ px = px, py = py, pz = pz, m = m }, CF)
end
local IDENT = { 1, 0, 0, 0, 1, 0, 0, 0, 1 }
local function matmul(a, b)
	local r = {}
	for i = 0, 2 do
		for j = 0, 2 do
			r[i * 3 + j + 1] = a[i * 3 + 1] * b[j + 1] + a[i * 3 + 2] * b[3 + j + 1] + a[i * 3 + 3] * b[6 + j + 1]
		end
	end
	return r
end
local function matvec(m, x, y, z)
	return m[1] * x + m[2] * y + m[3] * z, m[4] * x + m[5] * y + m[6] * z, m[7] * x + m[8] * y + m[9] * z
end
local function transpose(m)
	return { m[1], m[4], m[7], m[2], m[5], m[8], m[3], m[6], m[9] }
end
local function isCF(v)
	return getmetatable(v) == CF
end
CF.__index = function(c, k)
	if k == "Position" or k == "p" then
		return vec3(c.px, c.py, c.pz)
	elseif k == "X" then
		return c.px
	elseif k == "Y" then
		return c.py
	elseif k == "Z" then
		return c.pz
	elseif k == "Rotation" then
		return cframe(0, 0, 0, c.m)
	elseif k == "RightVector" then
		return vec3(c.m[1], c.m[4], c.m[7])
	elseif k == "UpVector" then
		return vec3(c.m[2], c.m[5], c.m[8])
	elseif k == "LookVector" then
		return vec3(-c.m[3], -c.m[6], -c.m[9])
	end
	local f = CFm[k]
	if f then
		return f
	end
	error(tostring(k) .. " is not a valid member of CFrame", 2)
end
CF.__mul = function(a, b)
	if not isCF(a) then
		error("CFrame * : opérande gauche invalide", 2)
	end
	if isCF(b) then
		local x, y, z = matvec(a.m, b.px, b.py, b.pz)
		return cframe(a.px + x, a.py + y, a.pz + z, matmul(a.m, b.m))
	elseif isV3(b) then
		local x, y, z = matvec(a.m, b.X, b.Y, b.Z)
		return vec3(a.px + x, a.py + y, a.pz + z)
	end
	error("CFrame * : opérande droite invalide (" .. type(b) .. ")", 2)
end
CF.__add = function(a, b)
	if not isV3(b) then
		error("CFrame + : il faut un Vector3", 2)
	end
	return cframe(a.px + b.X, a.py + b.Y, a.pz + b.Z, a.m)
end
CF.__sub = function(a, b)
	if not isV3(b) then
		error("CFrame - : il faut un Vector3", 2)
	end
	return cframe(a.px - b.X, a.py - b.Y, a.pz - b.Z, a.m)
end
function CFm.Inverse(c)
	local t = transpose(c.m)
	local x, y, z = matvec(t, -c.px, -c.py, -c.pz)
	return cframe(x, y, z, t)
end
function CFm.ToObjectSpace(a, b)
	return CFm.Inverse(a) * b
end
function CFm.ToWorldSpace(a, b)
	return a * b
end
function CFm.PointToWorldSpace(a, v)
	return a * v
end
function CFm.PointToObjectSpace(a, v)
	return CFm.Inverse(a) * v
end
function CFm.VectorToWorldSpace(a, v)
	local x, y, z = matvec(a.m, v.X, v.Y, v.Z)
	return vec3(x, y, z)
end
function CFm.Lerp(a, b, t)
	local m = {}
	for i = 1, 9 do
		m[i] = a.m[i] + (b.m[i] - a.m[i]) * t
	end
	return cframe(a.px + (b.px - a.px) * t, a.py + (b.py - a.py) * t, a.pz + (b.pz - a.pz) * t, m)
end
function CFm.GetComponents(c)
	return c.px, c.py, c.pz, unpack(c.m)
end
local function rx(a)
	local c, s = math.cos(a), math.sin(a)
	return { 1, 0, 0, 0, c, -s, 0, s, c }
end
local function ry(a)
	local c, s = math.cos(a), math.sin(a)
	return { c, 0, s, 0, 1, 0, -s, 0, c }
end
local function rz(a)
	local c, s = math.cos(a), math.sin(a)
	return { c, -s, 0, s, c, 0, 0, 0, 1 }
end
local CFrame = {}
function CFrame.new(a, b, c)
	if a == nil then
		return cframe(0, 0, 0, IDENT)
	elseif isV3(a) and b == nil then
		return cframe(a.X, a.Y, a.Z, IDENT)
	elseif isV3(a) and isV3(b) then
		return CFrame.lookAt(a, b)
	elseif type(a) == "number" then
		if type(b) ~= "number" or type(c) ~= "number" then
			error("CFrame.new : arguments invalides", 2)
		end
		return cframe(a, b, c, IDENT)
	end
	error("CFrame.new : arguments invalides", 2)
end
function CFrame.Angles(a, b, c)
	if type(a) ~= "number" or type(b) ~= "number" or type(c) ~= "number" then
		error("CFrame.Angles : arguments non numériques", 2)
	end
	return cframe(0, 0, 0, matmul(matmul(rx(a), ry(b)), rz(c)))
end
CFrame.fromEulerAnglesXYZ = CFrame.Angles
function CFrame.lookAt(at, target, up)
	up = up or vec3(0, 1, 0)
	local look = (target - at)
	if look.Magnitude < 1e-9 then
		return cframe(at.X, at.Y, at.Z, IDENT)
	end
	look = look.Unit
	local zAxis = -look
	local xAxis = up:Cross(zAxis)
	if xAxis.Magnitude < 1e-6 then
		xAxis = vec3(0, 0, -1):Cross(zAxis)
		if xAxis.Magnitude < 1e-6 then
			xAxis = vec3(1, 0, 0)
		end
	end
	xAxis = xAxis.Unit
	local yAxis = zAxis:Cross(xAxis)
	return cframe(at.X, at.Y, at.Z, { xAxis.X, yAxis.X, zAxis.X, xAxis.Y, yAxis.Y, zAxis.Y, xAxis.Z, yAxis.Z, zAxis.Z })
end
CFrame.identity = cframe(0, 0, 0, IDENT)

local C3 = { __type = "Color3" }
local C3m = {}
C3.__index = function(c, k)
	local f = C3m[k]
	if f then
		return f
	end
	error(tostring(k) .. " is not a valid member of Color3", 2)
end
C3.__eq = function(a, b)
	return a.R == b.R and a.G == b.G and a.B == b.B
end
local function color(r, g, b)
	if type(r) ~= "number" or type(g) ~= "number" or type(b) ~= "number" then
		error("Color3 : arguments non numériques", 3)
	end
	return setmetatable({ R = r, G = g, B = b }, C3)
end
function C3m.Lerp(a, b, t)
	if getmetatable(b) ~= C3 then
		error("Color3:Lerp attend un Color3", 2)
	end
	return color(a.R + (b.R - a.R) * t, a.G + (b.G - a.G) * t, a.B + (b.B - a.B) * t)
end
local Color3 = {
	new = function(r, g, b)
		return color(r or 0, g or 0, b or 0)
	end,
	fromRGB = function(r, g, b)
		return color((r or 0) / 255, (g or 0) / 255, (b or 0) / 255)
	end,
	fromHSV = function(h, s, v)
		local i = math.floor(h * 6)
		local f = h * 6 - i
		local p, q, t = v * (1 - s), v * (1 - f * s), v * (1 - (1 - f) * s)
		i = i % 6
		if i == 0 then
			return color(v, t, p)
		elseif i == 1 then
			return color(q, v, p)
		elseif i == 2 then
			return color(p, v, t)
		elseif i == 3 then
			return color(p, q, v)
		elseif i == 4 then
			return color(t, p, v)
		end
		return color(v, p, q)
	end,
}

local function simpleType(name, fields)
	local mt = { __type = name }
	mt.__index = function(_, k)
		error(tostring(k) .. " is not a valid member of " .. name, 2)
	end
	return function(...)
		local values = { ... }
		local obj = {}
		for i, f in ipairs(fields) do
			obj[f] = values[i]
		end
		return setmetatable(obj, mt)
	end, mt
end

local newUDim, UDimMT = simpleType("UDim", { "Scale", "Offset" })
local UDim = {
	new = function(s, o)
		return newUDim(s or 0, o or 0)
	end,
}
local UDim2MT = { __type = "UDim2" }
UDim2MT.__index = function(u, k)
	if k == "Width" then
		return u.X
	elseif k == "Height" then
		return u.Y
	end
	error(tostring(k) .. " is not a valid member of UDim2", 2)
end
local function udim2(xs, xo, ys, yo)
	for _, v in ipairs({ xs, xo, ys, yo }) do
		if type(v) ~= "number" then
			error("UDim2 : arguments non numériques", 3)
		end
	end
	return setmetatable({ X = newUDim(xs, xo), Y = newUDim(ys, yo) }, UDim2MT)
end
local UDim2 = {
	new = function(xs, xo, ys, yo)
		if getmetatable(xs) == UDimMT then
			return udim2(xs.Scale, xs.Offset, xo.Scale, xo.Offset)
		end
		return udim2(xs or 0, xo or 0, ys or 0, yo or 0)
	end,
	fromScale = function(x, y)
		return udim2(x or 0, 0, y or 0, 0)
	end,
	fromOffset = function(x, y)
		return udim2(0, x or 0, 0, y or 0)
	end,
}

local newNR, NRMT = simpleType("NumberRange", { "Min", "Max" })
local NumberRange = {
	new = function(a, b)
		b = b or a
		if type(a) ~= "number" or type(b) ~= "number" then
			error("NumberRange.new : arguments non numériques", 2)
		end
		if a > b then
			error("NumberRange.new : min > max", 2)
		end
		return newNR(a, b)
	end,
}

local newNSK, NSKMT = simpleType("NumberSequenceKeypoint", { "Time", "Value", "Envelope" })
local NumberSequenceKeypoint = {
	new = function(t, v, e)
		if type(t) ~= "number" or type(v) ~= "number" then
			error("NumberSequenceKeypoint.new : arguments invalides", 2)
		end
		return newNSK(t, v, e or 0)
	end,
}
local function checkKeypoints(kps, what)
	if #kps < 2 then
		error(what .. " : il faut au moins 2 keypoints", 3)
	end
	if #kps > 20 then
		error(what .. " : plus de 20 keypoints", 3)
	end
	if math.abs(kps[1].Time) > 1e-6 then
		error(what .. " : le premier keypoint doit être au temps 0", 3)
	end
	if math.abs(kps[#kps].Time - 1) > 1e-6 then
		error(what .. " : le dernier keypoint doit être au temps 1", 3)
	end
	for i = 2, #kps do
		if kps[i].Time < kps[i - 1].Time then
			error(what .. " : keypoints non triés", 3)
		end
	end
end
local newNS, NSMT = simpleType("NumberSequence", { "Keypoints" })
local NumberSequence = {
	new = function(a, b)
		if type(a) == "number" then
			return newNS({ newNSK(0, a, 0), newNSK(1, b or a, 0) })
		elseif type(a) == "table" and getmetatable(a) == nil then
			for _, kp in ipairs(a) do
				if getmetatable(kp) ~= NSKMT then
					error("NumberSequence.new : keypoint invalide", 2)
				end
			end
			checkKeypoints(a, "NumberSequence")
			return newNS(a)
		end
		error("NumberSequence.new : argument invalide", 2)
	end,
}
local newCSK, CSKMT = simpleType("ColorSequenceKeypoint", { "Time", "Value" })
local ColorSequenceKeypoint = {
	new = function(t, c)
		if type(t) ~= "number" or getmetatable(c) ~= C3 then
			error("ColorSequenceKeypoint.new : arguments invalides", 2)
		end
		return newCSK(t, c)
	end,
}
local newCS, CSMT = simpleType("ColorSequence", { "Keypoints" })
local ColorSequence = {
	new = function(a, b)
		if getmetatable(a) == C3 then
			if b ~= nil and getmetatable(b) ~= C3 then
				error("ColorSequence.new : 2e argument invalide", 2)
			end
			return newCS({ newCSK(0, a), newCSK(1, b or a) })
		elseif type(a) == "table" and getmetatable(a) == nil then
			for _, kp in ipairs(a) do
				if getmetatable(kp) ~= CSKMT then
					error("ColorSequence.new : keypoint invalide", 2)
				end
			end
			checkKeypoints(a, "ColorSequence")
			return newCS(a)
		end
		error("ColorSequence.new : argument invalide", 2)
	end,
}

local newTweenInfo, TIMT = simpleType("TweenInfo", { "Time", "EasingStyle", "EasingDirection", "RepeatCount", "Reverses", "DelayTime" })
local TweenInfo = {
	new = function(t, style, dir, rep, rev, delay)
		return newTweenInfo(t or 1, style, dir, rep or 0, rev or false, delay or 0)
	end,
}

-- Random déterministe
local RandMT = { __type = "Random" }
RandMT.__index = {
	_next = function(self)
		self.state = (self.state * 1103515245 + 12345) % 2147483648
		return self.state / 2147483648
	end,
	NextNumber = function(self, a, b)
		local r = self:_next()
		if a == nil then
			return r
		end
		return a + (b - a) * r
	end,
	NextInteger = function(self, a, b)
		if type(a) ~= "number" or type(b) ~= "number" then
			error("Random:NextInteger : arguments invalides", 2)
		end
		if a > b then
			error("Random:NextInteger : intervalle vide", 2)
		end
		return a + math.floor(self:_next() * (b - a + 1))
	end,
}
local Random = {
	new = function(seed)
		return setmetatable({ state = math.floor(math.abs(seed or 12345)) % 2147483648 + 1 }, RandMT)
	end,
}

-- Enum : noms validés pour les énumérations connues
local KNOWN_ENUMS = {
	Material = { "Plastic", "SmoothPlastic", "Wood", "WoodPlanks", "Metal", "Neon", "Glass", "Slate", "Grass", "Concrete", "Brick", "Granite", "Marble", "Sand", "Fabric", "Ice", "ForceField", "Foil", "DiamondPlate", "CorrodedMetal", "Pebble", "Cobblestone" },
	Font = { "FredokaOne", "SourceSans", "SourceSansBold", "Gotham", "GothamBold", "GothamBlack", "Arial", "ArialBold", "Cartoon", "LuckiestGuy", "Bangers" },
	PartType = { "Ball", "Block", "Cylinder", "Wedge", "CornerWedge" },
	MeshType = { "Head", "Torso", "Wedge", "Prism", "Pyramid", "ParallelRamp", "RightAngleRamp", "CornerWedge", "Brick", "Sphere", "Cylinder", "FileMesh" },
	SurfaceType = { "Smooth", "Glue", "Weld", "Studs", "Inlet", "Universal", "Hinge", "Motor", "SteppingMotor", "SmoothNoOutlines" },
	ApplyStrokeMode = { "Contextual", "Border" },
	ScaleType = { "Stretch", "Slice", "Tile", "Fit", "Crop" },
	AutomaticSize = { "None", "X", "Y", "XY" },
	ScrollingDirection = { "X", "Y", "XY" },
	ZIndexBehavior = { "Global", "Sibling" },
	FillDirection = { "Horizontal", "Vertical" },
	SortOrder = { "Name", "Custom", "LayoutOrder" },
	HorizontalAlignment = { "Center", "Left", "Right" },
	VerticalAlignment = { "Center", "Top", "Bottom" },
	TextXAlignment = { "Left", "Right", "Center" },
	TextYAlignment = { "Top", "Center", "Bottom" },
	EasingStyle = { "Linear", "Sine", "Back", "Quad", "Quart", "Quint", "Bounce", "Elastic", "Exponential", "Circular", "Cubic" },
	EasingDirection = { "In", "Out", "InOut" },
	ModelStreamingMode = { "Default", "Atomic", "Persistent", "PersistentPerPlayer", "Nonatomic" },
	UserInputType = { "MouseButton1", "MouseButton2", "MouseButton3", "MouseWheel", "MouseMovement", "Touch", "Keyboard", "Focus", "Accelerometer", "Gyro", "Gamepad1", "TextInput", "InputMethod", "None" },
	KeyCode = { "Unknown", "E", "F", "Q", "R", "Escape", "Space", "Return", "ButtonR2", "ButtonR1", "ButtonL2", "ButtonX", "ButtonA", "ButtonB", "ButtonY", "One", "Two", "Three", "LeftShift", "Tab" },
	PlaybackState = { "Begin", "Delayed", "Playing", "Paused", "Completed", "Cancelled" },
}
local knownSets = {}
for typeName, items in pairs(KNOWN_ENUMS) do
	local set = {}
	for _, n in ipairs(items) do
		set[n] = true
	end
	knownSets[typeName] = set
end
local EnumItemMT = { __type = "EnumItem" }
EnumItemMT.__tostring = function(e)
	return "Enum." .. e.EnumType .. "." .. e.Name
end
local enumCache = {}
local Enum = setmetatable({}, {
	__index = function(_, typeName)
		local typeTable = enumCache[typeName]
		if not typeTable then
			local items = {}
			typeTable = setmetatable({}, {
				__index = function(_, itemName)
					local set = knownSets[typeName]
					if set and not set[itemName] then
						error("Enum." .. typeName .. "." .. tostring(itemName) .. " n'existe pas", 2)
					end
					local item = items[itemName]
					if not item then
						item = setmetatable({ EnumType = typeName, Name = itemName }, EnumItemMT)
						items[itemName] = item
					end
					return item
				end,
			})
			enumCache[typeName] = typeTable
		end
		return typeTable
	end,
})

local function typeOf(v)
	local mt = getmetatable(v)
	if type(v) == "table" and mt then
		if mt.__isInstance then
			return "Instance"
		end
		if mt.__type then
			return mt.__type
		end
	end
	return type(v)
end
M.typeOf = typeOf

---------------------------------------------------------------------------
-- Signaux
---------------------------------------------------------------------------
local SignalMT = { __type = "RBXScriptSignal" }
SignalMT.__index = SignalMT
local function newSignal()
	return setmetatable({ handlers = {}, waiting = {} }, SignalMT)
end
function SignalMT:Connect(fn)
	if type(fn) ~= "function" then
		error("Connect attend une fonction", 2)
	end
	local entry = { fn = fn, connected = true }
	table.insert(self.handlers, entry)
	return {
		Connected = true,
		Disconnect = function(c)
			entry.connected = false
			c.Connected = false
		end,
	}
end
SignalMT.connect = SignalMT.Connect
function SignalMT:Once(fn)
	local conn
	conn = self:Connect(function(...)
		conn:Disconnect()
		fn(...)
	end)
	return conn
end
function SignalMT:Wait()
	table.insert(self.waiting, coroutine.running())
	return coroutine.yield({ "suspend" })
end
function SignalMT:Fire(...)
	local handlers = {}
	for _, entry in ipairs(self.handlers) do
		if entry.connected then
			table.insert(handlers, entry)
		end
	end
	for _, entry in ipairs(handlers) do
		if entry.connected then
			drive(coroutine.create(entry.fn), ...)
		end
	end
	local waiting = self.waiting
	self.waiting = {}
	for _, co in ipairs(waiting) do
		drive(co, ...)
	end
end
M.newSignal = newSignal

---------------------------------------------------------------------------
-- Instances
---------------------------------------------------------------------------
local CLASS_PARENT = {
	Part = "FormFactorPart",
	FormFactorPart = "BasePart",
	SpawnLocation = "Part",
	WedgePart = "FormFactorPart",
	MeshPart = "BasePart",
	BasePart = "PVInstance",
	Model = "PVInstance",
	Workspace = "WorldRoot",
	WorldRoot = "Model",
	PVInstance = "Instance",
	Camera = "Instance",
	Folder = "Instance",
	Script = "BaseScript",
	LocalScript = "Script",
	BaseScript = "LuaSourceContainer",
	ModuleScript = "LuaSourceContainer",
	LuaSourceContainer = "Instance",
	RemoteEvent = "Instance",
	RemoteFunction = "Instance",
	Frame = "GuiObject",
	TextLabel = "GuiObject",
	ImageLabel = "GuiObject",
	ScrollingFrame = "GuiObject",
	TextButton = "GuiButton",
	ImageButton = "GuiButton",
	GuiButton = "GuiObject",
	GuiObject = "GuiBase2d",
	ScreenGui = "LayerCollector",
	BillboardGui = "LayerCollector",
	LayerCollector = "GuiBase2d",
	GuiBase2d = "Instance",
	UICorner = "UIComponent",
	UIStroke = "UIComponent",
	UIPadding = "UIComponent",
	UIScale = "UIComponent",
	UIGradient = "UIComponent",
	UIListLayout = "UIGridStyleLayout",
	UIGridLayout = "UIGridStyleLayout",
	UIGridStyleLayout = "UIComponent",
	UIComponent = "Instance",
	Motor6D = "JointInstance",
	Weld = "JointInstance",
	JointInstance = "Instance",
	WeldConstraint = "Instance",
	Attachment = "Instance",
	Trail = "Instance",
	ParticleEmitter = "Instance",
	PointLight = "Light",
	Light = "Instance",
	SpecialMesh = "FileMesh",
	FileMesh = "DataModelMesh",
	DataModelMesh = "Instance",
	ProximityPrompt = "Instance",
	Humanoid = "Instance",
	Player = "Instance",
	PlayerGui = "Instance",
	IntValue = "ValueBase",
	StringValue = "ValueBase",
	ValueBase = "Instance",
}
local function isA(className, target)
	if target == "Instance" then
		return true
	end
	local c = className
	while c do
		if c == target then
			return true
		end
		c = CLASS_PARENT[c]
	end
	return false
end

-- Propriétés qui peuvent valoir nil
local NILABLE = {
	PrimaryPart = true,
	Adornee = true,
	Character = true,
	Attachment0 = true,
	Attachment1 = true,
	Part0 = true,
	Part1 = true,
	OnServerInvoke = true,
	LocalPlayer = true,
	Image = true,
}

-- Types attendus à l'écriture (contrôle comme Roblox)
local PROP_TYPES_PART = {
	Size = "Vector3",
	CFrame = "CFrame",
	Position = "Vector3",
	Color = "Color3",
	Transparency = "number",
	Reflectance = "number",
	Anchored = "boolean",
	CanCollide = "boolean",
	CanQuery = "boolean",
	CanTouch = "boolean",
	Massless = "boolean",
	CastShadow = "boolean",
	Material = "Enum:Material",
	Shape = "Enum:PartType",
	TopSurface = "Enum:SurfaceType",
	BottomSurface = "Enum:SurfaceType",
	Duration = "number",
}
local PROP_TYPES_GUI = {
	Size = "UDim2",
	Position = "UDim2",
	AnchorPoint = "Vector2",
	BackgroundColor3 = "Color3",
	BackgroundTransparency = "number",
	BorderSizePixel = "number",
	TextColor3 = "Color3",
	TextSize = "number",
	TextScaled = "boolean",
	TextWrapped = "boolean",
	TextTransparency = "number",
	Text = "string",
	Font = "Enum:Font",
	ZIndex = "number",
	LayoutOrder = "number",
	Visible = "boolean",
	AutoButtonColor = "boolean",
	TextXAlignment = "Enum:TextXAlignment",
	TextYAlignment = "Enum:TextYAlignment",
	Image = "string",
	ImageColor3 = "Color3",
	ScaleType = "Enum:ScaleType",
	CanvasSize = "UDim2",
	CanvasPosition = "Vector2",
	ScrollBarThickness = "number",
	ScrollBarImageColor3 = "Color3",
	AutomaticCanvasSize = "Enum:AutomaticSize",
	ScrollingDirection = "Enum:ScrollingDirection",
	ClipsDescendants = "boolean",
}
local PROP_TYPES_BY_CLASS = {
	ParticleEmitter = {
		Size = "NumberSequence",
		Transparency = "NumberSequence",
		Color = "ColorSequence",
		Lifetime = "NumberRange",
		Speed = "NumberRange",
		Rate = "number",
		LightEmission = "number",
		SpreadAngle = "Vector2",
		Acceleration = "Vector3",
		Enabled = "boolean",
	},
	Trail = {
		Color = "ColorSequence",
		Transparency = "NumberSequence",
		WidthScale = "NumberSequence",
		Lifetime = "number",
		MinLength = "number",
		LightEmission = "number",
		LightInfluence = "number",
		FaceCamera = "boolean",
		Enabled = "boolean",
		Attachment0 = "Instance",
		Attachment1 = "Instance",
	},
	PointLight = { Color = "Color3", Range = "number", Brightness = "number" },
	UICorner = { CornerRadius = "UDim" },
	UIStroke = { Thickness = "number", Color = "Color3", Transparency = "number", ApplyStrokeMode = "Enum:ApplyStrokeMode" },
	UIPadding = { PaddingTop = "UDim", PaddingBottom = "UDim", PaddingLeft = "UDim", PaddingRight = "UDim" },
	UIScale = { Scale = "number" },
	UIGradient = { Color = "ColorSequence", Rotation = "number" },
	UIListLayout = { Padding = "UDim", FillDirection = "Enum:FillDirection", SortOrder = "Enum:SortOrder", HorizontalAlignment = "Enum:HorizontalAlignment" },
	UIGridLayout = { CellSize = "UDim2", CellPadding = "UDim2", SortOrder = "Enum:SortOrder", HorizontalAlignment = "Enum:HorizontalAlignment" },
	BillboardGui = { Size = "UDim2", StudsOffsetWorldSpace = "Vector3", MaxDistance = "number", LightInfluence = "number", AlwaysOnTop = "boolean", Adornee = "Instance", Enabled = "boolean" },
	ScreenGui = { ResetOnSpawn = "boolean", ZIndexBehavior = "Enum:ZIndexBehavior", IgnoreGuiInset = "boolean", Enabled = "boolean" },
	ProximityPrompt = { ActionText = "string", ObjectText = "string", HoldDuration = "number", MaxActivationDistance = "number", RequiresLineOfSight = "boolean", KeyboardKeyCode = "Enum:KeyCode", UIOffset = "Vector2" },
	SpecialMesh = { MeshType = "Enum:MeshType", Scale = "Vector3" },
	Motor6D = { C0 = "CFrame", C1 = "CFrame", Part0 = "Instance", Part1 = "Instance" },
	Weld = { C0 = "CFrame", C1 = "CFrame", Part0 = "Instance", Part1 = "Instance" },
	WeldConstraint = { Part0 = "Instance", Part1 = "Instance" },
	Attachment = { Position = "Vector3" },
	Model = { PrimaryPart = "Instance", ModelStreamingMode = "Enum:ModelStreamingMode" },
	IntValue = { Value = "number" },
	StringValue = { Value = "string" },
	RemoteFunction = { OnServerInvoke = "function" },
}

local function expectedType(className, key)
	local byClass = PROP_TYPES_BY_CLASS[className]
	if byClass and byClass[key] then
		return byClass[key]
	end
	if isA(className, "BasePart") then
		return PROP_TYPES_PART[key]
	end
	if isA(className, "GuiObject") then
		return PROP_TYPES_GUI[key]
	end
	if isA(className, "Model") then
		return PROP_TYPES_BY_CLASS.Model[key]
	end
	return nil
end

local function checkType(className, key, value)
	local expected = expectedType(className, key)
	if not expected or value == nil then
		return
	end
	local actual = typeOf(value)
	if expected:sub(1, 5) == "Enum:" then
		local enumType = expected:sub(6)
		if actual ~= "EnumItem" or value.EnumType ~= enumType then
			error(string.format("%s.%s attend Enum.%s, reçu %s", className, key, enumType, tostring(value)), 3)
		end
		return
	end
	if expected == "number" and actual == "number" then
		if isNaN(value) then
			error(string.format("%s.%s reçoit NaN", className, key), 3)
		end
		return
	end
	if actual ~= expected then
		error(string.format("%s.%s attend %s, reçu %s", className, key, expected, actual), 3)
	end
	if expected == "Vector3" and (isNaN(value.X) or isNaN(value.Y) or isNaN(value.Z)) then
		error(string.format("%s.%s reçoit un Vector3 NaN", className, key), 3)
	end
	if expected == "CFrame" and (isNaN(value.px) or isNaN(value.py) or isNaN(value.pz) or isNaN(value.m[1]) or isNaN(value.m[5])) then
		error(string.format("%s.%s reçoit un CFrame NaN", className, key), 3)
	end
end

local function defaultValue(className, key)
	if isA(className, "BasePart") then
		local d = {
			Size = vec3(4, 1, 2),
			CFrame = CFrame.new(),
			Color = Color3.fromRGB(163, 162, 165),
			Transparency = 0,
			Reflectance = 0,
			Anchored = false,
			CanCollide = true,
			CanQuery = true,
			CanTouch = true,
			Massless = false,
			CastShadow = true,
			Material = Enum.Material.Plastic,
			Shape = Enum.PartType.Block,
		}
		return d[key]
	end
	if isA(className, "GuiObject") then
		local d = {
			Size = UDim2.new(0, 100, 0, 100),
			Position = UDim2.new(),
			Visible = true,
			Text = "",
			TextColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 0,
			TextTransparency = 0,
			CanvasPosition = Vector2.new(0, 0),
			ZIndex = 1,
			AbsoluteSize = Vector2.new(100, 100),
		}
		return d[key]
	end
	local generic = {
		Enabled = true,
		Health = 100,
		MaxHealth = 100,
		C0 = CFrame.new(),
		C1 = CFrame.new(),
		Value = className == "StringValue" and "" or 0,
		ViewportSize = Vector2.new(1280, 720),
		Transparency = 0,
		Lifetime = 2,
		Color = className == "Trail" and ColorSequence.new(Color3.new(1, 1, 1)) or nil,
		ClockTime = 14,
		TouchEnabled = M.touchEnabled,
		UserId = 0,
		DisplayName = "",
		ModelStreamingMode = Enum.ModelStreamingMode.Default,
	}
	return generic[key]
end

local SIGNAL_NAMES = {
	Changed = true,
	ChildAdded = true,
	ChildRemoved = true,
	DescendantAdded = true,
	DescendantRemoving = true,
	AncestryChanged = true,
	Touched = true,
	MouseButton1Click = true,
	MouseButton1Down = true,
	MouseButton1Up = true,
	Activated = true,
	InputBegan = true,
	InputEnded = true,
	Triggered = true,
	PromptTriggered = true,
	OnServerEvent = true,
	OnClientEvent = true,
	PlayerAdded = true,
	PlayerRemoving = true,
	CharacterAdded = true,
	CharacterRemoving = true,
	CharacterAppearanceLoaded = true,
	Heartbeat = true,
	RenderStepped = true,
	Stepped = true,
	Died = true,
	Destroying = true,
}

local InstMT = { __isInstance = true, __type = "Instance" }
local methods = {}
local classMethods = {}

local function data(obj)
	return rawget(obj, "__d")
end

local function newInstance(className)
	local d = {
		class = className,
		name = className,
		parent = nil,
		children = {},
		props = {},
		attrs = {},
		signals = {},
		propSignals = {},
		destroyed = false,
	}
	return setmetatable({ __d = d }, InstMT)
end

local function getSignal(obj, name)
	local d = data(obj)
	local s = d.signals[name]
	if not s then
		s = newSignal()
		d.signals[name] = s
	end
	return s
end

local function findMethod(className, key)
	local c = className
	while c do
		local t = classMethods[c]
		if t and t[key] then
			return t[key]
		end
		c = CLASS_PARENT[c]
	end
	return methods[key]
end

InstMT.__index = function(obj, key)
	local d = data(obj)
	local m = findMethod(d.class, key)
	if m then
		return m
	end
	if key == "Parent" then
		return d.parent
	elseif key == "Name" then
		return d.name
	elseif key == "ClassName" then
		return d.class
	end
	local v = d.props[key]
	if v ~= nil then
		return v
	end
	if key == "Position" and isA(d.class, "BasePart") then
		local cf = d.props.CFrame or CFrame.new()
		return cf.Position
	end
	if SIGNAL_NAMES[key] then
		return getSignal(obj, key)
	end
	for _, child in ipairs(d.children) do
		if data(child).name == key then
			return child
		end
	end
	local def = defaultValue(d.class, key)
	if def ~= nil then
		return def
	end
	if NILABLE[key] then
		return nil
	end
	error(string.format('%s is not a valid member of %s "%s"', tostring(key), d.class, d.name), 2)
end

local function fireDescendantAdded(parent, child)
	local p = parent
	while p do
		local pd = data(p)
		if pd.signals.DescendantAdded then
			pd.signals.DescendantAdded:Fire(child)
		end
		p = pd.parent
	end
end

local function setParent(obj, parent)
	local d = data(obj)
	if d.destroyed and parent ~= nil then
		error(string.format("The Parent property of %s is locked, current parent: NULL, new parent %s", d.name, parent and data(parent).name or "nil"), 3)
	end
	if parent ~= nil then
		if getmetatable(parent) ~= InstMT then
			error("Parent doit être une Instance", 3)
		end
		local p = parent
		while p do
			if p == obj then
				error("Parent circulaire", 3)
			end
			p = data(p).parent
		end
	end
	local old = d.parent
	if old == parent then
		return
	end
	if old then
		local od = data(old)
		for i, c in ipairs(od.children) do
			if c == obj then
				table.remove(od.children, i)
				break
			end
		end
		if od.signals.ChildRemoved then
			od.signals.ChildRemoved:Fire(obj)
		end
	end
	d.parent = parent
	if parent then
		table.insert(data(parent).children, obj)
		local pd = data(parent)
		if pd.signals.ChildAdded then
			pd.signals.ChildAdded:Fire(obj)
		end
		fireDescendantAdded(parent, obj)
	end
end

InstMT.__newindex = function(obj, key, value)
	local d = data(obj)
	if key == "Parent" then
		setParent(obj, value)
		return
	elseif key == "Name" then
		if type(value) ~= "string" then
			error("Name doit être une chaîne", 2)
		end
		d.name = value
		return
	elseif key == "ClassName" then
		error("ClassName est en lecture seule", 2)
	end
	if findMethod(d.class, key) or SIGNAL_NAMES[key] then
		error(string.format("%s ne peut pas être assigné sur %s", key, d.class), 2)
	end
	checkType(d.class, key, value)
	if key == "Position" and isA(d.class, "BasePart") then
		local cf = d.props.CFrame or CFrame.new()
		d.props.CFrame = cframe(value.X, value.Y, value.Z, cf.m)
	elseif key == "PrimaryPart" and value ~= nil then
		if not isA(data(value).class, "BasePart") then
			error("PrimaryPart doit être une BasePart", 2)
		end
		d.props.PrimaryPart = value
	else
		d.props[key] = value
	end
	local ps = d.propSignals[key]
	if ps then
		ps:Fire()
	end
	if d.signals.Changed then
		d.signals.Changed:Fire(key)
	end
end

InstMT.__tostring = function(obj)
	return data(obj).name
end

local function isInstance(v)
	return type(v) == "table" and getmetatable(v) == InstMT
end
M.isInstance = isInstance

function methods.GetChildren(obj)
	local out = {}
	for i, c in ipairs(data(obj).children) do
		out[i] = c
	end
	return out
end
function methods.GetDescendants(obj)
	local out = {}
	local function walk(o)
		for _, c in ipairs(data(o).children) do
			table.insert(out, c)
			walk(c)
		end
	end
	walk(obj)
	return out
end
function methods.FindFirstChild(obj, name, recursive)
	if type(name) ~= "string" then
		error("FindFirstChild attend un nom", 2)
	end
	for _, c in ipairs(data(obj).children) do
		if data(c).name == name then
			return c
		end
	end
	if recursive then
		for _, c in ipairs(data(obj).children) do
			local f = methods.FindFirstChild(c, name, true)
			if f then
				return f
			end
		end
	end
	return nil
end
function methods.FindFirstChildOfClass(obj, className)
	for _, c in ipairs(data(obj).children) do
		if data(c).class == className then
			return c
		end
	end
	return nil
end
function methods.FindFirstChildWhichIsA(obj, className, recursive)
	for _, c in ipairs(data(obj).children) do
		if isA(data(c).class, className) then
			return c
		end
	end
	if recursive then
		for _, c in ipairs(data(obj).children) do
			local f = methods.FindFirstChildWhichIsA(c, className, true)
			if f then
				return f
			end
		end
	end
	return nil
end
function methods.FindFirstAncestorOfClass(obj, className)
	local p = data(obj).parent
	while p do
		if data(p).class == className then
			return p
		end
		p = data(p).parent
	end
	return nil
end
function methods.FindFirstAncestorWhichIsA(obj, className)
	local p = data(obj).parent
	while p do
		if isA(data(p).class, className) then
			return p
		end
		p = data(p).parent
	end
	return nil
end
function methods.IsDescendantOf(obj, ancestor)
	local p = data(obj).parent
	while p do
		if p == ancestor then
			return true
		end
		p = data(p).parent
	end
	return false
end
function methods.IsA(obj, className)
	return isA(data(obj).class, className)
end
function methods.GetFullName(obj)
	local parts = {}
	local o = obj
	while o do
		table.insert(parts, 1, data(o).name)
		o = data(o).parent
	end
	return table.concat(parts, ".")
end
function methods.WaitForChild(obj, name, timeout)
	local found = methods.FindFirstChild(obj, name)
	if found then
		return found
	end
	if not coroutine.running() then
		error("WaitForChild hors coroutine : " .. name, 2)
	end
	local start = M.now
	local warned = false
	while true do
		task.wait(0.05)
		found = methods.FindFirstChild(obj, name)
		if found then
			return found
		end
		if timeout and M.now - start >= timeout then
			return nil
		end
		if not timeout and not warned and M.now - start > 5 then
			warned = true
			table.insert(M.warnings, "Infinite yield possible on " .. methods.GetFullName(obj) .. ":WaitForChild(\"" .. name .. "\")")
		end
	end
end
function methods.ClearAllChildren(obj)
	for _, c in ipairs(methods.GetChildren(obj)) do
		methods.Destroy(c)
	end
end
function methods.Destroy(obj)
	local d = data(obj)
	if d.destroyed then
		return
	end
	if d.signals.Destroying then
		d.signals.Destroying:Fire()
	end
	for _, c in ipairs(methods.GetChildren(obj)) do
		methods.Destroy(c)
	end
	setParent(obj, nil)
	d.destroyed = true
	for _, s in pairs(d.signals) do
		for _, h in ipairs(s.handlers) do
			h.connected = false
		end
	end
end
local ATTR_TYPES = { ["nil"] = true, boolean = true, number = true, string = true, Vector3 = true, Vector2 = true, Color3 = true, UDim = true, UDim2 = true, CFrame = true, NumberRange = true, NumberSequence = true, ColorSequence = true, EnumItem = true }
function methods.SetAttribute(obj, name, value)
	if type(name) ~= "string" then
		error("SetAttribute : nom invalide", 2)
	end
	local t = typeOf(value)
	if not ATTR_TYPES[t] then
		error("SetAttribute : type non supporté (" .. t .. ") pour " .. name, 2)
	end
	data(obj).attrs[name] = value
end
function methods.GetAttribute(obj, name)
	return data(obj).attrs[name]
end
function methods.GetAttributes(obj)
	local out = {}
	for k, v in pairs(data(obj).attrs) do
		out[k] = v
	end
	return out
end
function methods.GetPropertyChangedSignal(obj, prop)
	local d = data(obj)
	local s = d.propSignals[prop]
	if not s then
		s = newSignal()
		d.propSignals[prop] = s
	end
	return s
end
local INSTANCE_REF_PROPS = { "PrimaryPart", "Part0", "Part1", "Adornee", "Attachment0", "Attachment1" }
function methods.Clone(obj)
	local map = {}
	local function copy(o)
		local od = data(o)
		local n = newInstance(od.class)
		local nd = data(n)
		nd.name = od.name
		for k, v in pairs(od.props) do
			nd.props[k] = v
		end
		for k, v in pairs(od.attrs) do
			nd.attrs[k] = v
		end
		map[o] = n
		for _, c in ipairs(od.children) do
			local cc = copy(c)
			data(cc).parent = n
			table.insert(nd.children, cc)
		end
		return n
	end
	local root = copy(obj)
	for old, new in pairs(map) do
		local nd = data(new)
		for _, k in ipairs(INSTANCE_REF_PROPS) do
			local v = nd.props[k]
			if v and map[v] then
				nd.props[k] = map[v]
			end
		end
	end
	return root
end

-- PVInstance : pivots
local function partsOf(model)
	local out = {}
	for _, c in ipairs(methods.GetDescendants(model)) do
		if isA(data(c).class, "BasePart") then
			table.insert(out, c)
		end
	end
	return out
end
local function getPivot(obj)
	local d = data(obj)
	if isA(d.class, "BasePart") then
		return d.props.CFrame or CFrame.new()
	end
	local pp = d.props.PrimaryPart
	if pp then
		if not methods.IsDescendantOf(pp, obj) then
			return d.props.WorldPivot or CFrame.new()
		end
		return data(pp).props.CFrame or CFrame.new()
	end
	if d.props.WorldPivot then
		return d.props.WorldPivot
	end
	local parts = partsOf(obj)
	if #parts == 0 then
		return CFrame.new()
	end
	local sx, sy, sz = 0, 0, 0
	for _, p in ipairs(parts) do
		local cf = data(p).props.CFrame or CFrame.new()
		sx, sy, sz = sx + cf.px, sy + cf.py, sz + cf.pz
	end
	return CFrame.new(sx / #parts, sy / #parts, sz / #parts)
end
local function pivotTo(obj, cf)
	if not isCF(cf) then
		error("PivotTo attend un CFrame", 3)
	end
	checkType("Part", "CFrame", cf)
	local d = data(obj)
	if isA(d.class, "BasePart") then
		d.props.CFrame = cf
		return
	end
	local old = getPivot(obj)
	local delta = cf * CFm.Inverse(old)
	for _, p in ipairs(partsOf(obj)) do
		local pd = data(p)
		pd.props.CFrame = delta * (pd.props.CFrame or CFrame.new())
	end
	if d.props.WorldPivot then
		d.props.WorldPivot = cf
	end
end
classMethods.PVInstance = {
	GetPivot = function(obj)
		return getPivot(obj)
	end,
	PivotTo = function(obj, cf)
		pivotTo(obj, cf)
	end,
}
classMethods.Model = {
	GetBoundingBox = function(obj)
		local parts = partsOf(obj)
		local minV, maxV
		for _, p in ipairs(parts) do
			local pd = data(p)
			local cf = pd.props.CFrame or CFrame.new()
			local s = pd.props.Size or vec3(4, 1, 2)
			local lo = vec3(cf.px - s.X / 2, cf.py - s.Y / 2, cf.pz - s.Z / 2)
			local hi = vec3(cf.px + s.X / 2, cf.py + s.Y / 2, cf.pz + s.Z / 2)
			minV = minV and vec3(math.min(minV.X, lo.X), math.min(minV.Y, lo.Y), math.min(minV.Z, lo.Z)) or lo
			maxV = maxV and vec3(math.max(maxV.X, hi.X), math.max(maxV.Y, hi.Y), math.max(maxV.Z, hi.Z)) or hi
		end
		if not minV then
			return CFrame.new(), vec3(0, 0, 0)
		end
		return CFrame.new((minV + maxV) / 2), maxV - minV
	end,
	ScaleTo = function(obj, s)
		if type(s) ~= "number" or s <= 0 then
			error("ScaleTo : facteur invalide", 2)
		end
		data(obj).scale = s
	end,
	GetScale = function(obj)
		return data(obj).scale or 1
	end,
}
classMethods.ParticleEmitter = {
	Emit = function(obj, n)
		if type(n) ~= "number" then
			error("Emit attend un nombre", 2)
		end
	end,
}

local Instance = {}
local CREATABLE = {
	Part = true, WedgePart = true, MeshPart = true, SpawnLocation = true, Model = true, Folder = true,
	RemoteEvent = true, RemoteFunction = true, Frame = true, TextLabel = true, TextButton = true,
	ImageLabel = true, ImageButton = true, ScrollingFrame = true, ScreenGui = true, BillboardGui = true,
	UICorner = true, UIStroke = true, UIPadding = true, UIScale = true, UIGradient = true, UIListLayout = true,
	UIGridLayout = true, Motor6D = true, Weld = true, WeldConstraint = true, Attachment = true, Trail = true,
	ParticleEmitter = true, PointLight = true, SpecialMesh = true, ProximityPrompt = true, Humanoid = true,
	IntValue = true, StringValue = true, Camera = true, Script = true, LocalScript = true, ModuleScript = true,
}
function Instance.new(className, parent)
	if not CREATABLE[className] then
		error("Instance.new : classe inconnue ou non créable '" .. tostring(className) .. "'", 2)
	end
	local obj = newInstance(className)
	if parent then
		obj.Parent = parent
	end
	return obj
end
M.newInstance = newInstance

---------------------------------------------------------------------------
-- Services et DataModel
---------------------------------------------------------------------------
local game = newInstance("DataModel")
data(game).name = "Game"
local services = {}
local function service(name)
	local s = newInstance(name)
	data(s).name = name
	setParent(s, game)
	services[name] = s
	return s
end
local Workspace = service("Workspace")
local Players = service("Players")
local ReplicatedStorage = service("ReplicatedStorage")
local ServerScriptService = service("ServerScriptService")
local StarterPlayer = service("StarterPlayer")
local Lighting = service("Lighting")
local RunService = service("RunService")
local TweenService = service("TweenService")
local DataStoreService = service("DataStoreService")
local Debris = service("Debris")
local UserInputService = service("UserInputService")
local ProximityPromptService = service("ProximityPromptService")
local StarterPlayerScripts = newInstance("StarterPlayerScripts")
data(StarterPlayerScripts).name = "StarterPlayerScripts"
setParent(StarterPlayerScripts, StarterPlayer)

classMethods.DataModel = {
	GetService = function(_, name)
		local s = services[name]
		if not s then
			error("GetService : service inconnu " .. tostring(name), 2)
		end
		return s
	end,
	BindToClose = function(_, fn)
		table.insert(M.bindToClose, fn)
	end,
}
classMethods.Workspace = {
	GetServerTimeNow = function()
		return 1700000000 + M.now
	end,
}
local camera = newInstance("Camera")
data(camera).name = "Camera"
data(camera).props.CFrame = CFrame.new(0, 10, 60)
setParent(camera, Workspace)
data(Workspace).props.CurrentCamera = camera

classMethods.Players = {
	GetPlayers = function(obj)
		local out = {}
		for _, c in ipairs(data(obj).children) do
			if data(c).class == "Player" then
				table.insert(out, c)
			end
		end
		return out
	end,
	GetPlayerByUserId = function(obj, id)
		for _, c in ipairs(data(obj).children) do
			if data(c).class == "Player" and data(c).props.UserId == id then
				return c
			end
		end
		return nil
	end,
}
classMethods.Player = {
	HasAppearanceLoaded = function()
		return true
	end,
	Kick = function() end,
}
classMethods.Debris = {
	AddItem = function(_, inst, t)
		task.delay(t or 10, function()
			methods.Destroy(inst)
		end)
	end,
}
classMethods.TweenService = {
	Create = function(_, inst, info, goals)
		if not isInstance(inst) then
			error("TweenService:Create : instance invalide", 2)
		end
		if getmetatable(info) ~= TIMT then
			error("TweenService:Create : TweenInfo invalide", 2)
		end
		local completed = newSignal()
		local tween = { Completed = completed }
		function tween.Play()
			task.delay(info.Time, function()
				if data(inst).destroyed then
					return
				end
				if not info.Reverses then
					for k, v in pairs(goals) do
						inst[k] = v
					end
				end
				completed:Fire(Enum.PlaybackState.Completed)
			end)
		end
		function tween.Cancel() end
		function tween.Pause() end
		return tween
	end,
}
classMethods.DataStoreService = {
	GetDataStore = function(_, name)
		M.stores[name] = M.stores[name] or {}
		local mem = M.stores[name]
		local store = {}
		function store.GetAsync(_, key)
			if M.dataStoreFail then
				error("DataStore indisponible (simulé)")
			end
			return M.deepCopy(mem[key])
		end
		function store.SetAsync(_, key, value)
			if M.dataStoreFail then
				error("DataStore indisponible (simulé)")
			end
			mem[key] = M.deepCopy(value)
		end
		function store.UpdateAsync(_, key, fn)
			if M.dataStoreFail then
				error("DataStore indisponible (simulé)")
			end
			local new = fn(M.deepCopy(mem[key]))
			M.checkSerializable(new, key)
			if new ~= nil then
				mem[key] = M.deepCopy(new)
			end
			return new
		end
		return store
	end,
}

-- Copie de valeurs à travers le réseau / DataStore
function M.deepCopy(v, seen)
	if type(v) ~= "table" or getmetatable(v) ~= nil then
		return v
	end
	seen = seen or {}
	if seen[v] then
		return seen[v]
	end
	local out = {}
	seen[v] = out
	for k, val in pairs(v) do
		out[M.deepCopy(k, seen)] = M.deepCopy(val, seen)
	end
	return out
end
function M.checkSerializable(v, path)
	local t = type(v)
	if t == "table" then
		if getmetatable(v) ~= nil then
			error("DataStore : valeur non sauvegardable (" .. typeOf(v) .. ") dans " .. tostring(path))
		end
		local n = #v
		local hasNonArray = false
		for k, val in pairs(v) do
			if type(k) == "number" then
				if k < 1 or k > n or k ~= math.floor(k) then
					hasNonArray = true
				end
			elseif type(k) ~= "string" then
				error("DataStore : clé non sauvegardable dans " .. tostring(path))
			else
				hasNonArray = true
			end
			M.checkSerializable(val, tostring(path) .. "." .. tostring(k))
		end
		if n > 0 and hasNonArray then
			error("DataStore : table mixte (tableau + dictionnaire) dans " .. tostring(path))
		end
	elseif t == "function" or t == "userdata" or t == "thread" then
		error("DataStore : valeur non sauvegardable (" .. t .. ") dans " .. tostring(path))
	end
end

-- Remotes
classMethods.RemoteEvent = {
	FireServer = function(obj, ...)
		local args = M.deepCopy({ n = select("#", ...), ... })
		getSignal(obj, "OnServerEvent"):Fire(Players.LocalPlayer, unpack(args, 1, args.n))
	end,
	FireClient = function(obj, player, ...)
		if not isInstance(player) or data(player).class ~= "Player" then
			error("FireClient : le premier argument doit être un Player", 2)
		end
		if player == data(Players).props.LocalPlayer then
			local args = M.deepCopy({ n = select("#", ...), ... })
			getSignal(obj, "OnClientEvent"):Fire(unpack(args, 1, args.n))
		end
	end,
	FireAllClients = function(obj, ...)
		local args = M.deepCopy({ n = select("#", ...), ... })
		getSignal(obj, "OnClientEvent"):Fire(unpack(args, 1, args.n))
	end,
}
function M.invokeAs(remoteFunction, player, ...)
	local cb = data(remoteFunction).props.OnServerInvoke
	if not cb then
		error("OnServerInvoke non défini")
	end
	local args = M.deepCopy({ n = select("#", ...), ... })
	return M.deepCopy(cb(player, unpack(args, 1, args.n)))
end
classMethods.RemoteFunction = {
	InvokeServer = function(obj, ...)
		return M.invokeAs(obj, data(Players).props.LocalPlayer, ...)
	end,
}

---------------------------------------------------------------------------
-- Globals pour les scripts
---------------------------------------------------------------------------
local G = {}
for k, v in pairs(_G) do
	G[k] = v
end
local mathx = {}
for k, v in pairs(math) do
	mathx[k] = v
end
function mathx.clamp(x, a, b)
	if a > b then
		error("math.clamp : max < min", 2)
	end
	return math.max(a, math.min(b, x))
end
function mathx.round(x)
	return math.floor(x + 0.5)
end
function mathx.sign(x)
	return x > 0 and 1 or (x < 0 and -1 or 0)
end
mathx.random = function(a, b)
	if a == nil then
		return 0.5
	end
	if b == nil then
		return 1
	end
	return a
end
local tablex = {}
for k, v in pairs(table) do
	tablex[k] = v
end
function tablex.find(t, value, init)
	for i = init or 1, #t do
		if t[i] == value then
			return i
		end
	end
	return nil
end
function tablex.clone(t)
	local out = {}
	for k, v in pairs(t) do
		out[k] = v
	end
	return out
end
local osx = {
	clock = function()
		return M.now
	end,
	time = function()
		return 1700000000 + math.floor(M.now)
	end,
	date = os.date,
}

G.math = mathx
G.table = tablex
G.os = osx
G.task = task
G.Vector3 = Vector3
G.Vector2 = Vector2
G.CFrame = CFrame
G.Color3 = Color3
G.UDim = UDim
G.UDim2 = UDim2
G.NumberRange = NumberRange
G.NumberSequence = NumberSequence
G.NumberSequenceKeypoint = NumberSequenceKeypoint
G.ColorSequence = ColorSequence
G.ColorSequenceKeypoint = ColorSequenceKeypoint
G.TweenInfo = TweenInfo
G.Random = Random
G.Enum = Enum
G.Instance = Instance
G.game = game
G.workspace = Workspace
G.typeof = typeOf
G.tick = function()
	return 1700000000 + M.now
end
G.time = function()
	return M.now
end
G.wait = task.wait
G.warn = function(...)
	local parts = {}
	for i = 1, select("#", ...) do
		parts[i] = tostring((select(i, ...)))
	end
	table.insert(M.warnings, table.concat(parts, " "))
end
G.print = function(...)
	local parts = {}
	for i = 1, select("#", ...) do
		parts[i] = tostring((select(i, ...)))
	end
	table.insert(M.prints, table.concat(parts, " "))
end
G._G = G
M.G = G

---------------------------------------------------------------------------
-- Chargement des scripts depuis src/ (convention Rojo)
---------------------------------------------------------------------------
local moduleCache = { server = {}, client = {} }

local loadChunk
local function makeRequire(side)
	return function(target)
		if not isInstance(target) or data(target).class ~= "ModuleScript" then
			error("require attend un ModuleScript", 2)
		end
		local cache = moduleCache[side]
		if cache[target] ~= nil then
			if cache[target] == "LOADING" then
				error("require circulaire : " .. data(target).name, 2)
			end
			return cache[target]
		end
		cache[target] = "LOADING"
		local chunk = loadChunk(target, side)
		local results = { n = 0 }
		local function capture(...)
			results = { n = select("#", ...), ... }
		end
		capture(chunk())
		if results.n ~= 1 or results[1] == nil then
			cache[target] = nil
			error("Module code did not return exactly one value : " .. data(target).name, 2)
		end
		cache[target] = results[1]
		return results[1]
	end
end

loadChunk = function(inst, side)
	local d = data(inst)
	local src = d.props.Source
	local fn, err = loadstring(src, "@" .. (d.path or d.name))
	if not fn then
		error("Erreur de syntaxe : " .. tostring(err))
	end
	local env = setmetatable({}, { __index = G, __newindex = G })
	rawset(env, "script", inst)
	rawset(env, "require", makeRequire(side))
	setfenv(fn, env)
	return fn
end

function M.mount(files)
	local roots = {
		["ReplicatedStorage"] = ReplicatedStorage,
		["ServerScriptService"] = ServerScriptService,
		["StarterPlayer/StarterPlayerScripts"] = StarterPlayerScripts,
	}
	local function ensureFolder(parent, name)
		local existing = methods.FindFirstChild(parent, name)
		if existing then
			return existing
		end
		local f = newInstance("Folder")
		data(f).name = name
		setParent(f, parent)
		return f
	end
	for _, file in ipairs(files) do
		local rel = file.rel
		local root, rest
		for prefix, inst in pairs(roots) do
			if rel:sub(1, #prefix + 1) == prefix .. "/" then
				root, rest = inst, rel:sub(#prefix + 2)
			end
		end
		if root then
			local segments = {}
			for seg in rest:gmatch("[^/]+") do
				table.insert(segments, seg)
			end
			local parent = root
			for i = 1, #segments - 1 do
				parent = ensureFolder(parent, segments[i])
			end
			local fileName = segments[#segments]
			local class, name
			if fileName:match("%.server%.lua$") then
				class, name = "Script", fileName:gsub("%.server%.lua$", "")
			elseif fileName:match("%.client%.lua$") then
				class, name = "LocalScript", fileName:gsub("%.client%.lua$", "")
			else
				class, name = "ModuleScript", fileName:gsub("%.lua$", "")
			end
			local inst = newInstance(class)
			data(inst).name = name
			data(inst).props.Source = file.src
			data(inst).path = rel
			setParent(inst, parent)
		end
	end
end

function M.runScript(inst, side)
	local fn = loadChunk(inst, side)
	return task.spawn(fn)
end

function M.requireAs(side, inst)
	return makeRequire(side)(inst)
end

---------------------------------------------------------------------------
-- Boucle de simulation
---------------------------------------------------------------------------
function M.step(dt)
	M.now = M.now + dt
	getSignal(RunService, "Stepped"):Fire(M.now, dt)
	getSignal(RunService, "RenderStepped"):Fire(dt)
	getSignal(RunService, "Heartbeat"):Fire(dt)
	local due = {}
	for i = #sleepers, 1, -1 do
		if sleepers[i].wake <= M.now then
			table.insert(due, table.remove(sleepers, i))
		end
	end
	table.sort(due, function(a, b)
		return a.wake < b.wake
	end)
	for _, s in ipairs(due) do
		if s.args then
			drive(s.co, unpack(s.args, 1, s.args.n))
		else
			drive(s.co, M.now - s.start)
		end
	end
end

function M.runUntil(driverCo, maxTime, dt)
	dt = dt or 1 / 30
	while coroutine.status(driverCo) ~= "dead" and M.now < maxTime do
		M.step(dt)
	end
	return coroutine.status(driverCo) == "dead"
end

M.services = services
M.game = game
M.Workspace = Workspace
M.Players = Players
M.data = data
M.getSignal = getSignal
M.Enum = Enum
M.CFrame = CFrame
M.Vector3 = Vector3
M.Color3 = Color3
M.task = task
M.isA = isA
M.InstMT = InstMT

return M
