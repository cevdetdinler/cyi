-- CurrencyDisplayHold.luau
-- Lets a pickup effect hold back part of a currency from the wallet bar until the pickup visibly
-- lands, so the number ticks up WITH the effect instead of the moment the server grants it.
--
-- Display only. The wallet itself is already correct; this only changes what the bar shows for a
-- moment. Every hold auto-releases after MaxHoldSeconds, so a broken effect can never hide currency.
--
-- API:
--   CurrencyDisplayHold.Hold(Currency, Amount) -> Token
--   CurrencyDisplayHold.Release(Token)
--   CurrencyDisplayHold.Get(Currency) -> number held back right now
--   CurrencyDisplayHold.Changed  (RBXScriptSignal, fires with Currency)

local CurrencyDisplayHold = {}

local MaxHoldSeconds = 5

local ChangedEvent = Instance.new("BindableEvent")
CurrencyDisplayHold.Changed = ChangedEvent.Event

local Holds = {} -- [Token] = { Currency, Amount }
local NextToken = 0

function CurrencyDisplayHold.Get(Currency)
	local Total = 0
	for _, Entry in pairs(Holds) do
		if Entry.Currency == Currency then
			Total += Entry.Amount
		end
	end
	return Total
end

function CurrencyDisplayHold.Release(Token)
	local Entry = Token and Holds[Token]
	if not Entry then
		return
	end
	Holds[Token] = nil
	ChangedEvent:Fire(Entry.Currency)
end

function CurrencyDisplayHold.Hold(Currency, Amount)
	Amount = math.max(0, tonumber(Amount) or 0)
	NextToken += 1
	local Token = NextToken
	Holds[Token] = { Currency = Currency, Amount = Amount }
	ChangedEvent:Fire(Currency)

	task.delay(MaxHoldSeconds, CurrencyDisplayHold.Release, Token)
	return Token
end

return CurrencyDisplayHold
