-- /////////////////////////////////
-- Wondrous Goody Huts by Sailor Cat
-- (u_x)/ valkrana.moe
local WGH = {};
local wgh_debug = false;
-- /////////////////////////////////
-- Support Functions
-- /////////////////////////////////
local function WGHLog(...)
    if not wgh_debug then return end
    local args = {...}
    local n = select('#', ...)
    for i = 1, n do args[i] = tostring(args[i]) end
    print(table.concat(args, " ", 1, n))
end

print("Wondrous Goody Huts loading in ARGH compatibility mode.");
-- BEGIN ARGH functions by wltk. Only here for the sake of compatibility.
GoodyHutHelper = {};

local m_PendingGoodyHut = nil;

GoodyHutHelper.GetPending = function()
    return m_PendingGoodyHut;
end

GoodyHutHelper.Reset = function()
    m_PendingGoodyHut = nil;
end
ExposedMembers.ARGH = ExposedMembers.ARGH or {};
ExposedMembers.ARGH.GoodyHutHelper = GoodyHutHelper;

function OnUnitTriggerGoodyHut(playerId:number, unitId:number, goodyHutType:number)
    local unit:object = UnitManager.GetUnit(playerId, unitId);
    if unit ~= nil then
        local row = GameInfo.GoodyHutSubTypes[goodyHutType];
        if row ~= nil then
			if row.SubType ~= "GOODYHUT_SAILOR_WONDROUS" then
				m_PendingGoodyHut = {
					Time = Automation.GetTime(),
					PlayerId = playerId,
					PlotX = unit:GetX(),
					PlotY = unit:GetY(),
					SubType = row.SubTypeGoodyHut,
					Wondrous = nil
				};
			end
        end
    end
end

function ARGH_Initialize()
    GameEvents.UnitTriggerGoodyHut.Add(OnUnitTriggerGoodyHut);
end
ARGH_Initialize();
-- END ARGH
-- Gather a city's valid resource tiles.
-- No longer considers features. Reduced guardrails in pursuit of smoother code.
-- Now, only considers the capital city for resources.
-- Passable and no nat wonder, improvement, or district.
-- Resources: No mountain, resource, nat wonder, non-city district.
local function WGH_IsValidPlot(plot, is_resources)
	if not plot:IsNaturalWonder() then
		if (not is_resources and not plot:IsImpassable() and plot:GetImprovementType() == -1 and plot:GetDistrictType() == -1)
		or (is_resources and not plot:IsMountain() and plot:GetResourceType() == -1 and ((plot:GetDistrictType() == -1) or (plot:IsCity()))) then
			return true;
		end
	end
	return false;
end

function WGH_CityPlots(player, city, is_resources)
	local radius = 5;
	local temp = {};
	local i = 1;
	if city then
		local x, y = city:GetX(), city:GetY();
		for dx = (radius * -1), radius do
			for dy = (radius * -1), radius do
				local plot = Map.GetPlotXY(x, y, dx, dy, radius);
				if plot and (plot:GetOwner() == player) and (city == Cities.GetPlotPurchaseCity(plot:GetIndex())) then	-- Belongs to city.
					WGHLog("[WGH_CityPlots] Checking:", plot);
					if WGH_IsValidPlot(plot, is_resources) then
						temp[i] = plot;
						i = i + 1;
					end
				end
			end
		end
	end
	return temp;
end
-- /////////////////////////////////
-- Hut Functions
-- /////////////////////////////////
-- // RANDOM RESOURCE
-- Changed to only check whether a resource is valid on a particular tile's terrain. Cutting out much of the chaff here.
WGH.Resources = {};
WGH.Terrain_Resources = {};
for _, row in ipairs(DB.Query("SELECT * FROM Resources WHERE (Frequency > 0 OR SeaFrequency > 0) AND (ResourceType IN (SELECT ResourceType from Resource_ValidTerrains))")) do
	local tech_era, tech_index = nil, nil;
	if row.PrereqTech then
		tech_era = GameInfo.Eras[GameInfo.Technologies[row.PrereqTech].EraType].Index;
		tech_index = GameInfo.Technologies[row.PrereqTech].Index;
	end
	local row_index = GameInfo.Resources[row.ResourceType].Index;
    WGH.Resources[row.ResourceType] = {Index = row_index, PrereqTech = row.PrereqTech, TechIndex = tech_index, TechEra = tech_era};
	WGHLog("[WGH.Resources]", row.ResourceType, row_index, row.PrereqTech, TechIndex, TechEra);
