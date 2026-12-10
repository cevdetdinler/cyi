-- SyncedTime.lua
-- Small shared clock source for server gameplay timers.

local FakeCalenderDay = nil
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local MasterConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Core"):WaitForChild("MasterConfig"))

local monthStrMap = {
	Jan=1,
	Feb=2,
	Mar=3,
	Apr=4,
	May=5,
	Jun=6,
	Jul=7,
	Aug=8,
	Sep=9,
	Oct=10,
	Nov=11,
	Dec=12
}

local CalenderDay = nil
local CalenderMonth = nil

local HttpService = game:GetService("HttpService")
local function RFC2616DateStringToUnixTimestamp(dateStr)
	local day, monthStr, year, hour, min, sec = dateStr:match(".*, (.*) (.*) (.*) (.*):(.*):(.*) .*")
	local month = monthStrMap[monthStr]
	local date = {
		day=day,
		month=month,
		year=year,
		hour=hour,
		min=min,
		sec=sec
	}

	CalenderMonth = date.month
	CalenderDay = date.day
	return os.time(date)
end

local isInited = false
local originTime = nil
local responseTime = nil
local responseDelay = nil
local function inited()
	return isInited
end

local function init()
	if not isInited then
		local ok = false
		if MasterConfig.Clock.UseHttpClock ~= false then
			ok = pcall(function()
				local requestTime = tick()
				local response = HttpService:RequestAsync({
					Url = MasterConfig.Clock.HttpClockUrl,
					Method = "GET",
				})
				local dateStr = response.Headers.date
				originTime = RFC2616DateStringToUnixTimestamp(dateStr)
				responseTime = tick()
				responseDelay = (responseTime-requestTime)/2
			end)
		end
		if not ok then
			originTime = os.time()
			responseTime = tick()
			responseDelay = 0
		end

		isInited = true
	end
end

local function Gtime()
	if not isInited then
		init()
	end

	return originTime + tick()-responseTime - responseDelay
end
local hourOffset = tonumber(MasterConfig.Clock.TimezoneOffsetHours) or 0
local offset = (60 * 60 * hourOffset)
return {
	inited=inited,
	init=init,
	GetTime=Gtime,
	GetCalenderDay = function()
		return CalenderDay
	end,
	GetCalenderMonth = function()
		return CalenderMonth
	end,
	GetCalenderDayTimeRemaining = function(Time)
		local CurrentTime = Gtime() + offset
		local CurrentDay = math.floor(CurrentTime / (60 * 60 * 24))
		local NextDay = CurrentDay + 1
		CalenderDay = os.date("!*t",CurrentTime).day
		if FakeCalenderDay then
			CalenderDay = FakeCalenderDay
		end
		workspace:SetAttribute("CalenderDay",CalenderDay)
		local NextDayTime = NextDay * (60 * 60 * 24)
		return NextDayTime - CurrentTime
	end,
	GetDay = function()
		return math.floor((Gtime() + offset) / (60 * 60 * 24))
	end,
	GetTimeOfDay = function(Day)
		return math.floor(Day) * (60 * 60 * 24)
	end,
	IsWeekend = function()
		local wday = os.date("*t").wday
		return wday == 1 or wday == 7
	end,
}
