-- PlotSignConfig.luau
--
-- The gamepass SIGNS standing on the island tiles: a board per pass, each one a card from the
-- Exclusive Shop planted in the world.
--
-- THE ART IS NOT HERE. No icon, no title, no description. Those are authored ONCE, on the gamepass
-- cards in ExclusiveShopMenu, and a sign copies them from its card at runtime. Writing them here as
-- well would give every pass two descriptions, and the first time one is reworded they would disagree
-- - with the shop, the copy players read far more often, being the one that is right. So this file
-- holds only the NAMES needed to find both halves, and what OWNED looks like.
--
-- WHICH PASS a sign sells is a "PassName" ATTRIBUTE on the sign model, exactly as the shop's cards
-- carry it - so a sign is repointed in Studio without touching code, and the sign and the card it
-- copies are matched by the same key rather than by a name table that has to be kept in step.
--
-- THE TAG is how the client finds them. A sign arrives with its TILE, which is cloned in when that
-- plot is bought, so there is no single moment at which they can all be scanned for. CollectionService
-- announces each one as it lands, the same way resource nodes and item spawns are picked up.
--
-- ADDING A FOURTH SIGN needs no code: tag the model, set its PassName, and it is bound on sight.

local PlotSignConfig = {}

PlotSignConfig.Tag = "GamepassSign"

-- Deliberately the SAME attribute name the shop's cards use. One word means one thing across the
-- game: "this thing sells that pass".
PlotSignConfig.PassAttribute = "PassName"

-- WHAT THE SIGN IS MADE OF (Assets.GAME.Plot.<coords>.<name>Sign.Part.SurfaceGui):
--   Title       the big line
--   Info        the description under it
--   ImageLabel  the art on the left
--   Buy         the button frame - ActualButton is what is pressed, TextLabel is what it says,
--               and its UIGradient is the green that greys out once the pass is owned
PlotSignConfig.TitleName = "Title"
PlotSignConfig.InfoName = "Info"
PlotSignConfig.IconName = "ImageLabel"
PlotSignConfig.BuyFrameName = "Buy"
PlotSignConfig.BuyButtonName = "ActualButton"
PlotSignConfig.BuyLabelName = "TextLabel"

-- WHAT THE CARD IS MADE OF (GameUI.ExclusiveShopMenu..Gamepass_*):
-- Different names for the same three things, which is the whole reason both sets are written down.
PlotSignConfig.ShopMenuName = "ExclusiveShopMenu"
PlotSignConfig.CardTitleName = "Title"
PlotSignConfig.CardSubtitleName = "Subtitle"
PlotSignConfig.CardIconName = "Icon"

-- OWNED.
--
-- The same two greys ExclusiveShopController paints onto an owned card's buy button, so a pass the
-- player has bought looks the same on the sign as it does in the shop. If that grey is ever restyled,
-- it is restyled in both places - they are written out rather than shared because the shop's is inline
-- in its painter, and reaching across from a config into a controller to read it would be worse than
-- the duplication.
PlotSignConfig.OwnedText = "OWNED"
PlotSignConfig.OwnedGradientTop = Color3.fromRGB(214, 214, 222)
PlotSignConfig.OwnedGradientBottom = Color3.fromRGB(160, 160, 172)

-- HOW FAR THE BUY BUTTON GROWS UNDER THE CURSOR.
--
-- The same 1.06 the Exclusive Shop's cards use, so a sign's button feels like the shop's rather than
-- like its own thing. The grow itself is MenuButtonize's, driven off a UIScale authored under the Buy
-- frame - shared rather than hand-rolled here so a change to how a RIVET button feels reaches this too.
PlotSignConfig.HoverScale = 1.06

-- THE STAR BURST on a press, the one the inventory, achievements, upgrades and rewards buttons throw.
--
-- SIX stars, the rewards CLAIM count rather than the bottom bar's three: buying a pass is the bigger
-- moment of the two.
--
-- THE SCALE IS NOT THE MENUS' 0.55, and it has to be different. ButtonSparkle sizes a star as a
-- FRACTION OF THE FRAME it is given, and the template carries a 1:1 aspect constraint - so on a frame
-- that is much wider than it is tall, the square star collapses to the HEIGHT. This button is 110 x 28
-- on its canvas, and the menus' figure lands a star of:
--
--   0.55 ->  3.8px   (14% of the button's height - invisible from any distance)
--   1.00 ->  6.9px
--   1.50 -> 10.3px
--   2.00 -> 13.8px   (50% - reads the way a menu sparkle does against its own button)
--
-- Emitted into the BUY FRAME, not the ActualButton inside it - ButtonSparkle scatters the stars from
-- the bounds of whatever it is handed, and the button is an invisible full-size child.
PlotSignConfig.SparkleCount = 6
PlotSignConfig.SparkleScale = 2.0

-- Seconds to wait for the sign's SurfaceGui after the tag announces the model.
--
-- The tag lands with the MODEL, which is not the same moment its children are all there - under
-- streaming a tile arrives in pieces. Binding on the first look would miss the button and the sign
-- would stay dead for the session.
PlotSignConfig.GuiWaitSeconds = 10

-- Seconds to wait for the player attribute the server sets once it has finished asking Roblox about
-- every pass. Until then the owned list is whatever had resolved, which is why a player who owns a
-- pass can still be shown a live Purchase button - see the re-ask in PlotSignController.
PlotSignConfig.PassesLoadedTimeout = 30

-- HOW LONG TO KEEP LOOKING FOR THE SHOP MENU  (v3.9.62)
--
-- This used to be two bounded WaitForChild calls of 20 seconds each, and a timeout RETURNED - which
-- skipped RefreshAll, the only thing that ever copies art onto signs bound before the menu resolved.
-- One slow load therefore left every sign on its authored placeholder for the whole session with no
-- retry anywhere. A full server building six islands is exactly when GameUI is slowest to finish, so
-- those twenty seconds were being spent at the worst possible moment.
PlotSignConfig.ShopMenuWaitSeconds = 120

-- HOW OFTEN THE REPAIR SWEEP RUNS  (v3.9.62)
--
-- Every failure path in Bind gives up for the session: a SurfaceGui that missed GuiWaitSeconds, a
-- missing Buy button, a card the menu did not hold yet. The sweep re-attempts them, and re-copies the
-- art onto any sign still wearing the placeholder below. It does nothing once every sign is bound and
-- carrying real art, and there are only four signs per island, so it is cheap to leave running.
PlotSignConfig.RepairSeconds = 5

-- What an unpainted sign is wearing: Roblox's own placeholder, which is what the sign models are
-- authored with. The repair sweep treats this (and an empty string) as "the copy never landed".
PlotSignConfig.PlaceholderImage = "rbxasset://textures/ui/GuiImagePlaceholder.png"

return PlotSignConfig