end
for _, row in ipairs(DB.Query("SELECT * FROM Resource_ValidTerrains")) do
	if not WGH.Terrain_Resources[row.TerrainType] then
		WGH.Terrain_Resources[row.TerrainType] = {};
	end
	table.insert(WGH.Terrain_Resources[row.TerrainType], WGH.Resources[row.ResourceType]);
end

function WGH_Resource(playerID)
    local player = Players[playerID];
    local capital = player:GetCities():GetCapitalCity();
    local player_techs = player:GetTechs();
    local tValidTiles = {};
    if capital then
		-- Gather valid capital plots.
		tValidTiles = WGH_CityPlots(playerID, capital, true);
		WGHLog("[WGH_Resource] Running. tValidTiles:", next(tValidTiles));
		if next(tValidTiles) ~= nil then
			for i, tile in ipairs(tValidTiles) do
				-- Rather than roll tile, cycle through valid resourceless tiles until we find one with
				-- valid resources, limiting GetRandNum to random resources.
				local terrain = GameInfo.Terrains[tile:GetTerrainType()].TerrainType
				if next(WGH.Terrain_Resources[terrain]) ~= nil then
					WGHLog("[WGH_Resource] Terrain_Resources", next(WGH.Terrain_Resources[terrain]))
					local roll = #WGH.Terrain_Resources[terrain] < 2 and 1 or Game.GetRandNum(#WGH.Terrain_Resources[terrain], "WGH Resource Roller") + 1;
					ResourceBuilder.SetResourceType(tile, WGH.Terrain_Resources[terrain][roll].Index, 1);
					return true, WGH.Terrain_Resources[terrain][roll].Name;
				end
			end
		end
		return false;
    else return false;
    end
end

-- // RANDOM UNIT
-- Unique units, hopefully avoiding heroes and great people. Air domain needlessly complicated.
-- This is used as a fallback in the event that any of the other wondrous types return false.
WGH.UU = {};
for _, row in ipairs(DB.Query("SELECT * FROM Units WHERE Domain != 'DOMAIN_AIR' AND ReligiousStrength = 0 AND TraitType NOT NULL AND CanRetreatWhenCaptured = 0 AND UnitType NOT LIKE 'UNIT_HERO%' AND UnitType NOT IN ('UNIT_BARBARIAN_RAIDER', 'UNIT_BARBARIAN_HORSEMAN')")) do
	local eraC, eraT = nil, nil;
	if row.PrereqTech then
		eraT = GameInfo.Eras[GameInfo.Technologies[row.PrereqTech].EraType].Index;
	elseif row.PrereqCivic then
		eraC = GameInfo.Eras[GameInfo.Civics[row.PrereqCivic].EraType].Index;
	end
    table.insert(WGH.UU, {Name = row.Name, PrereqTech = row.PrereqTech, PrereqCivic = row.PrereqCivic, UnitType = row.UnitType, Domain = row.Domain, CivicEra = eraC, TechEra = eraT});
	WGHLog("[WGH.UU]", row.UnitType, row.PrereqTech, row.PrereqCivic, row.Domain, eraC, eraT);
end

