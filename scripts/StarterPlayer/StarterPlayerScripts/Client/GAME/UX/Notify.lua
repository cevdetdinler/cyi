-- Notify.luau
-- One place GAME code raises player-facing messages.
--
-- WHY THIS EXISTS RATHER THAN A RIVET CHANGE
--   The error sound belongs on every refusal, present and future. Putting it in ToastsService would
--   mean editing framework code; putting it at each call site means the next one forgets. A GAME
--   wrapper gives one place to change without touching RIVET.
--
-- API:
--   Notify.Error(Message)        red toast + Error1
--   Notify.Info(Message, Colour) plain toast, no error sound
--   Notify.ChatLine(Message, Colour)  one line in the system chat channel
--   Notify.ChatTip(Message)           the same, with the [Tip!] prefix
--   Notify.StartChatTips()            the rotating advert loop, started from GameBootstrap

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")
local TextChatService = game:GetService("TextChatService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
local MasterConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Core"):WaitForChild("MasterConfig"))

local Notify = {}

Notify.ErrorColour = Color3.fromRGB(255, 75, 78)
Notify.ErrorSoundName = "Error1"

-- Every POSITIVE notification - a recipe unlocked, a reward, anything that is not a refusal.
Notify.InfoSoundName = "ShortNotification"

-- A positive notification often arrives in a BATCH: buying three ingredients at once can unlock
-- three recipes in the same tick. The toasts stack fine, but three overlapping sounds do not - so
-- one plays per burst regardless of how many land.
Notify.InfoSoundCooldownSeconds = 0.75
Notify.DefaultSeconds = 2

-- Throttled per MESSAGE, not globally.
--
-- Refusals repeat while a player holds an input - swinging at a gated node, pressing a machine with
-- no fuel - so an unthrottled sound would stutter. Keying on the message means two DIFFERENT errors
-- still both sound.
local LastShown = {}
local LastInfoSound = 0
Notify.ThrottleSeconds = 1.5

local function PlaySound(Name)
	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(Name, true)
	if not Template or not Template:IsA("Sound") then
		return
	end

	local Sound = Template:Clone()
	Sound.Parent = SoundService
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
	Sound:Play()
end

-- Menu open and close, so every menu in the game sounds the same.
--
-- Here rather than in each controller because there are six of them: a helper means adding a seventh
-- menu is one call, and changing the sound later is one line rather than six.
Notify.MenuOpenSound = "MenuPopUp"
Notify.MenuCloseSound = "MenuCancel"

function Notify.MenuOpen()
	PlaySound(Notify.MenuOpenSound)
end

function Notify.MenuClose()
	PlaySound(Notify.MenuCloseSound)
end

function Notify.Error(Message, Seconds)
	if type(Message) ~= "string" or Message == "" then
		return
	end

	local Now = os.clock()
	if Now - (LastShown[Message] or 0) < (Notify.ThrottleSeconds or 1.5) then
		return
	end
	LastShown[Message] = Now

	ToastsService:SpawnNotification(Message, Seconds or Notify.DefaultSeconds, Notify.ErrorColour)
	PlaySound(Notify.ErrorSoundName)
end

-- ---------------------------------------------------------------------------------------------
-- CHAT
-- ---------------------------------------------------------------------------------------------
--
-- WHY CHAT LIVES HERE. This module's one job is "GAME code raises player-facing messages", and the
-- system chat channel is a second place to raise one - the toast for things that just happened, chat
-- for things worth knowing. Keeping both here means the next caller finds them together.
--
-- IT WOULD OTHERWISE HAVE BEEN A RIVET EDIT. The only module that touches chat is
-- RIVET.Systems.TextChatController, and the header above already explains why this file exists rather
-- than a framework change.

-- One line in the system channel.
--
-- RBXSystem IS NOT THERE AT LOAD. TextChannels is populated by the chat's own bootstrap, so this waits
-- rather than indexing - a nil index here would throw inside whatever called it.
local function SystemChannel()
	local Channels = TextChatService:FindFirstChild("TextChannels")
	if not Channels then
		return nil
	end

	local Channel = Channels:FindFirstChild("RBXSystem")
	return (Channel and Channel:IsA("TextChannel")) and Channel or nil
end

-- One plain coloured line, no prefix. Used by anything that is an EVENT rather than an advert - the
-- like goal announces itself through here.
function Notify.ChatLine(Message, Colour)
	if type(Message) ~= "string" or Message == "" then
		return
	end

	local Channel = SystemChannel()
	if not Channel then
		return
	end

	-- Rich text: DisplaySystemMessage renders markup, which is how the colour is applied at all. A
	-- message containing a literal < would be read as a tag, so callers keep their text plain.
	local Line = string.format("<font color=\"%s\">%s</font>",
		type(Colour) == "string" and Colour or "rgb(255, 255, 255)", Message)

	pcall(function()
		Channel:DisplaySystemMessage(Line)
	end)
end

function Notify.ChatTip(Message)
	if type(Message) ~= "string" or Message == "" then
		return
	end

	local Channel = SystemChannel()
	if not Channel then
		return
	end

	local Config = MasterConfig.ChatTips or {}
	local Prefix = Config.Prefix or ""
	local TextColour = Config.TextColour or "rgb(255, 255, 255)"

	if Prefix == "" then
		Notify.ChatLine(Message, TextColour)
		return
	end

	-- Two <font> runs so the prefix keeps its own colour.
	local Line = string.format("<font color=\"%s\">%s</font> <font color=\"%s\">%s</font>",
		Config.PrefixColour or "rgb(255, 167, 15)", Prefix, TextColour, Message)

	pcall(function()
		Channel:DisplaySystemMessage(Line)
	end)
end

local TipsStarted = false

-- The rotating advert loop. Started once from GameBootstrap.
function Notify.StartChatTips()
	if TipsStarted then
		return
	end
	TipsStarted = true

	local Config = MasterConfig.ChatTips or {}
	local Lines = Config.Lines
	if Config.Enabled == false or type(Lines) ~= "table" or #Lines == 0 then
		return
	end

	local Interval = math.max(tonumber(Config.IntervalSeconds) or 540, 15)

	task.spawn(function()
		-- RANDOM STARTING LINE, per client. With a fixed start every player in a server sees the same
		-- line at the same moment, and somebody hopping servers sees line one every time.
		local Index = math.random(1, #Lines)

		while true do
			-- Waited BEFORE the first line, not after: a player who has just joined is being talked to by
			-- the tutorial, and an advert on top of that is noise.
			task.wait(Interval)

			Notify.ChatTip(Lines[Index])

			Index += 1
			if Index > #Lines then
				Index = 1
			end
		end
	end)
end

function Notify.Info(Message, Colour, Seconds)
	if type(Message) ~= "string" or Message == "" then
		return
	end

	ToastsService:SpawnNotification(Message, Seconds or Notify.DefaultSeconds, Colour)

	-- Debounced across ALL info notifications rather than per message, since a batch is usually
	-- several DIFFERENT messages arriving together - a per-message throttle like Error's would let
	-- every one of them through.
	local Now = os.clock()
	if Now - LastInfoSound >= (Notify.InfoSoundCooldownSeconds or 0.75) then
		LastInfoSound = Now
		PlaySound(Notify.InfoSoundName)
	end
end

return Notify
