-- Scénario de test : une partie complète jouée dans le simulateur.
-- Appelé avec (M, FILES, VARIANT). Retourne un rapport texte et le nombre d'échecs.
local M, FILES, VARIANT = ...

local G = M.G
local game = M.game
local data = M.data
local task = M.task
local Vector3, CFrame = M.Vector3, M.CFrame

local results = {}
local failures = 0
local function check(cond, label, detail)
	if cond then
		table.insert(results, "  OK    " .. label)
	else
		failures = failures + 1
		table.insert(results, "  ÉCHEC " .. label .. (detail and ("  -> " .. tostring(detail)) or ""))
	end
end
local function section(name)
	table.insert(results, "== " .. name)
end

M.touchEnabled = VARIANT == "mobile"
M.mount(FILES)

local RS = game:GetService("ReplicatedStorage")
local SSS = game:GetService("ServerScriptService")
local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local PPS = game:GetService("ProximityPromptService")
local workspace = M.Workspace
local SPS = game:GetService("StarterPlayer"):FindFirstChild("StarterPlayerScripts")

local function sreq(inst)
	return M.requireAs("server", inst)
end
local function creq(inst)
	return M.requireAs("client", inst)
end

-- Variantes de configuration (avant le démarrage du serveur)
local MapConfig = sreq(RS.Config.MapConfig)
local EggConfigS = sreq(RS.Config.EggConfig)
local EggConfigC = creq(RS.Config.EggConfig)
local IconConfigS = sreq(RS.Config.IconConfig)
local IconConfigC = creq(RS.Config.IconConfig)
if VARIANT == "styles" then
	MapConfig.TreeStyles = { "A", "B", "C", "D", "E" }
	MapConfig.TrunkStyle = "Twisted"
	EggConfigS.Style = "Faceted"
	EggConfigC.Style = "Faceted"
elseif VARIANT == "external" then
	MapConfig.TrunkStyle = "Smooth"
	EggConfigS.Style = "Blocks"
	EggConfigC.Style = "Blocks"
	-- Modèles importés simulés
	local assets = G.Instance.new("Folder")
	assets.Name = "Assets"
	assets.Parent = RS
	local trees = G.Instance.new("Folder")
	trees.Name = "TreeModels"
	trees.Parent = assets
	local tree = G.Instance.new("Model")
	tree.Name = "ImportedTree"
	local trunk = G.Instance.new("MeshPart")
	trunk.Name = "Trunk"
	trunk.Size = Vector3.new(2, 8, 2)
	trunk.CFrame = CFrame.new(0, 4, 0)
	trunk.Parent = tree
	tree.PrimaryPart = trunk
	tree.Parent = trees
	local eggs = G.Instance.new("Folder")
	eggs.Name = "EggMeshes"
	eggs.Parent = assets
	local mesh = G.Instance.new("MeshPart")
	mesh.Name = "Common"
	mesh.Size = Vector3.new(1, 1.3, 1)
	mesh.Parent = eggs
	local rareModel = G.Instance.new("Model")
	rareModel.Name = "Rare"
	local rp = G.Instance.new("MeshPart")
	rp.Size = Vector3.new(2, 3, 2)
	rp.Parent = rareModel
	rareModel.Parent = eggs
elseif VARIANT == "mobile" then
	EggConfigS.Style = "TwoTone"
	EggConfigC.Style = "TwoTone"
	for k in pairs(IconConfigS.Images) do
		IconConfigS.Images[k] = "rbxassetid://1"
		IconConfigC.Images[k] = "rbxassetid://1"
	end
end

-- Personnage R15 simulé
local function spawnCharacter(player)
	local char = G.Instance.new("Model")
	char.Name = player.Name
	local function part(name, size, cf)
		local p = G.Instance.new("Part")
		p.Name = name
		p.Size = size
		p.CFrame = cf
		p.Parent = char
		return p
	end
	local hrp = part("HumanoidRootPart", Vector3.new(2, 2, 1), CFrame.new(0, 3, 55))
	part("UpperTorso", Vector3.new(2, 1.6, 1), CFrame.new(0, 3.4, 55))
	local upperArm = part("RightUpperArm", Vector3.new(1, 1.2, 1), CFrame.new(1.5, 3.6, 55))
	part("RightLowerArm", Vector3.new(1, 1.2, 1), CFrame.new(1.5, 2.5, 55))
	part("RightHand", Vector3.new(0.8, 0.4, 0.8), CFrame.new(1.5, 1.8, 55))
	local shoulder = G.Instance.new("Motor6D")
	shoulder.Name = "RightShoulder"
	shoulder.C0 = CFrame.new(1, 0.56, 0)
	shoulder.Parent = upperArm
	local humanoid = G.Instance.new("Humanoid")
	humanoid.Parent = char
	char.PrimaryPart = hrp
	char.Parent = workspace
	player.Character = char
	player.CharacterAdded:Fire(char)
	return char
