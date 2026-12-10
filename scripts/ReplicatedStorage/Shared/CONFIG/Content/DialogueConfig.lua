-- DialogueConfig
-- Every NPC conversation in the game, as data. Adding a new NPC's dialogue needs no code.
--
-- HOW AN NPC STARTS ONE: give any ProximityPrompt an attribute  DialogueId = "<key below>".
-- DialogueController listens to every prompt in the game and opens the matching conversation.
--
-- A CONVERSATION:
--   Name   shown in the header
--   Start  the first node
--   Nodes  { [NodeId] = { Text = "...", Choices = { ... } } }
--
-- A CHOICE:
--   Text    the button label
--   Next    go to another node, OR
--   Action  run a registered action (DialogueController.RegisterAction) - "Close" is built in
--   Style   optional outline colour, MenuController.ButtonColor states: 1 green, 2 grey, 3 yellow, 4 purple
--
-- A node with no Choices gets a single "Okay" that closes the dialogue.
--
-- Read by: Client.GAME.Dialogue.DialogueController

local DialogueConfig = {}

-- Seconds per character for the typewriter (0.012 = about 80 characters a second, so a normal line
-- types in under a second). Clicking the text finishes it instantly.
DialogueConfig.TypeSecondsPerChar = 0.012
-- Walk this far from the NPC and the dialogue closes.
DialogueConfig.MaxDistance = 20

DialogueConfig.Conversations = {
	-- TEST: the Enchantments shopkeeper on plot 2,8.
	Enchanter = {
		Name = "Enchanter",
		Start = "Hello",
		Nodes = {
			Hello = {
				Text = "Ah, a visitor! I sell magic enchantments. Want to take a look?",
				Choices = {
					{ Text = "Show me the shop!", Action = "OpenEnchantShop" },
					{ Text = "What are enchantments?", Next = "Explain" },
					{ Text = "Bye", Action = "Close" },
				},
			},
			Explain = {
				Text = "Enchantments give you special powers! Buy them with Gems, then equip them from your inventory.",
				Choices = {
					{ Text = "How do I get Gems?", Next = "Gems" },
					{ Text = "Show me the shop!", Action = "OpenEnchantShop" },
					{ Text = "Bye", Action = "Close" },
				},
			},
			Gems = {
				Text = "Sell fish at the merchant, or look out for Gems popping out when you chop and mine!",
				Choices = {
					{ Text = "Show me the shop!", Action = "OpenEnchantShop" },
					{ Text = "Thanks!", Action = "Close" },
				},
			},
		},
	},
}

function DialogueConfig.Get(Id)
	return DialogueConfig.Conversations[Id]
end

return DialogueConfig