function WGH_Unit(playerID, iX, iY)
    local player = Players[playerID];
    local player_era = player:GetEras():GetEra();
    local capital = player:GetCities():GetCapitalCity();
    -- Dowsing for water...
    local tWaters = {};
    local bWaters = false;
	local capX, capY = nil, nil;
	if capital then
		capX, capY = capital:GetX(), capital:GetY();
		local radius = 5;
		local i = 1;
		for dx = (radius * -1), radius do
			for dy = (radius * -1), radius do
				local plot = Map.GetPlotXY(capX, capY, dx, dy, radius);
				if plot and ((plot:GetOwner() == player) or (plot:GetOwner() == -1)) then -- Is either neutral or belongs to player.
					if GameInfo.Terrains[plot:GetTerrainType()].TerrainType == "TERRAIN_COAST" and not plot:IsLake() then -- Coast and not lake.
						tWaters[i] = plot;
						i = i + 1;
					end
				end
			end
		end
	end
    if next(tWaters) ~= nil then
        bWaters = true;
    end
    -- Unit collection has been changed to use units from the current era,
    -- but no longer require the player have the prerequisite tech or civic.
    local tValidUnits = {};
	local i = 1;
    for _, unit in ipairs(WGH.UU) do
        if ((player_era == 0 and (unit.PrereqTech == nil and unit.PrereqCivic == nil)) or ((player_era == unit.CivicEra) or (player_era == unit.TechEra))) then
            if bWaters then
				tValidUnits[i] = unit;
				i = i + 1;
            elseif unit.Domain == "DOMAIN_LAND" then
                tValidUnits[i] = unit;
				i = i + 1;
            end
        end
    end
    if next(tValidUnits) ~= nil then
        -- Roll unit type.
        local roll = #tValidUnits < 2 and 1 or Game.GetRandNum(#tValidUnits, "WGH Unique Unit") + 1;
		if tValidUnits[roll] then
			local u = tValidUnits[roll];
			if u.Domain == 'DOMAIN_SEA' then -- Sea spawn.
				local spawnX, spawnY = tWaters[1]:GetX(), tWaters[1]:GetY();
				UnitManager.InitUnit(playerID, u.UnitType, spawnX, spawnY);
				WGHLog("[WGH_Unit] UU:", u.UnitType);
				return true, u.Name;
			else  -- Land spawn.
				if capital then
					UnitManager.InitUnit(playerID, u.UnitType, capX, capY);
				else
					UnitManager.InitUnit(playerID, u.UnitType, iX, iY);
				end
				WGHLog("[WGH_Unit] UU:", u.UnitType);
				return true, u.Name;
			end
        end
    else return false;
    end
end

-- // RANDOM IMPROVEMENT
-- Filtering out some unwanted improvements. First list includes those that don't display,
-- second accounts for those granted by modifier outside techs. Now using era as in unique
-- units, and opting for uniques only.
WGH.UI = {};
for _, row in ipairs(DB.Query("SELECT * FROM Improvements WHERE RemoveOnEntry = 0 AND TraitType NOT NULL AND ImprovementType NOT IN ('IMPROVEMENT_BARBARIAN_CAMP', 'IMPROVEMENT_GOLF_COURSE', 'IMPROVEMENT_MEKEWAP', 'IMPROVEMENT_KAMPUNG', 'IMPROVEMENT_PAIRIDAEZA', 'IMPROVEMENT_POLDER', 'IMPROVEMENT_PYRAMID', 'IMPROVEMENT_FEITORIA') AND ImprovementType NOT IN (SELECT Value FROM ModifierArguments WHERE ModifierId IN (SELECT ModifierId FROM Modifiers WHERE ModifierType = 'MODIFIER_CITY_ADJUST_ALLOWED_IMPROVEMENT'))")) do
	local row_index = GameInfo.Improvements[row.ImprovementType].Index;
    table.insert(WGH.UI, {Index = row_index, ImprovementType = row.ImprovementType, PrereqCivic = row.PrereqCivic, PrereqTech = row.PrereqTech, Name = row.Name});
	WGHLog("[WGH.UI]", row_index, row.ImprovementType, row.PrereqCivic, row.PrereqTech);
end