end

local function newPlayer(name, userId, isLocal)
	local p = M.newInstance("Player")
	data(p).name = name
	data(p).props.UserId = userId
	data(p).props.DisplayName = name
	local gui = M.newInstance("PlayerGui")
	data(gui).name = "PlayerGui"
	gui.Parent = p
	if isLocal then
		data(Players).props.LocalPlayer = p
	end
	p.Parent = Players
	Players.PlayerAdded:Fire(p)
	return p
end

local function moveTo(char, position)
	char:PivotTo(CFrame.new(position + Vector3.new(0, 3, 0)))
end

local function countDescendants(root, class)
	local n = 0
	for _, d in ipairs(root:GetDescendants()) do
		if d:IsA(class) then
			n = n + 1
		end
	end
	return n
end

local driver = coroutine.create(function()
	---------------------------------------------------------------- serveur
	section("Démarrage du serveur")
	M.runScript(SSS.Main, "server")
	task.wait(0.5)
	local map = workspace:FindFirstChild("Map")
	check(map ~= nil, "Workspace.Map généré")
	check(RS:FindFirstChild("Remotes") ~= nil, "ReplicatedStorage.Remotes créé")
	local served = false
	for _, line in ipairs(M.prints) do
		if line:find("Serveur prêt") then
			served = true
		end
	end
	check(served, "Message « Serveur prêt » affiché")
	if not map then
		return
	end
	local partCount = countDescendants(map, "BasePart")
	local minParts = VARIANT == "external" and 800 or 1500
	check(partCount > minParts and partCount < 12000, "Nombre de pièces de la map raisonnable", partCount)
	check(#map.Nature:GetChildren() > 100, "Décor généré (arbres, rochers, buissons, fleurs)", #map.Nature:GetChildren())
	check(map:FindFirstChild("Fence") and #map.Fence:GetChildren() > 300, "Barrière autour de la map")
	check(map:FindFirstChild("Clouds") and #map.Clouds:GetChildren() == MapConfig.Clouds.Count, "Nuages créés")
	check(workspace:FindFirstChild("Baseplate") == nil, "Pas de Baseplate")

	-- Géométrie des arbres : troncs verticaux, feuillage au-dessus du sol
	local trunksOk, trunkCount, leavesOk = true, 0, true
	local tilt = MapConfig.TrunkStyle == "Twisted" and 0.75 or 0.97
	for _, tree in ipairs(map.Nature:GetChildren()) do
		if tree.Name == "Tree" then
			for _, p in ipairs(tree:GetDescendants()) do
				if p:IsA("BasePart") then
					if p.Name == "Trunk" and p.Shape == M.Enum.PartType.Cylinder then
						trunkCount = trunkCount + 1
						if math.abs(p.CFrame.RightVector.Y) < tilt then
							trunksOk = false
						end
					end
					if p.Name == "Leaves" and p.Position.Y < 2 then
						leavesOk = false
					end
				end
			end
		end
	end
	if VARIANT ~= "external" then
		check(trunkCount > 0 and trunksOk, "Troncs d'arbres verticaux", trunkCount)
		check(leavesOk, "Feuillage au-dessus du sol")
	else
		local imported = 0
		for _, tree in ipairs(map.Nature:GetChildren()) do
			if tree.Name == "Tree" and tree:FindFirstChild("ImportedTree") then
				imported = imported + 1
			end
		end
		check(imported > 0, "Arbres importés (Assets.TreeModels) utilisés", imported)
	end
	-- Racines : l'extrémité extérieure est plus basse que l'intérieure
	local rootsOk, rootCount = true, 0
	for _, tree in ipairs(map.Nature:GetChildren()) do
		for _, p in ipairs(tree:GetDescendants()) do
			if p.Name == "Root" then
				rootCount = rootCount + 1
				local outward = p.CFrame.LookVector * -1 -- +Z local
				if outward.Y > 0.01 then
					rootsOk = false
				end
			end
		end
	end
	if VARIANT ~= "external" then
		check(rootCount > 0 and rootsOk, "Racines qui descendent vers l'extérieur", rootCount)
	end
	-- Barrière dans les limites du sol
	local fenceOk = true
	for _, p in ipairs(map.Fence:GetChildren()) do
		local pos = p.Position
		if math.abs(pos.X) > 171 or pos.Z > 121 or pos.Z < -421 then
			fenceOk = false
		end
	end
	check(fenceOk, "Barrière à l'intérieur du sol")

	-- Slimes
	task.wait(1)
	local slimes = workspace.Slimes:GetChildren()
	local SlimeConfig = sreq(RS.Config.SlimeConfig)
	local expected = 0
	for _, def in ipairs(SlimeConfig.List) do
		expected = expected + def.Count
	end
	check(#slimes == expected, "Tous les slimes sont apparus", #slimes .. "/" .. expected)
	local eyesOk = true
	for _, s in ipairs(slimes) do
		local body = s.PrimaryPart
		for _, p in ipairs(s:GetChildren()) do
			if p.Name == "Eye" then
				local rel = body.CFrame:ToObjectSpace(p.CFrame).Position
				if rel.Z > -0.05 then
					eyesOk = false
				end
			end
		end
	end
	check(eyesOk, "Yeux des slimes sur la face avant")

	---------------------------------------------------------------- joueur
	section("Arrivée du joueur")
	local player = newPlayer("Testeur", 1, true)
	M.runScript(SPS.ClientMain, "client")
	local char = spawnCharacter(player)
	task.wait(2)
	check(player:FindFirstChild("leaderstats") ~= nil, "leaderstats créés")
	local ClientState = creq(SPS.Controllers.ClientState)
	local function req(action, payload)
		task.wait(0.06)
		return ClientState.Request(action, payload)
	end
	check(ClientState.Profile ~= nil, "Profil reçu par le client")
	local sword = char:FindFirstChild("Sword")
	check(sword ~= nil, "Épée dans la main")
	if sword then
		local grip = sword.Handle:FindFirstChild("Grip")
		check(grip ~= nil and grip.Part0 == char.RightHand, "Épée soudée à la main droite")
		local up = grip.C0.UpVector
		check(up.Z < -0.99, "Lame orientée vers l'avant de la main", tostring(up))
		check(sword.Blade:FindFirstChild("Trail") ~= nil, "Traînée sur la lame")
	end
	local gui = player.PlayerGui:FindFirstChild("MainGui")
	check(gui ~= nil, "Interface MainGui créée")
	if gui then
		for _, name in ipairs({ "Bag", "Shop", "Index", "Ranks" }) do
			check(gui.LeftMenu:FindFirstChild(name) ~= nil, "Bouton " .. name)
		end
		local top = gui.TopBar:GetChildren()
		check(#top >= 2, "Boutons Home et Sell")
	end
	local welcomed = false
	-- Remplacement de la main : l'épée se ressoude
	local oldHand = char.RightHand
	oldHand:Destroy()
	local newHand = G.Instance.new("Part")
	newHand.Name = "RightHand"
	newHand.CFrame = CFrame.new(1.5, 1.8, 55)
	newHand.Parent = char
	task.wait(0.5)
	local resword = char:FindFirstChild("Sword")
	check(resword and resword.Handle.Grip.Part0 == newHand, "Épée ressoudée après remplacement de la main")

	---------------------------------------------------------------- combat
	section("Combat à l'épée")
	local DataService = sreq(SSS.Services.DataService)
	local profile = DataService.Get(player)
	check(profile ~= nil and profile.Cash == 0, "Profil serveur à 0 $")
	local function nearestSlime(id)
		local best, bestD
		for _, s in ipairs(workspace.Slimes:GetChildren()) do
			if s:GetAttribute("SlimeId") == id and s:GetAttribute("Alive") then
				local d = (s.PrimaryPart.Position - char.HumanoidRootPart.Position).Magnitude
				if not bestD or d < bestD then
					best, bestD = s, d
				end
			end
		end
		return best
	end
	local mouse = { UserInputType = M.Enum.UserInputType.MouseButton1, KeyCode = M.Enum.KeyCode.Unknown }
	local attacked = 0
	local clientVFX = 0
	RS.Remotes.AttackVFX.OnClientEvent:Connect(function()
		clientVFX = clientVFX + 1
	end)
	UIS.InputBegan:Fire(mouse, false)
	local deadline = M.now + 25
	while M.now < deadline and profile.Kills < 3 do
		local target = nearestSlime("Weak")
		if target then
			moveTo(char, target.PrimaryPart.Position + Vector3.new(0, 0, 4))
		end
		task.wait(0.1)
		attacked = attacked + 1
	end
	UIS.InputEnded:Fire(mouse, false)
	check(profile.Kills >= 3, "3 slimes faibles tués à l'épée de départ", profile.Kills)
	check(profile.Cash >= 9, "Argent gagné", profile.Cash)
	check(profile.TotalEarned == profile.Cash, "Argent compté pour le rang")
	check(clientVFX > 0, "Effets de coup reçus par le client", clientVFX)
	task.wait(0.2)
	check(ClientState.Profile.Cash == profile.Cash, "Argent affiché côté client à jour")
	local cashText = gui and gui.CashRow:FindFirstChildWhichIsA("TextLabel")
	-- Cadence serveur : spam d'attaques ignoré
	local before = profile.Kills
	local target = nearestSlime("Basic")
	moveTo(char, target.PrimaryPart.Position + Vector3.new(0, 0, 4))
	local hp0 = target:GetAttribute("Health")
	for _ = 1, 20 do
		RS.Remotes.Attack:FireServer(target)
	end
	local hp1 = target:GetAttribute("Health")
	local CombatMath = sreq(RS.Shared.CombatMath)
	local dmg = CombatMath.GetSwordAttack(profile)
	check(hp0 - hp1 <= dmg + 1e-6, "Cadence vérifiée par le serveur (20 coups instantanés = 1 coup)", hp0 - hp1)
	-- Portée : coup de loin ignoré
	task.wait(1)
	moveTo(char, target.PrimaryPart.Position + Vector3.new(0, 0, 60))
	local hp2 = target:GetAttribute("Health")
	RS.Remotes.Attack:FireServer(target)
	check(target:GetAttribute("Health") == hp2, "Portée vérifiée par le serveur (coup de loin ignoré)")
	-- Valeur forgée par le client
	RS.Remotes.Attack:FireServer({ fake = true })
	RS.Remotes.Attack:FireServer(nil)
	check(true, "Attaques avec des arguments invalides sans erreur")

	-- Respawn des slimes
	task.wait(6)
	local weak = 0
	for _, s in ipairs(workspace.Slimes:GetChildren()) do
		if s:GetAttribute("SlimeId") == "Weak" then
			weak = weak + 1
		end
	end
	check(weak == 5, "Slimes faibles réapparus", weak)

	---------------------------------------------------------------- tapis
	section("Tapis roulant et achat d'œuf")
	local PlayerService = sreq(SSS.Services.PlayerService)
	local ConveyorService = sreq(SSS.Services.ConveyorService)
	PlayerService.AddCash(player, 500000, false)
	task.wait(4)
	local eggs = workspace.ConveyorEggs:GetChildren()
	check(#eggs > 0, "Des œufs sont sur le tapis", #eggs)
	local egg = eggs[1]
	local p1 = egg.PrimaryPart.Position
	task.wait(1)
	local p2 = egg.Parent and egg.PrimaryPart.Position
	check(p2 and p2.X > p1.X, "Les œufs avancent sur le tapis (client)")
	local label = egg.PrimaryPart:FindFirstChild("Label")
	check(label ~= nil, "Étiquette nom / rareté / prix au-dessus de l'œuf")
	-- Achat de loin : refusé
	egg = workspace.ConveyorEggs:GetChildren()[1]
	moveTo(char, ConveyorService.GetEggPosition(egg) + Vector3.new(0, 0, 40))
	PPS.PromptTriggered:Fire(egg.PrimaryPart.ProximityPrompt, player)
	task.wait(0.2)
	check(#profile.Eggs == 0 and egg.Parent ~= nil and egg:GetAttribute("Sold") == false, "Achat de trop loin refusé")
	-- Achat de près : accepté
	local cashBefore = profile.Cash
	local price = egg:GetAttribute("Price")
	moveTo(char, ConveyorService.GetEggPosition(egg) + Vector3.new(0, 0, 6))
	PPS.PromptTriggered:Fire(egg.PrimaryPart.ProximityPrompt, player)
	task.wait(0.3)
	check(#profile.Eggs == 1, "Œuf acheté depuis le tapis")
	check(egg.Parent == nil, "Œuf retiré du tapis")
	check(profile.Cash == cashBefore - price, "Prix débité", cashBefore - profile.Cash)
	check(#profile.Equipped == 1, "Œuf équipé automatiquement")
	local companions = workspace.Companions:FindFirstChild(player.Name)
	check(companions and #companions:GetChildren() == 1, "Compagnon créé")
	task.wait(1)
	local comp = companions and companions:GetChildren()[1]
	if comp then
		local d = (comp:GetPivot().Position - char.HumanoidRootPart.Position).Magnitude
		check(d < 8, "Le compagnon suit le joueur", d)
	end
	-- Œuf disparu en bout de tapis
	local travel = (sreq(RS.Config.GameConfig).Conveyor.Length - 4) / sreq(RS.Config.GameConfig).Conveyor.Speed
	local oldest = workspace.ConveyorEggs:GetChildren()[1]
	task.wait(travel + 1)
	check(oldest.Parent == nil, "Les œufs non achetés disparaissent au bout du tapis")

	---------------------------------------------------------------- compagnons au combat
	section("Œufs compagnons au combat")
	local compHits = 0
	RS.Remotes.CompanionAttack.OnClientEvent:Connect(function()
		compHits = compHits + 1
	end)
	local InventoryService = sreq(SSS.Services.InventoryService)
	local EggConfig = sreq(RS.Config.EggConfig)
	for _, r in ipairs(EggConfig.Rarities) do
		for _, v in ipairs(EggConfig.Variants) do
			InventoryService.AddEgg(player, r.Id, v.Id)
		end
	end
	check(#profile.Eggs == 19, "18 combinaisons d'œufs ajoutées", #profile.Eggs)
	local idxKeys = 0
	for _ in pairs(profile.Discovered) do
		idxKeys = idxKeys + 1
	end
	check(idxKeys == 18, "Index : 18 œufs découverts", idxKeys)
	local r = req("EquipBest")
	check(r.ok, "Équiper les meilleurs", r.message)
	check(#profile.Equipped == 3, "Limite de 3 œufs au rang de départ", #profile.Equipped)
	local bestDps = CombatMath.GetEggsDPS(profile)
	check(bestDps >= 450 * 2.5, "Les meilleurs œufs sont équipés", bestDps)
	target = nearestSlime("Hard")
	UIS.InputBegan:Fire(mouse, false)
	deadline = M.now + 6
	while M.now < deadline do
		local t = nearestSlime("Hard")
		if t then
			moveTo(char, t.PrimaryPart.Position + Vector3.new(0, 0, 5))
		end
		task.wait(0.1)
	end
	UIS.InputEnded:Fire(mouse, false)
	check(compHits > 0, "Les œufs attaquent automatiquement", compHits)
	-- Les œufs arrêtent d'attaquer hors combat
	task.wait(9)
	local hitsAfter = compHits
	task.wait(2)
	check(compHits == hitsAfter, "Les œufs n'attaquent plus hors combat")

	---------------------------------------------------------------- boutique
	section("Boutique, effets, inventaire, vente")
	r = req("BuySword", { id = "Iron" })
	check(r.ok, "Achat épée en fer", r.message)
	r = req("BuySword", { id = "Iron" })
	check(not r.ok, "Pas de double achat d'épée")
	check(char.Sword:GetAttribute("SwordId") == "Iron", "Épée en fer en main")
	r = req("EquipSword", { id = "Wood" })
	check(r.ok and char.Sword:GetAttribute("SwordId") == "Wood", "Rééquiper l'épée en bois")
	r = req("EquipSword", { id = "Mythic" })
	check(not r.ok, "Refus d'équiper une épée non possédée")
	r = req("BuySword", { id = "Nope" })
	check(not r.ok, "Épée inconnue refusée")
	local EffectConfig = sreq(RS.Config.EffectConfig)
	for _, e in ipairs(EffectConfig.List) do
		r = req("BuyEffect", { id = e.Id })
		check(r.ok, "Achat effet " .. e.Id, r.message)
		task.wait(0.06)
	end
	check(profile.EquippedEffect == "Rainbow", "Dernier effet acheté équipé")
	r = req("EquipEffect", { id = "" })
	check(r.ok and profile.EquippedEffect == "", "Retirer l'effet")
	r = req("EquipEffect", { id = "Fire" })
	check(r.ok and char.Sword:GetAttribute("Effect") == "Fire", "Équiper l'effet feu")
	-- Pas assez d'argent
	profile.Cash = 0
	r = req("BuySword", { id = "Mythic" })
	check(not r.ok and profile.Cash == 0, "Achat refusé sans argent")
	PlayerService.AddCash(player, 1000000, false)
	task.wait(0.1)
	-- Inventaire
	local unequipped
	for _, item in ipairs(profile.Eggs) do
		if not G.table.find(profile.Equipped, item.Id) then
			unequipped = item
			break
		end
	end
	r = req("EquipEgg", { id = unequipped.Id })
	check(not r.ok, "4e œuf refusé (limite)")
	r = req("UnequipEgg", { id = profile.Equipped[1] })
	check(r.ok and #profile.Equipped == 2, "Retirer un œuf")
	r = req("EquipEgg", { id = unequipped.Id })
	task.wait(0.06)
	check(r.ok and #profile.Equipped == 3, "Équiper un œuf")
	local cash0 = profile.Cash
	r = req("SellEgg", { id = unequipped.Id })
	task.wait(0.06)
	check(r.ok and profile.Cash > cash0 and #profile.Equipped == 2, "Vendre un œuf équipé (retiré de l'équipe)")
	r = req("SellUnequipped")
	task.wait(0.06)
	check(r.ok and #profile.Eggs == #profile.Equipped, "Vendre tous les non équipés", #profile.Eggs)
	r = req("SellEgg", { id = "e99999" })
	check(not r.ok, "Vente d'un œuf inexistant refusée")
	r = req("GoHome")
	check(r.ok and (char.HumanoidRootPart.Position - Vector3.new(0, 3, 55)).Magnitude < 1, "Home ramène au spawn")

	---------------------------------------------------------------- rangs
	section("Rangs et paliers de DPS")
	PlayerService.AddCash(player, 6000000, true)
	task.wait(0.1)
	check(player:GetAttribute("Rank") == 6, "Rang maximum atteint", player:GetAttribute("Rank"))
	for _, rr in ipairs(EggConfig.Rarities) do
		InventoryService.AddEgg(player, rr.Id, "Gold")
	end
	r = req("EquipBest")
	task.wait(0.06)
	check(#profile.Equipped == 6, "6 œufs équipés au rang Mythe", #profile.Equipped)
	check(#companions:GetChildren() == 6, "6 compagnons", #companions:GetChildren())
	req("BuySword", { id = "Mythic" })
	task.wait(0.06)
	local _, interval, tier = CombatMath.GetSwordAttack(profile)
	check(tier >= 5 and interval == CombatMath.Tiers[tier].Interval and interval >= 0.22, "Palier élevé et cadence plafonnée", tier .. " / " .. interval)
	local dmgPerHit = CombatMath.GetSwordAttack(profile)
	check(math.abs(dmgPerHit - 1800 * interval) < 1e-6, "Dégâts par coup = DPS épée × intervalle")

	---------------------------------------------------------------- interface
	section("Interface : tous les panneaux")
	local UIController = creq(SPS.Controllers.UIController)
	local function clickAll(root, texts)
		local clicked = 0
		for _, d in ipairs(root:GetDescendants()) do
			if d:IsA("TextButton") then
				for _, t in ipairs(texts) do
					if d.Text:find(t, 1, true) then
						d.MouseButton1Click:Fire()
						clicked = clicked + 1
						task.wait(0.06)
						break
					end
				end
			end
		end
		return clicked
	end
	for _, panelName in ipairs({ "Bag", "Shop", "Sell", "Index", "Ranks" }) do
		UIController.OpenPanel(panelName)
		task.wait(0.1)
		check(gui.Panel.Visible == true, "Panneau " .. panelName .. " ouvert")
	end
	UIController.OpenPanel("Bag")
	task.wait(0.1)
	check(clickAll(gui.Panel, { "Retirer" }) > 0, "Bag : bouton Retirer")
	clickAll(gui.Panel, { "Équiper les meilleurs" })
	clickAll(gui.Panel, { "Effets" })
	task.wait(0.1)
	clickAll(gui.Panel, { "Aperçu" })
	clickAll(gui.Panel, { "Retirer" })
	clickAll(gui.Panel, { "Équiper" })
	UIController.OpenPanel("Shop")
	task.wait(0.1)
	clickAll(gui.Panel, { "Acheter", "Équiper" })
	clickAll(gui.Panel, { "Effets" })
	task.wait(0.1)
	clickAll(gui.Panel, { "Aperçu" })
	task.wait(2.5)
	UIController.OpenPanel("Sell")
	task.wait(0.1)
	local sellButtons = clickAll(gui.Panel, { "Vendre " })
	check(gui:FindFirstChild("Confirm") ~= nil or sellButtons == 0, "Confirmation avant la vente")
	local confirmBox = gui:FindFirstChild("Confirm")
	if confirmBox then
		local n0 = #profile.Eggs
		clickAll(confirmBox, { "Oui" })
		task.wait(0.2)
		check(#profile.Eggs < n0, "Vente confirmée avec Oui")
	end
	for _, c in ipairs(gui:GetChildren()) do
		if c.Name == "Confirm" then
			clickAll(c, { "Non" })
		end
	end
	UIController.ClosePanel()
	check(gui.Panel.Visible == false, "Panneau fermé")
	clickAll(gui.TopBar, { "Home", "Sell", "" })
	task.wait(0.1)
	UIController.ClosePanel()
	for _, b in ipairs(gui.LeftMenu:GetChildren()) do
		b.MouseButton1Click:Fire()
		task.wait(0.06)
	end
	UIController.ClosePanel()
	-- Viewport changé (rotation d'écran)
	workspace.CurrentCamera.ViewportSize = G.Vector2.new(800, 400)
	check(gui:FindFirstChildOfClass("UIScale").Scale > 0, "Mise à l'échelle de l'interface")
	if VARIANT == "mobile" then
		local attackBtn
		for _, d in ipairs(gui:GetChildren()) do
			if d:IsA("TextButton") and (d.Text:find("ATTAQUE") or d:FindFirstChild("Icon_Attack")) then
				attackBtn = d
			end
		end
		check(attackBtn ~= nil, "Bouton ATTAQUE tactile")
		if attackBtn then
			local touch = { UserInputType = M.Enum.UserInputType.Touch, KeyCode = M.Enum.KeyCode.Unknown }
			local killsBefore = profile.Kills
			attackBtn.InputBegan:Fire(touch)
			deadline = M.now + 6
			while M.now < deadline do
				local t = nearestSlime("Weak")
				if t then
					moveTo(char, t.PrimaryPart.Position + Vector3.new(0, 0, 4))
				end
				task.wait(0.1)
			end
			UIS.InputEnded:Fire(touch, false) -- doigt levé hors du bouton
			check(profile.Kills > killsBefore, "Attaque au bouton tactile")
			local k = profile.Kills
			task.wait(3)
			check(profile.Kills == k, "Attaque arrêtée quand le doigt glisse hors du bouton")
		end
	end

	---------------------------------------------------------------- multijoueur
	section("Multijoueur")
	local player2 = newPlayer("Second", 2, false)
	local char2 = spawnCharacter(player2)
	task.wait(1.5)
	local profile2 = DataService.Get(player2)
	check(profile2 ~= nil, "Deuxième joueur chargé")
	local SlimeService = sreq(SSS.Services.SlimeService)
	local boss = nearestSlime("Boss")
	local bossState = SlimeService.GetState(boss)
	local c1, c2 = profile.Cash, profile2.Cash
	local e1 = profile.TotalEarned
	SlimeService.ApplyDamage(bossState, player, 187500)
	SlimeService.ApplyDamage(bossState, player2, 62500)
	check(bossState.Alive == false, "Boss tué")
	check(profile.TotalEarned - e1 == 11250 and profile2.Cash - c2 == 3750, "Récompense partagée selon les dégâts (75 % / 25 %)", (profile.TotalEarned - e1) .. " / " .. (profile2.Cash - c2))
	local again = SlimeService.ApplyDamage(bossState, player2, 1000)
	check(again == false and profile2.Cash - c2 == 3750, "Une mort ne paie qu'une fois")
	-- Course à l'achat d'un même œuf
	PlayerService.AddCash(player2, 1000000, false)
	task.wait(3)
	local raceEgg = workspace.ConveyorEggs:GetChildren()[1]
	local eggPos = ConveyorService.GetEggPosition(raceEgg)
	moveTo(char, eggPos + Vector3.new(0, 0, 5))
	moveTo(char2, eggPos + Vector3.new(0, 0, -5))
	local n1, n2 = #profile.Eggs, #profile2.Eggs
	local ra = M.invokeAs(RS.Remotes.Request, player, "BuyEgg", { egg = raceEgg })
	local rb = M.invokeAs(RS.Remotes.Request, player2, "BuyEgg", { egg = raceEgg })
	local bought = (#profile.Eggs - n1) + (#profile2.Eggs - n2)
	check(bought == 1 and ra.ok ~= rb.ok, "Un même œuf n'est acheté qu'une fois", bought)
	-- Requêtes forgées
	local bad = M.invokeAs(RS.Remotes.Request, player2, "BuyEgg", { egg = workspace })
	check(not bad.ok, "Achat avec un objet invalide refusé")
	bad = M.invokeAs(RS.Remotes.Request, player2, 42, nil)
	check(not bad.ok, "Requête invalide refusée")
	bad = M.invokeAs(RS.Remotes.Request, player2, "AddCash", { amount = 1e9 })
	check(not bad.ok, "Action inconnue refusée")

	---------------------------------------------------------------- sauvegarde
	section("Sauvegarde")
	local storeName = sreq(RS.Config.GameConfig).Data.StoreName
	Players.PlayerRemoving:Fire(player2)
	player2.Parent = nil
	task.wait(0.5)
	local saved = M.stores[storeName] and M.stores[storeName]["player_2"]
	check(saved ~= nil and saved.Cash == profile2.Cash, "Sauvegarde à la déconnexion")
	local savedEggs = saved and #saved.Eggs or 0
	local player2b = newPlayer("Second", 2, false)
	task.wait(1)
	local profile2b = DataService.Get(player2b)
	check(profile2b and profile2b.Cash == saved.Cash and #profile2b.Eggs == savedEggs, "Données rechargées à la reconnexion")
	-- Échec du DataStore
	M.dataStoreFail = true
	local player3 = newPlayer("Troisieme", 3, false)
	task.wait(8)
	check(DataService.Get(player3) ~= nil and not DataService.IsLoaded(player3), "Chargement en échec : profil temporaire")
	check(DataService.Save(player3) == false, "Sauvegarde désactivée après un échec de chargement")
	M.dataStoreFail = false
	-- Fermeture du serveur
	for _, fn in ipairs(M.bindToClose) do
		M.task.spawn(fn)
	end
	task.wait(1)
	local s1 = M.stores[storeName]["player_1"]
	check(s1 ~= nil and s1.Cash == profile.Cash and s1.EquippedSword == profile.EquippedSword, "Sauvegarde à la fermeture du serveur")
	check(s1 and s1.EquippedEffect == profile.EquippedEffect and #s1.Effects == 6, "Effets sauvegardés")

	---------------------------------------------------------------- réapparition
	section("Réapparition du personnage")
	char:Destroy()
	local char1b = spawnCharacter(player)
	task.wait(1)
	check(char1b:FindFirstChild("Sword") ~= nil, "Épée rendue après réapparition")

	---------------------------------------------------------------- œufs : géométrie
	section("Modèles d'œufs (" .. EggConfig.Style .. ")")
	local EggBuilder = sreq(RS.Shared.EggBuilder)
	local maxDist = 0
	for _, rr in ipairs(EggConfig.Rarities) do
		for _, v in ipairs(EggConfig.Variants) do
			local m = EggBuilder.Build(rr.Id, v.Id, 1)
			for _, p in ipairs(m:GetDescendants()) do
				if p:IsA("BasePart") and p.Name ~= "Aura" then
					maxDist = math.max(maxDist, p.Position.Magnitude)
				end
			end
			m:Destroy()
		end
	end
	check(maxDist < 2.6, "Toutes les pièces des œufs restent autour de l'œuf", maxDist)
	if VARIANT == "external" then
		local m = EggBuilder.Build("Common", "Normal", 1)
		local shell = m:FindFirstChild("Shell")
		check(shell and shell:IsA("MeshPart") and math.abs(shell.Size.Y - EggBuilder.GetHeight(1)) < 1e-6, "Mesh d'œuf importé mis à l'échelle")
		local m2 = EggBuilder.Build("Rare", "Normal", 1)
		check(m2:FindFirstChild("Shell") ~= nil, "Modèle d'œuf importé utilisé")
	end

	task.wait(1)
	results.done = true
end)

M.drive(driver)
local finished = M.runUntil(driver, 600, 1 / 30)
if not finished then
	failures = failures + 1
	table.insert(results, "  ÉCHEC le scénario ne s'est pas terminé (temps virtuel " .. string.format("%.1f", M.now) .. " s)")
end
-- Erreurs Lua remontées par les scripts du jeu
for _, e in ipairs(M.errors) do
	failures = failures + 1
	table.insert(results, "  ERREUR " .. e)
end
local warnCount = 0
for _, w in ipairs(M.warnings) do
	warnCount = warnCount + 1
	if warnCount <= 15 then
		table.insert(results, "  avertissement : " .. w)
	end
end
table.insert(results, string.format("-- %d échec(s), %d avertissement(s), temps virtuel %.0f s", failures, #M.warnings, M.now))
return table.concat(results, "\n"), failures
