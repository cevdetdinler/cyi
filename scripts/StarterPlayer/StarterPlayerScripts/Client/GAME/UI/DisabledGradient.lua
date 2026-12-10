-- DisabledGradient.luau
-- The grey a button wears when pressing it would do nothing.
--
-- ONE DEFINITION, because there were three and they had drifted: the processor's PROCESS button was
-- 191 -> 138, the central upgrade rows were 150,150,158 lerped a quarter toward black, and the axe and
-- pickaxe stands were 150 -> 90. Three greys for one meaning, and no way to tell which was intended.
-- The processor's is the one kept - it is the lightest, and it is the one that still reads as a button
-- rather than as a hole in the panel.
--
-- ORIENTATION IS NOT A DETAIL. A UIGradient's keypoint 0 sits at whichever end its Rotation puts it,
-- so handing the same sequence to two buttons rotated opposite ways renders one light-on-top and the
-- other dark-on-top. The upgrade rows are authored at -90 and everything else at 90, which is exactly
-- that case - and why they are authored dark-to-light while the processor is light-to-dark. So ask For
-- the gradient rather than reading Sequence directly, and the light end always lands at the top.
--
-- The BACKGROUND matters too: a UIGradient MULTIPLIES what is under it, so this grey is only this grey
-- on a WHITE BackgroundColor3. All three buttons are authored white; a coloured one would need its
-- background neutralised as well, which is what the processor does with its own DisabledColor.
--
-- API:
--   DisabledGradient.For(Gradient) -> ColorSequence
--   DisabledGradient.Sequence  light -> dark  (keypoint 0 at the top, Rotation 90)
--   DisabledGradient.Reversed  dark -> light  (keypoint 0 at the bottom, Rotation -90)

local Light = Color3.fromRGB(191, 191, 191)
local Dark = Color3.fromRGB(138, 138, 138)

local DisabledGradient = {}

DisabledGradient.Sequence = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Light),
	ColorSequenceKeypoint.new(1, Dark),
})

DisabledGradient.Reversed = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Dark),
	ColorSequenceKeypoint.new(1, Light),
})

-- Whichever of the two puts the LIGHT end at the top of this particular gradient.
--
-- Rotation is the angle the gradient runs at, with screen Y pointing DOWN - so a positive sine means
-- it runs downward and keypoint 0 is the top end. A horizontal gradient (sine 0) has no top end to get
-- wrong and takes the plain sequence.
function DisabledGradient.For(Gradient)
	local Rotation = (Gradient and tonumber(Gradient.Rotation)) or 0
	if math.sin(math.rad(Rotation)) < 0 then
		return DisabledGradient.Reversed
	end
	return DisabledGradient.Sequence
end

return DisabledGradient