function WGH_Improvement(playerID)
    local player = Players[playerID];
    local player_era = player:GetEras():GetEra();
	local player_cities = player:GetCities();
    -- Rolling city.
    if player_cities:GetCount() > 0 then
		WGHLog("[WGH_Improvement] Running.");
        for _, city in player_cities:Members() do
			-- Rolling tiles.
			local plots = WGH_CityPlots(playerID, city, false);
			if #plots > 0 then
				while #plots > 0 do
					for i, tile in ipairs(plots) do
						-- Gathering and validating improvements.
						local tValidImprovements = {};
						local count = 1;
						for _, imp in ipairs(WGH.UI) do
							if ((playerEra == 0 and (imp.PrereqTech == nil and imp.PrereqCivic == nil)) or ((playerEra == imp.CivicEra) or (playerEra == imp.TechEra))) then
								if ImprovementBuilder.CanHaveImprovement(tile, imp.Index, -1) then
									tValidImprovements[count] = imp;
									count = count + 1;
								end
							end
						end
						-- Rolling improvements.
						if next(tValidImprovements) == nil then
							table.remove(plots, i);
							break;
						else
							local roll = #tValidImprovements < 2 and 1 or Game.GetRandNum(#tValidImprovements, "Random Improvement Roller");
							WGHLog("[WGH_Improvement] Rolled:", tValidImprovements[roll].Index);
							ImprovementBuilder.SetImprovementType(tile, tValidImprovements[roll].Index, 1);
							return true, tValidImprovements[roll].Name;
						end
					end
				end
			end
        end
    end
    return false;
end

-- // SIGHT
function WGH_Sight(_1, _2, _3, _4, unitAbility)
    local abilityNum = unitAbility:GetAbilityCount("ABILITY_SAILOR_GOODY_WILDERNESS");
    if abilityNum == 0 then
        unitAbility:ChangeAbilityCount("ABILITY_SAILOR_GOODY_WILDERNESS", 1);
        return true, "LOC_ABILITY_SAILOR_GOODY_WILDERNESS_NAME";
    else return false;
    end
end

-- // FORMATION
function WGH_Formation(_1, _2, _3, unit, unitAbility)
    local formation = unit:GetMilitaryFormation();
	local formation_class = GameInfo.Units[unit:GetType()].FormationClass;
    if formation > 1 or formation_class == 'FORMATION_CLASS_CIVILIAN' or formation_class == 'FORMATION_CLASS_SUPPORT' or string.find(GameInfo.Units[unit:GetType()].UnitType, "HERO") then
        return false;
    elseif formation == 1 then
        unitAbility:ChangeAbilityCount("ABILITY_SAILOR_GOODY_FORMATION_ARMY", 1);
        return true, "ARMY";
    else
        unitAbility:ChangeAbilityCount("ABILITY_SAILOR_GOODY_FORMATION_CORPS", 1);
        return true, "CORPS";
    end
end

-- // POLICY
WGH.Policies = {};
for _, row in ipairs(DB.Query("SELECT * FROM Policies WHERE RequiresGovernmentUnlock IS NULL")) do
	local era = nil;
	if row.PrereqTech then
		era = GameInfo.Technologies[row.PrereqTech].EraType;
	elseif row.PrereqCivic then
		era = GameInfo.Civics[row.PrereqCivic].EraType;
	end
	if era then
		if not WGH.Policies.era then
			WGH.Policies.era = {};
		end
		local row_index = GameInfo.Policies[row.PolicyType].Index;
    	table.insert(WGH.Policies.era, {Index = row_index, PolicyType = row.PolicyType, PrereqCivic = row.PrereqCivic, PrereqTech = row.PrereqTech});
		WGHLog("[WGH.Policies]", row_index, row.PolicyType, row.PrereqCivic, row.PrereqTech);
	end
end

