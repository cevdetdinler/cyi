local LocalizationService = game:GetService("LocalizationService")
local Players = game:GetService("Players")

local SOURCE_LOCALE = "en"
local translator = nil

local AnimateUI = {}

function AnimateUI.loadTranslator()
	pcall(function()
		translator = LocalizationService:GetTranslatorForPlayerAsync(Players.LocalPlayer)
	end)
	if not translator then
		pcall(function()
			translator = LocalizationService:GetTranslatorForLocaleAsync(SOURCE_LOCALE)
		end)
	end
end

--WAITS TOO LONG ON TYPEINS!!!!!!!!!!

local function removeTags(str)
	-- replace line break tags (otherwise grapheme loop will miss those linebreak characters)
	str = str:gsub("<br%s*/>", "\n")
	return (str:gsub("<[^<>]->", ""))
end

function AnimateUI.typeWrite(guiObject, text,finishedevent)
	guiObject.AutoLocalize = false
	local displayText = text
	


	-- Translate text if possible
	if translator then
		displayText = translator:Translate(guiObject, text)
	end

	-- Replace line break tags so grapheme loop will not miss those characters
	displayText = removeTags(displayText)
	
	-- Set translated/modified text on parent
	guiObject.Text = text
	guiObject.MaxVisibleGraphemes = 0
	local index = 0
	for first, last in utf8.graphemes(displayText) do
		local Doing = string.sub(displayText, index, index)
		index = index + 1
		if guiObject.MaxVisibleGraphemes == -1 then
			break
		end
		guiObject.MaxVisibleGraphemes = index
		if Doing == "." then
			task.wait(.4)
		elseif Doing == "," then
			task.wait(.2)
		else
			task.wait(.03)
		end
	end

end

return AnimateUI