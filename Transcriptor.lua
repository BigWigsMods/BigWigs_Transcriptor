local _, ns = ...

-------------------------------------------------------------------------------
-- Module Declaration
--

local plugin = BigWigs:NewPlugin("Transcriptor")
if not plugin then return end

-------------------------------------------------------------------------------
-- Locals
--

local ipairs, next, print, split, trim = ipairs, next, print, string.split, string.trim
local sort, concat, tinsert, tremove, wipe = table.sort, table.concat, table.insert, table.remove, table.wipe
local tonumber, ceil, floor = tonumber, math.ceil, math.floor

local logging = nil
local timer = nil

local defaultInstances = {}
for id, addon in next, BigWigsLoader.zoneTbl do
	if addon == BigWigsLoader.currentExpansion.name or addon == BigWigsLoader.currentExpansion.littleWigsName then
		defaultInstances[id] = true
	end
end
for id in next, BigWigsLoader.currentExpansion.currentSeason do
	defaultInstances[id] = true
end

local temp = {}
local function quartiles(t)
	wipe(temp)
	for i = 1, #t do
		local v = tonumber(t[i])
		if v then
			temp[#temp+1] = v
		elseif t[i]:find("/", nil, true) then
			v = tonumber(trim(t[i]):match("^%d+.*/(.-)$")) -- just use the last value
			if v then
				temp[#temp+1] = v
			end
		end
	end
	sort(temp)
	local count = #temp

	-- stupid small data sets
	if count == 0 then
		return 0, 0, 0, 0, 0
	elseif count == 1 then
		local a = temp[1]
		return a, a, a, a, 1
	elseif count == 2 then
		local a, b = temp[1], temp[2]
		return a, b, a, b, 2
	end

	local q1, q3
	if count % 2 == 0 then -- should i average or just use the inner indexes?
		q1 = (temp[ceil(count / 4)] + temp[ceil(count / 4) + 1]) / 2
		q3 = (temp[floor(count * .75)] + temp[floor(count * .75) + 1]) / 2
	else
		q1 = temp[ceil(count / 4)]
		q3 = temp[ceil(count * .75)]
	end
	return q1, q3, temp[1], temp[count], count
end

local diffShort = {
	[1] = "5N",
	[2] = "5H",
	[3] = "10N",
	[4] = "25N",
	[5] = "10H",
	[6] = "25H",
	[7] = "25LFR",
	[8] = "5M+",
	[14] = "N",
	[15] = "H",
	[16] = "M",
	[17] = "LFR",
	[18] = "40E",
	[19] = "5E",
	[23] = "5M",
	[24] = "5TW",
	[198] = "10N",
	[215] = "20N",
	[242] = "20N",
	[243] = "10N",
	[255] = "20N",
	[256] = "10N",
}

local function parseLogInfo(logName, log)
	-- logNameFormat = "[2026-02-23]@[22:08:08] - Zone#2915 (Nexus-Point Xenas)#Difficulty#8 (Mythic+)#Type#party#WoWVer#12.0.1.66017#TSVer#v12.0.5"
	local year, month, day, hour, min, sec, map, diff, version = logName:match("^%[(%d+)-(%d+)-(%d+)%]@%[(%d+):(%d+):(%d+)%] %- Zone#(%d+).+#Difficulty#(%d+).+#Type#.+#WoWVer#(.+)#TSVer#(.+)$")
	if not version then
		-- try previous format
		-- logNameFormat = "[%s]@[%s] - Zone:%d Difficulty:%d,%s Type:%s " .. format("Version: %s.%s", wowVersion, buildRevision)
		-- "[2018-09-04]@[18:11:58] - Zone:1763 Difficulty:8,5Challenge Type:party Version: 8.0.1.27547"
		year, month, day, hour, min, sec, map, diff, _, _, version = logName:match("^%[(%d+)-(%d+)-(%d+)%]@%[(%d+):(%d+):(%d+)%] %- Zone:(%d+) Difficulty:(%d+),(.+) Type:(.+) Version: (.+)$")
	end
	if not version then return end

	local killed, encounter, duration = false, nil, 0
	if log.COMBAT then
		-- should probably handle multiple encounters in one log, but meh
		for _, line in next, log.COMBAT do
			if line:find("ENCOUNTER_START", nil, true) then
				-- "<1.94 23:38:46> [ENCOUNTER_START] 2051#Kil'jaeden#15#24"
				encounter = line:match("%d+#(.-)#%d+#%d+")
			elseif line:find("ENCOUNTER_END", nil, true) then
				-- "<524.88 23:47:29> [ENCOUNTER_END] 2051#Kil'jaeden#15#24#1"
				local e, k = line:match("%d+#(.-)#%d+#%d+#(%d)")
				encounter = e
				killed = tonumber(k) == 1
				break
			elseif line:find("BOSS_KILL", nil, true) then
				-- "<524.88 23:47:29> [BOSS_KILL] 2051#Kil'jaeden"
				encounter = line:match("#(.-)$")
				killed = true
				break
			end
		end
	end
	if log.total and #log.total > 0 then
		duration = tonumber(log.total[#log.total]:match("^<(.-)%s")) or 0
	end

	local diffName = diffShort[tonumber(diff)] or GetDifficultyInfo(diff) or diff
	local zone = GetRealZoneText(map)
	if not zone or zone == "" then zone = tostring(map) end
	local info = ("%s - |cffffffff%s|r (%s)"):format(zone, encounter or UNKNOWN, diffName)
	local timestamp = time({day=day,month=month,year=year,hour=hour,min=min,sec=sec})

	-- I should probably cache this stuff
	return info, timestamp, zone, encounter, killed, duration
end

-------------------------------------------------------------------------------
-- Locale
--

local L = setmetatable({}, { __newindex = function(t, k, v) rawset(t, k, v == true and k or v) end })
ns.L = L

L["Transcriptor"] = true
L["Automatically start Transcriptor logging when you pull a boss and stop when you win or wipe."] = true

L["Your Transcriptor DB has been reset! You can still view the contents of the DB in your SavedVariables folder until you exit the game or reload your UI."] = true
L["Transcriptor is currently using %.01f MB of memory. You should clear some logs or risk losing them."] = true
L["Log deleted."] = true

L["Raid only"] = true
L["Only enable logging while in a raid instance."] = true
L["Start with pull timer"] = true
L["Start Transcriptor logging from a pull timer at two seconds remaining."] = true
L["Show spell cast details"] = true
L["Include some spell stats and the time between casts in the log tooltip when available."] = true
L["Delete short logs"] = true
L["Automatically delete logs shorter than 30 seconds."] = true
L["Logs to keep per fight"] = true
L["Number of logs to keep for each encounter and difficulty, preferring the latest kills and then the longest attempts. Set to 0 to keep all logs."] = true
L["Stored logs (%s / %s) - Click to delete"] = true
L["No logs recorded"] = true
L["%d stored events over %.01f seconds. %s"] = true
L["Ignored Events"] = true
L["Clear All"] = true

L["In Raids"] = true
L["In Dungeons"] = true
L["Specific Instances"] = true
L["Record entire instance"] = true
L["Start Transcriptor logging when you enter a selected instance and stop when you leave it."] = true

L.win = " |cff20ff20" .. _G.WIN .. "|r"
L.failed = " |cffff2020" .. _G.FAILED .. "|r"

-------------------------------------------------------------------------------
-- Options
--

plugin.defaultDB = {
}
plugin.defaultGlobalDB = {
	enable = "none",
	instances = defaultInstances,
	entireInstance = false,
	onpull = false,
	details = false,
	delete = false,
	keep = BigWigsLoader.isTestBuild and 5 or 2,
}

local GetOptions
do
	local sorted = {}
	local timerEvents = {"SPELL_CAST_START", "SPELL_CAST_SUCCESS", "SPELL_AURA_APPLIED"}

	local function GetDescription(info)
		local log = Transcriptor:Get(info.arg)
		if not log then return end

		local numEvents = log.total and #log.total or 0
		if numEvents == 0 then return end

		local duration = tonumber(log.total[numEvents]:match("^<(.-)%s")) or 0
		local desc = L["%d stored events over %.01f seconds. %s"]:format(numEvents, duration, "")
		if BigWigsLoader.isModern or not log.TIMERS or not plugin.db.global.details then
			return desc
		end

		desc = ("%s\n"):format(desc)
		for _, event in ipairs(timerEvents) do
			if log.TIMERS[event] then
				desc = ("%s\n%s\n"):format(desc, event)

				for k, v in next, log.TIMERS[event] do sorted[k] = v end
				sort(sorted, function(a, b) return a:match("^(.+)-%d+") < b:match("^(.+)-%d+") end) -- sort by spell name

				for _, spell in ipairs(sorted) do
					local text, times = split("=", spell, 2)
					local spellName, spellId, npc = text:match("^(.+)-(%d+)-(npc:%d+)")
					if npc == "npc:1" then
						npc = ""
					else
						npc = " "..npc
					end
					local values = {split(",", (times:gsub("%b[]","")))}
					local _, pull = split(":", tremove(values, 1))
					local sincePull, sincePreviousEvent = pull:match("^(.+)/(.+/.+)")
					-- use the lower and upper quartiles to find outliers
					local q1, q3, low, high, count = quartiles(values)
					if count == 0 then
						desc = ("%s|cfffed000%s (%d)%s|r | Count: |cff20ff20%d|r | From pull: |cff20ff20%s|r\n"):format(desc, spellName, spellId, npc, count + 1, sincePull or pull)
						if sincePull then
							desc = ("%s    |cffffff9a(%s)|r\n"):format(desc, sincePreviousEvent:gsub("/", "+", 1))
						end
					elseif low == high then
						desc = ("%s|cfffed000%s (%d)%s|r | Count: |cff20ff20%d|r | From pull: |cff20ff20%s|r | CD: |cff20ff20%.01f|r\n"):format(desc, spellName, spellId, npc, count + 1, sincePull or pull, low)
					else
						if sincePull then
							pull = tonumber(sincePull)
							tinsert(values, 1, sincePreviousEvent)
						end
						local iqr = q3 - q1
						local lower = q1 - (1.5 * iqr)
						local upper = q3 + (1.5 * iqr)
						count = 0
						local total = 0
						local list = {}
						for i = 1, #values do
							local v = tonumber(values[i])
							if not v then -- handle special events
								local stageValues = { split("/", values[i]) }
								if #stageValues > 1 then
									local fromStage, fromLast = trim(stageValues[1]), trim(stageValues[#stageValues])
									if not tonumber(fromStage) then -- special event name
										if fromStage == "TooManyStages" then -- actually a set of ending values
											v = tonumber(fromLast)
										elseif #stageValues == 2 then -- special event values (sanity check)
											list[#list + 1] = ("|cffffff9a(%s+%s)|r"):format(fromStage, fromLast)
										end
									else -- ending values, just use the time since last value
										v = tonumber(fromLast)
									end
								end
							end
							if v then
								if lower <= v and v <= upper then
									count = count + 1
									total = total + v
								else
									v = ("|cffff7f3f%s|r"):format(v) -- outlier
								end
								local num = #list + 1
								list[num] = num % 24 == 0 and ("\n    %s"):format(v) or v -- simple wrapping
							end
						end
						local avg = total / count
						desc = ("%s|cfffed000%s (%d)%s|r | Count: |cff20ff20%d|r | Avg: |cff20ff20%.01f|r | Min: |cff20ff20%.01f|r | Max: |cff20ff20%.01f|r | From pull: |cff20ff20%.01f|r\n    %s\n"):format(desc, spellName, spellId, npc, count + 1, avg, low, high, pull, concat(list, ", "))
					end
				end
				wipe(sorted)
			end
		end

		return desc
	end


	local function get(info)
		return plugin.db.global[info[#info]]
	end
	local function set(info, value)
		plugin.db.global[info[#info]] = value
	end
	local function set_reboot(info, value)
		plugin.db.global[info[#info]] = value
		plugin:Disable()
		plugin:Enable()
	end
	local delete
	do
		local Refresh = function() plugin:RefreshConfig() end
		local Collect = function() plugin:SimpleTimer(Refresh, 0) collectgarbage() end
		function delete(info)
			if InCombatLockdown() then
				BigWigs:Print("You must be out of combat to delete logs.")
				return
			end
			if info.arg then
				Transcriptor:Clear(info.arg)
			else
				Transcriptor:ClearAll()
			end
			GameTooltip:Hide()
			plugin:SimpleTimer(Collect, 0)
		end
	end

	local instanceValues = nil
	local instanceSorting = nil
	local function getInstanceValues()
		if instanceValues then
			return instanceValues
		end

		instanceValues = {}
		instanceSorting = {}

		local rank = {}
		local numRaids, numDungeons, numSeasonal = 0, 0, 0

		for id in next, defaultInstances do
			local name = GetRealZoneText(id)
			if name and name ~= "" then
				instanceValues[id] = name
				instanceSorting[#instanceSorting + 1] = id
				local addon = BigWigsLoader.zoneTbl[id]
				if addon == BigWigsLoader.currentExpansion.name then
					rank[id] = 1
					numRaids = numRaids + 1
				elseif addon == BigWigsLoader.currentExpansion.littleWigsName then
					rank[id] = 2
					numDungeons = numDungeons + 1
				else -- seasonal dungeons from older expansions
					rank[id] = 3
					numSeasonal = numSeasonal + 1
				end
			end
		end

		table.sort(instanceSorting, function(a, b)
			if rank[a] ~= rank[b] then
				return rank[a] < rank[b]
			end
			return instanceValues[a] < instanceValues[b]
		end)

		-- add section headers
		local BW_L = BigWigsAPI:GetLocale("BigWigs")
		local dungeonsIndex = numRaids + 1
		local seasonalIndex = dungeonsIndex + numDungeons
		if numSeasonal > 0 then
			instanceValues._seasonal = BW_L.seasonal_dungeons_section
			table.insert(instanceSorting, seasonalIndex, "_seasonal")
			-- mark all seasonal dungeons
			for id in next, rank do
				if BigWigsLoader.currentExpansion.currentSeason[id] then
					instanceValues[id] = "•" .. instanceValues[id]
				end
			end
		end
		if numDungeons > 0 then
			instanceValues._dungeons = BW_L.expansion_dungeons_section
			table.insert(instanceSorting, dungeonsIndex, "_dungeons")
		end
		if numRaids > 0 then
			instanceValues._raids = BW_L.raids_section
			table.insert(instanceSorting, 1, "_raids")
		end

		return instanceValues
	end

	-- Dropdown with the headers disabled
	local function registerInstanceDropdown()
		local Type, Version = "TranscriptorInstanceDropdown", 1
		local AceGUI = LibStub("AceGUI-3.0", true)

		local function SetList(self, ...)
			self:DropdownSetList(...)
			self:SetItemDisabled("_raids", true)
			self:SetItemDisabled("_dungeons", true)
			self:SetItemDisabled("_seasonal", true)
		end

		local function Constructor()
			local dropdown = AceGUI:Create("Dropdown")
			dropdown.type = Type
			-- AceGUI:Create runs OnAcquire again for our type, which makes a new pullout
			AceGUI:Release(dropdown.pullout)
			dropdown.pullout = nil
			dropdown.DropdownSetList = dropdown.SetList
			dropdown.SetList = SetList
			return dropdown
		end
		AceGUI:RegisterWidgetType(Type, Constructor, Version)
	end

	function GetOptions()
		local logs = Transcriptor:GetAll()
		local count = 0
		for _ in next, logs do
			count = count + 1
		end

		if registerInstanceDropdown then
			registerInstanceDropdown()
			registerInstanceDropdown = nil
		end

		UpdateAddOnMemoryUsage()
		local mem = GetAddOnMemoryUsage("Transcriptor") / 1000
		mem = ("|cff%s%.01f MB|r"):format(mem > 60 and "ff2020" or "ffd200", mem)

		local function isRecordingEntireInstance()
			return plugin.db.global.enable == "instance" and plugin.db.global.entireInstance
		end

		local options = {
			name = L["Transcriptor"],
			type = "group",
			args = {
				heading = {
					type = "description",
					name = L["Automatically start Transcriptor logging when you pull a boss and stop when you win or wipe."].."\n",
					fontSize = "medium",
					width = "full",
					order = 1,
				},
				enable = {
					type = "select",
					name = ENABLE,
					get = get,
					set = set_reboot,
					values = {
						none = _G.NEVER,
						all = _G.ALWAYS,
						raid = L["In Raids"],
						party = L["In Dungeons"],
						instance = L["Specific Instances"],
					},
					sorting = { "none", "all", "raid", "party", "instance" },
					width = "relative",
					relWidth = 0.3,
					order = 2,
				},
				instances = {
					type = "multiselect",
					name = L["Specific Instances"],
					get = function(_, key)
						if plugin.db.global.enable == "instance" then
							return plugin.db.global.instances[key]
						end
					end,
					set = function(_, key, value)
						plugin.db.global.instances[key] = value or nil
						if isRecordingEntireInstance() then
							plugin:PLAYER_ENTERING_WORLD()
						end
					end,
					values = getInstanceValues,
					sorting = function() return instanceSorting end,
					disabled = function() return plugin.db.global.enable ~= "instance" end,
					control = "TranscriptorInstanceDropdown",
					width = "relative",
					relWidth = 0.6,
					order = 3,
				},
				entireInstance = {
					type = "toggle",
					name = L["Record entire instance"],
					desc = L["Start Transcriptor logging when you enter a selected instance and stop when you leave it."],
					get = get,
					set = set_reboot,
					hidden = function() return plugin.db.global.enable ~= "instance" end,
					width = "full",
					order = 4,
				},
				onpull = {
					type = "toggle",
					name = L["Start with pull timer"],
					desc = L["Start Transcriptor logging from a pull timer at two seconds remaining."],
					get = get,
					set = set_reboot,
					disabled = isRecordingEntireInstance,
					width = "relative",
					relWidth = 0.3,
					order = 5,
				},
				delete = {
					type = "toggle",
					name = L["Delete short logs"],
					desc = L["Automatically delete logs shorter than 30 seconds."],
					get = get,
					set = set,
					disabled = isRecordingEntireInstance,
					width = "relative",
					relWidth = 0.3,
					order = 6,
				},
				keep = {
					type = "range",
					name = L["Logs to keep per fight"],
					desc = L["Number of logs to keep for each encounter and difficulty, preferring the latest kills and then the longest attempts. Set to 0 to keep all logs."],
					get = get,
					set = set,
					disabled = isRecordingEntireInstance,
					min = 0, softMax = 10, max = 50, step = 1,
					width = "relative",
					relWidth = 0.3,
					order = 7,
				},
				details = {
					type = "toggle",
					name = L["Show spell cast details"],
					desc = L["Include some spell stats and the time between casts in the log tooltip when available."],
					get = get,
					set = set,
					hidden = BigWigsLoader.isModern,
					width = "relative",
					relWidth = 0.3,
					order = 8,
				},
				clear = {
					type = "execute",
					name = L["Clear All"],
					func = delete,
					hidden = function() return not next(logs) end,
					width = "full",
					order = 9,
				},
				size = {
					type = "description",
					name = L["Stored logs (%s / %s) - Click to delete"]:format(count, mem),
					fontSize = "medium",
					hidden = function() return not next(logs) end,
					width = "full",
					order = 10,
				},
				-- part of the zone tree
				ignoredEvents = {
					type = "group",
					name = "|cffffffff"..L["Ignored Events"].."|r",
					get = function(info)
						local key = info[#info]
						return TranscriptIgnore[key]
					end,
					set = function(info, value)
						local key = info[#info]
						TranscriptIgnore[key] = value or nil
					end,
					order = -1,
					args = {
						reset = {
							type = "execute",
							name = RESET,
							func = function()
								TranscriptIgnore = {}
							end,
							width = "full",
							order = 0,
						},
					},
				},
			},
		}

		local ignoredEvents = options.args.ignoredEvents.args
		for _, event in next, Transcriptor.events do
			local cat = Transcriptor.EventCategories[event] or "GENERAL"
			if cat == "NONE" then cat = "GENERAL" end
			if not ignoredEvents[cat] then
				ignoredEvents[cat] = {
					type = "group", inline = true,
					name = cat,
					args = {},
				}
			end
			ignoredEvents[cat].args[event] = {
				type = "toggle",
				name = event,
				width = "full",
			}
		end

		for key, log in next, logs do
			local info, ts, zone, encounter, killed = parseLogInfo(key, log)
			local name
			if info then
				local result = killed and L.win or encounter and L.failed or ""
				name = ("[%s] %s%s"):format(date("%F %T", ts), info:gsub("^.- %- ", ""), result)
			else
				name = key
				zone = UNKNOWN
			end

			if not options.args[zone] then
				options.args[zone] = {
					type = "group",
					name = zone,
					order = 11,
					args = {},
				}
			end

			options.args[zone].args[key] = {
				type = "execute",
				name = name,
				desc = GetDescription,
				func = delete,
				arg = key,
				width = "full",
				order = ts,
			}
		end

		return options
	end
end

plugin.subPanelOptions = {
	key = "BigWigs: Transcriptor",
	name = L["Transcriptor"],
	options = GetOptions,
}

-------------------------------------------------------------------------------
-- Initialization
--

function plugin:OnRegister()
	local db = self.db.global
	local defaults = plugin.defaultGlobalDB

	-- remove unknown keys and reset values of the wrong type
	for k, v in next, db do
		local defaultType = type(defaults[k])
		if k == "game_version" then
			if type(v) ~= "number" then
				db[k] = nil
			end
		elseif defaultType == "nil" then
			db[k] = nil
		elseif type(v) ~= defaultType then
			if defaultType == "table" then
				db[k] = CopyTable(defaults[k])
			else
				db[k] = defaults[k]
			end
		end
	end

	local validEnable = { none = true, all = true, raid = true, party = true, instance = true }
	if not validEnable[db.enable] then
		db.enable = defaults.enable
	end
	if db.keep < 0 or db.keep ~= floor(db.keep) then
		db.keep = defaults.keep
	end
	for id, value in next, db.instances do
		if type(id) ~= "number" or value ~= true then
			db.instances[id] = nil
		end
	end

	if db.game_version ~= WOW_PROJECT_ID then
		db.instances = {}
	end
	db.game_version = WOW_PROJECT_ID
end

function plugin:OnPluginEnable()
	-- try to fix memory overflow error
	if Transcriptor and TranscriptDB == nil then
		print("\n|cffff2020" .. L["Your Transcriptor DB has been reset! You can still view the contents of the DB in your SavedVariables folder until you exit the game or reload your UI."])
		TranscriptDB = {}
	end

	if self.db.global.enable == "instance" and self.db.global.entireInstance then
		self:RegisterEvent("PLAYER_ENTERING_WORLD")
		self:RegisterEvent("PLAYER_LEAVING_WORLD")
		self:PLAYER_ENTERING_WORLD()
	elseif self.db.global.enable ~= "none" then
		if self.db.global.onpull then
			self:RegisterMessage("BigWigs_StartPull")
			self:RegisterMessage("BigWigs_StopPull")
		end
		self:RegisterEvent("ENCOUNTER_START")
		self:RegisterEvent("ENCOUNTER_END")
		-- catch fights that have a module but don't use ENCOUNTER events
		self:RegisterMessage("BigWigs_OnBossEngage")
		self:RegisterMessage("BigWigs_OnBossWin")
		self:RegisterMessage("BigWigs_OnBossWipe")
	end
end

function plugin:OnPluginDisable()
	if logging then
		self:Stop()
	end
	timer = nil
end

BigWigsAPI.RegisterSlashCommand("/bwts", function()
	BigWigsOptions:Open(plugin.subPanelOptions.name)
end)

-------------------------------------------------------------------------------
-- Event Handlers
--

do
	local function Start() plugin:Start() end
	function plugin:BigWigs_StartPull(_, _, seconds)
		if seconds > 2 then
			if timer then
				self:CancelTimer(timer)
			end
			timer = self:ScheduleTimer(Start, seconds-2)
		else
			self:Start()
		end
	end
end

function plugin:BigWigs_StopPull()
	if timer then
		self:CancelTimer(timer)
		timer = nil
	end
end

function plugin:BigWigs_OnBossEngage(_, module)
	if not module:GetEncounterID() then
		self:Start()
	end
end

do
	local function Stop() plugin:Stop() end
	function plugin:BigWigs_OnBossWipe(_, module)
		if not module:GetEncounterID() then
			self:ScheduleTimer(Stop, 5) -- catch the end events
		end
	end

	function plugin:BigWigs_OnBossWin(_, module)
		if not module:GetEncounterID() then
			self:ScheduleTimer(Stop, 12) -- catch the end events
		end
	end

	function plugin:ENCOUNTER_END(_, _, _, _, _, status)
		self:ScheduleTimer(Stop, status == 0 and 5 or 12) -- catch the end events
	end
end

function plugin:PLAYER_ENTERING_WORLD()
	local _, _, _, _, _, _, _, instanceId = GetInstanceInfo()
	if self.db.global.instances[instanceId] then
		self:Start()
	elseif logging then
		self:Stop()
	end
end

function plugin:PLAYER_LEAVING_WORLD()
	self:Stop()
end

function plugin:ENCOUNTER_START()
	self:Start()
end

function plugin:Start()
	local enable = self.db.global.enable
	if enable == "none" then
		return
	elseif enable ~= "all" then
		local _, instanceType, diff, _, _, _, _, instanceId = GetInstanceInfo()
		if diff == 198 or diff == 215 then -- 10/20 player SoD instances (marked as party dungeon/normal)
			instanceType = "raid"
		end
		if enable == "instance" then
			if not self.db.global.instances[instanceId] then
				return
			end
		elseif enable ~= instanceType then
			return
		end
	end

	if timer then
		self:CancelTimer(timer)
		timer = nil
	end
	-- stop your non-bwts log and start a new one
	if Transcriptor:IsLogging() and not logging then
		self:Stop(true)
	end
	if not Transcriptor:IsLogging() then
		Transcriptor:StartLog()
		logging = (enable == "instance" and self.db.global.entireInstance) and "instance" or true
	end
end

--local function PrintMemory()
--	if not Transcriptor:IsLogging() then -- Make sure we didn't start logging during the delay
--		UpdateAddOnMemoryUsage()
--		local mem = GetAddOnMemoryUsage("Transcriptor") / 1000
--		if mem > 60 then
--			print("\n|cffff2020" .. L["Transcriptor is currently using %.01f MB of memory. You should clear some logs or risk losing them."]:format(mem))
--		end
--	end
--end

function plugin:Stop(silent)
	local isEntireInstance = logging == "instance" or (self.db.global.enable == "instance" and self.db.global.entireInstance)
	logging = nil
	if not Transcriptor:IsLogging() then return end

	local logName = Transcriptor:StopLog()
	if isEntireInstance then return end

	if self.db.global.delete and logName then
		local log = Transcriptor:Get(logName)
		if #log.total == 0 or tonumber(log.total[#log.total]:match("^<(.-)%s")) < 30 then
			Transcriptor:Clear(logName)
			print("|cffff2020" .. L["Log deleted."])
			logName = nil
		end
	end

	local keep = self.db.global.keep
	if keep > 0 and logName then
		-- encounter is "zone - boss (difficulty)", so this groups per difficulty
		local encounter = parseLogInfo(logName, Transcriptor:Get(logName))
		if encounter then
			local encounterLogs = {}
			for name, storedLog in next, Transcriptor:GetAll() do
				local e, t, _, _, k, d = parseLogInfo(name, storedLog)
				if e == encounter then
					encounterLogs[#encounterLogs + 1] = { name = name, time = t, killed = k, duration = d }
				end
			end
			if #encounterLogs > keep then
				-- keep the latest kills, then the longest attempts
				sort(encounterLogs, function(a, b)
					if a.killed ~= b.killed then
						return a.killed
					elseif a.killed then
						return a.time > b.time
					end
					return a.duration > b.duration
				end)
				for i = keep + 1, #encounterLogs do
					Transcriptor:Clear(encounterLogs[i].name)
				end
			end
		end
	end

	if not silent then
		-- check memory
		--C_Timer.After(30, PrintMemory) -- Delay to allow time for garbage to collect
	end
end