function WGH_Policy(playerID)
    local player        = Players[playerID];
    local playerEraType = GameInfo.Eras[player:GetEras():GetEra()].EraType;
    local playerCulture = player:GetCulture();
	if WGH.Policies[playerEraType] and next(WGH.Policies[playerEraType]) ~= nil then
		WGHLog("[WGH_Policy]");
		local temp_policies = {};
		local i = 1;
		for _, policy in ipairs(WGH.Policies[playerEraType]) do
			if not playerCulture:IsPolicyUnlocked(policy.Index) then
				temp_policies[i] = policy;
				i = i + 1;
			end
		end
		if #temp_policies > 0 then
			local roll = #temp_policies < 2 and 1 or Game.GetRandNum(temp_policies, "WGH Policy Roller") + 1;
			if temp_policies[roll] then
				playerCulture:UnlockPolicy(temp_policies[roll].Index);
				return true, temp_policies[roll].Name;
			else return false;
			end
		else return false;
		end
	else return false;
	end
end

-- // WONDER
-- Gather wonder plots to then use in filter below that will then check whether a wonder is in the game
-- and record its plots.
local tPlots = {};
WGH.WonderPlots = {};
for i = 0, Map.GetPlotCount()-1, 1 do		
	local plot = Map.GetPlotByIndex(i);
	if plot:IsNaturalWonder() == true then
		table.insert(tPlots, plot);
	end
end
-- Get all wonder plots in the game.
for _, wonder in ipairs(DB.Query("SELECT * FROM Features WHERE NaturalWonder = 1")) do
	local wonder_index = GameInfo.Features[wonder.FeatureType].Index;
    if Map.GetFeatureCount(wonder_index) > 0 then
		for _, p in ipairs(tPlots) do
			local feature_index = p:GetFeatureType();
			if feature_index == wonder_index then
				local plots = p:GetFeature():GetPlots();
				table.insert(WGH.WonderPlots, plots); -- Might need to add keys for water determination.
				break;
			end
		end
	end
end
-- Seaworthy tech. This could be better devised to account for seafaring and coastal dinghies,
-- but it isn't worth the effort.
local kanitech = DB.Query("SELECT * FROM Technologies WHERE TechnologyType IN (SELECT TechnologyType FROM TechnologyModifiers WHERE ModifierId = (SELECT ModifierId FROM Modifiers WHERE ModifierType = 'MODIFIER_PLAYER_UNITS_ADJUST_VALID_TERRAIN' AND ModifierId IN (SELECT ModifierId FROM ModifierArguments WHERE Value = 'TERRAIN_OCEAN')))")[1];
local kanindex = GameInfo.Technologies[kanitech.TechnologyType].Index;

function WGH_Wonder(playerID, iX, iY, unit)
    local player_visibility = PlayersVisibility[playerID];
	local bKani				= Players[playerID]:GetTechs():HasTech(kanindex);
	if player_visibility ~= nil then
		for _, plots in ipairs(WGH.WonderPlots) do
			local bUndiscovered = true;
			for _, plot in ipairs(plots) do
				-- Iterate each wonder's tiles until either an explored tile is found or
				-- we determine that all of that wonder's tiles haven't been explored.
				-- IIRC IsRevealed() checks both explored and revealed states.
				if player_visibility:IsRevealed(plot) then
					bUndiscovered = false; -- Player has discovered this wonder.
					break;
				end
			end
			if bUndiscovered == true then
				for _, index in ipairs(plots) do
					local plot = Map.GetPlotByIndex(index);
					local x, y = plot:GetX(), plot:GetY();
					for direction = 0, DirectionTypes.NUM_DIRECTION_TYPES - 1, 1 do
						local adjacentPlot = Map.GetAdjacentPlot(x, y, direction);
						if adjacentPlot then
							if not adjacentPlot:IsCity() and not adjacentPlot:IsImpassable() then
								local bWater = adjacentPlot:IsWater();
								if (not bWater) or (bWater and bKani) then -- Water check.
									UnitManager.RestoreMovement(unit); -- Can't PlaceUnit without first restoring movement.
									UnitManager.PlaceUnit(unit, adjacentPlot:GetX(), adjacentPlot:GetY());
									UnitManager.RestoreMovement(unit); -- PlaceUnit consumes all movement.
									UnitManager.PlaceUnit(unit, iX, iY);
									UnitManager.RestoreMovement(unit); -- Might give some movement back that it didn't have before.
									return true, GameInfo.Features[plot:GetFeatureType()].Name;
								end
							end
						end
					end
				end
			end
		end
		return false; -- No applicable wonders or no room.
	else return false;
	end
