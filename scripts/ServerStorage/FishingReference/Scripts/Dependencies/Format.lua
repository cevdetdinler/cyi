local module = {}

local isServer =  game:GetService("RunService"):IsServer()


local UpgradeFormats = {
	["BlockCapacity"] = function(Value)
		return module.ConvertNumber(Value)
	end,
	["DropLevel"] = function(Value)
		return "$"..module.ConvertNumber(Value)
	end,
	["SpawnLevel"] = function(Value)
		return "$"..module.ConvertNumber(Value)
	end,
	["ClimbSpeed"] = function(Value)
		return module.AddCommas(Value)
	end,
	["WorkerCapacity"] = function(Value)
		return module.ConvertNumber(Value)
	end,
	["GoldenChance"] = function(Value)
		return Value.."%"
	end,
	["Workers"] = function(Value)
		return module.AddCommas(Value)
	end,
	
	["AutoClicker"] = function(Value)
		return Value.."s"
	end,
	["CapacityMultiplier"] = function(Value)
		return Value.."x"
	end,
	["DiamondChance"] = function(Value)
		return Value.."%"
	end,
	["MoneyMultiplier"] = function(Value)
		return Value.."x"
	end,
	["WorkerDiscount"] = function(Value)
		return Value.."%"
	end,
}

function module.FormatUpgradeOutput(Upg,Value)
	return UpgradeFormats[Upg](Value)
end

local FormatNumber = require(script.FormatNumber)


function module.ConvertNumber(...)
	return FormatNumber.FormatCompact(...)
	--[[
	if n == 0 then return 0 end
	local suffixes = {"K", "M", "B", "T", "Q","aa", "ab", "ac", "ad", "ae", "af", "ag", "ah", "ai", "aj", "ak", "al", "am", "an", "ao", "ap", "aq", "ar", "as", "at", "au", "av", "aw", "ax", "ay", "az",
	"ba"}

	local i = math.floor(math.log(n, 1e3))
	local v = math.pow(10, i * 3)

	return ("%.2f"):format(n / v):gsub("%.?0+$", "") .. (suffixes[i] or "")]]
end

function module.FormatReadable(Seconds)
	if Seconds < 60 then
		return math.floor(Seconds) .. "s" -- Seconds
	elseif Seconds < 3600 then
		return math.floor(Seconds / 60) .. "m" -- Minutes
	else
		local hours = math.floor(Seconds / 3600)
		return hours .. "h" -- Hours
	end
end


function module.AddCommas(amount)
	local formatted = amount
	while true do  
		formatted, k = string.gsub(formatted, "^(-?%d+)(%d%d%d)", '%1,%2')
		if (k==0) then
			break
		end
	end
	return formatted
end

function Format(Int)
	return string.format("%02i", Int)
end

function module.ToDMHS(Seconds)
	local Minutes = (Seconds - Seconds%60)/60
	Seconds = Seconds - Minutes*60
	local Hours = (Minutes - Minutes%60)/60
	Minutes = Minutes - Hours*60
	local Days = (Hours - Hours%24)/24
	Hours = Hours - Days*24
	return Format(Days)..":"..Format(Hours)..":"..Format(Minutes)..":"..Format(Seconds)
end

function module.GetRelevant(Seconds)
	local Minutes = (Seconds - Seconds%60)/60
	Seconds = Seconds - Minutes*60
	local Hours = (Minutes - Minutes%60)/60
	Minutes = Minutes - Hours*60
	local Days = (Hours - Hours%24)/24
	Hours = Hours - Days*24
	local Weeks = (Days - Days%7)/7
	Days = Days - Weeks*24
	
	if Weeks>0 then
		return Weeks,Weeks == 1 and "Week" or "Weeks"
	elseif Days > 0 then
		return Days,Days == 1 and "Day" or "Days"
	elseif Hours > 0 then 
		return Hours,Hours == 1 and "Hour" or "Hours"
	elseif Minutes > 0 then
		return Minutes,Minutes == 1 and "Minute" or "Minutes"
	else
		Seconds = math.round(Seconds)
		return Seconds,Seconds == 1 and "Second" or "Seconds"
	end
end

function module.ToMHS(Seconds)
	local Minutes = (Seconds - Seconds%60)/60
	Seconds = Seconds - Minutes*60
	local Hours = (Minutes - Minutes%60)/60
	Minutes = Minutes - Hours*60
	return Format(Hours)..":"..Format(Minutes)..":"..Format(Seconds)
end


function module.ToMS(Seconds)
	local Minutes = (Seconds - Seconds%60)/60
	Seconds = Seconds - Minutes*60
	return Format(Minutes)..":"..Format(Seconds)
end

function module.FormatMSms(Input)
	local Minutes = (Input - Input%60)/60
	Input = Input - Minutes*60
	local seconds = Input % 60
	local milliseconds = (seconds * 100) % 100
	seconds = math.floor(seconds)
	if Minutes > 0 then
		return string.format("%02i:%02i:%02i",Minutes,seconds, milliseconds)
	else
		return string.format("%02i:%02i",seconds, milliseconds)
	end
end

function module.SmartTimeFormat(Seconds)
	if Seconds > 60*60*24 then
		return module.ToDMHS(Seconds)
	elseif Seconds>=3600 then
		return module.ToMHS(Seconds)
	else
		return module.ToMS(Seconds)
	end
end

module.UpgradeCaps = {
	
}

return module