end

-- // CITY-STATE
function WGH_CityState(playerID)
	local player = Players[playerID];
	local player_diplomacy = player:GetDiplomacy();
	for _, v in ipairs(PlayerManager.GetAliveMinorIDs()) do
		if not player_diplomacy:HasMet(v) then
			player_diplomacy:SetHasMet(v);
			player:GetInfluence():GiveFreeTokenToPlayer(v);
			return true, PlayerConfigurations[v]:GetCivilizationShortDescription();
		end
	end
	return false;
end

-- // SPY
function WGH_Spy(playerID)
	local player = Players[playerID];
	local capital = player:GetCities():GetCapitalCity();
	if capital then
		player:AttachModifierByID("SAILOR_GOODY_SPY_CAPACITY");
		UnitManager.InitUnit(playerID, "UNIT_SPY", capital:GetX(), capital:GetY());
		return true, "LOC_UNIT_SPY_NAME";
	else return false;
	end
end

-- // PRODUCTION
function WGH_Production(playerID)
	local capital = Players[playerID]:GetCities():GetCapitalCity();
	if capital then
		local queue = capital:GetBuildQueue();
		if queue:CurrentlyBuilding() ~= "NONE" then
			queue:FinishProgress();
			return true, "PRODUCTION";
		else return false;
		end
	else return false;
	end
end

-- // TELEPORT
WGH.LandPlots = {};
local continents = Map.GetContinentsInUse();
for _, continent in ipairs(continents) do
	local continentPlots = Map.GetContinentPlots(continent);
	for _, index in ipairs(continentPlots) do
		local plot = Map.GetPlotByIndex(index);
		if not plot:IsWater() and not plot:IsImpassable() then
			table.insert(WGH.LandPlots, plot);
		end
	end
end

function WGH_Teleport(playerID, iX, iY, unit)
	-- Gather applicable land plots.
	local tTeleportTable = {};
	local i = 1;
	for _, plot in ipairs(WGH.LandPlots) do
		if not plot:IsCity() and not plot:IsOwned() then
			if Map.GetPlotDistance(x, y, plot:GetX(), plot:GetY()) > 14 then
				tTeleportTable[i] = plot;
				i = i + 1;
			end
		end
	end
	-- Roll and yeet unit.
	if next(tTeleportTable) ~= nil then
		local roll = #tTeleportTable < 2 and 1 or Game.GetRandNum(#tTeleportTable, "WGH TP Roller") + 1;
		local tile = tTeleportTable[roll];
		local x, y = tile:GetX(), tile:GetY();
		UnitManager.RestoreMovement(unit); -- Can't PlaceUnit without first restoring movement.
		UnitManager.PlaceUnit(unit, x, y);
		UnitManager.RestoreMovement(unit); -- PlaceUnit consumes all movement. This restores it.
		UnitManager.InitUnit(playerID, "UNIT_SETTLER", x, y);
		return true, "LOC_SAILOR_WGH_ARGH_TELEPORT";
	else return false;
	end
end

-- /////////////////////////////////
-- Expanded Goodies Main Function
-- /////////////////////////////////
-- List of variables used by hut function.
-- Resource: playerID; Unit: playerID, iX, iY; Improvement: playerID; Sight: unitAbility; Formation: unit, unitAbility; Policy: playerID; 
-- Wonder: playerID, iX, iY, unit; City-State: playerID; Spy: playerID; Production: playerID; Teleport: playerID, iX, iY, unit
WGH.Huts = {
	Hashes = {
		[1999084244] = 	{ Name = "RESOURCE", 	 Func = WGH_Resource},
		[1625079733] = 	{ Name = "UNIT", 		 Func = WGH_Unit},
		[-2106477136] = { Name = "IMPROVEMENT",  Func = WGH_Improvement},
		[-1461129027] = { Name = "SIGHT",        Func = WGH_Sight},
		[260349556] = 	{ Name = "FORMATION",    Func = WGH_Formation},
		[1157765560] = 	{ Name = "POLICY",       Func = WGH_Policy},
		[-2028412409] = { Name = "WONDER",       Func = WGH_Wonder},
		[1379672131] = 	{ Name = "CITYSTATE",    Func = WGH_CityState},
		[-2099557375] = { Name = "SPY",          Func = WGH_Spy},
		[913875234] = 	{ Name = "PRODUCTION",   Func = WGH_Production},
		[-861896920] = 	{ Name = "TELEPORT",     Func = WGH_Teleport},
	},
	Subtypes = {
		["GOODYHUT_SAILOR_RANDOMRESOURCE"] = 	{ Name = "RESOURCE", 	 Func = WGH_Resource},
		["GOODYHUT_SAILOR_RANDOMUNIT"] = 		{ Name = "UNIT", 		 Func = WGH_Unit},
		["GOODYHUT_SAILOR_RANDOMIMPROVEMENT"] =	{ Name = "IMPROVEMENT",  Func = WGH_Improvement},
		["GOODYHUT_SAILOR_SIGHTBOMB"] =			{ Name = "SIGHT",        Func = WGH_Sight},
		["GOODYHUT_SAILOR_FORMATION"] = 		{ Name = "FORMATION",    Func = WGH_Formation},
		["GOODYHUT_SAILOR_RANDOMPOLICY"] = 		{ Name = "POLICY",       Func = WGH_Policy},
		["GOODYHUT_SAILOR_WONDER"] = 			{ Name = "WONDER",       Func = WGH_Wonder},
		["GOODYHUT_SAILOR_CITYSTATE"] = 		{ Name = "CITYSTATE",    Func = WGH_CityState},
		["GOODYHUT_SAILOR_SPY"] = 				{ Name = "SPY",          Func = WGH_Spy},
		["GOODYHUT_SAILOR_PRODUCTION"] = 		{ Name = "PRODUCTION",   Func = WGH_Production},
		["GOODYHUT_SAILOR_TELEPORT"] = 			{ Name = "TELEPORT",     Func = WGH_Teleport},
	},
};

function Sailor_WGH(playerID, unitID, goody_index)
	local goody_type = GameInfo.GoodyHutSubTypes[goody_index].SubTypeGoodyHut;
	if not WGH.Huts.Subtypes[goody_type] or ((playerID == -1) or (unitID == -1)) then return; end -- Wondrous only.
	local unit = Players[playerID]:GetUnits():FindID(unitID);
	local unit_ability = unit:GetAbility();
	local iX, iY = unit:GetX(), unit:GetY();
	print("Wondrous Goody Activated:", goody_type);
	local bSuccess, ARGH = WGH.Huts.Subtypes[goody_type].Func(playerID, iX, iY, unit, unit_ability);
	if not bSuccess then -- Random unique as fallback if reward can't be granted for any reason.
		bSuccess, ARGH = WGH_Unit(playerID, iX, iY);
		goody_type = "GOODYHUT_SAILOR_RANDOMUNIT";
		if Players[playerID]:IsHuman() then -- Notify unique unit on failure.
			Game.AddWorldViewText(playerID, Locale.Lookup("LOC_WGH_FLOAT_FALLBACK"), iX, iY, 0);
		end
		return;
	end
	-- ARGH
	m_PendingGoodyHut = {
		Time = Automation.GetTime(),
		PlayerId = playerID,
		PlotX = iX,
		PlotY = iY,
		SubType = goody_type,
		Wondrous = ARGH
	};
end
GameEvents.UnitTriggerGoodyHut.Add(Sailor_WGH);