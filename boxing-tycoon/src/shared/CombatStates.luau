--[[
	Every state a fighter can be in. The server's combat rules move fighters
	between these; the client reads the current one from the character's
	"CombatState" attribute to pick poses, movement speed and HUD prompts.

	  Idle         free to act
	  Windup       a punch is on its way (can be interrupted: counter hit)
	  Recovery     after a punch or slip, before the next action
	  Blocking     holding guard
	  Slipping     mid-dodge
	  HitStun      just got hit cleanly
	  BlockStun    just blocked a punch
	  GuardBroken  blocked with no stamina left; wide open
	  KnockedDown  on the canvas, mashing to get up
	  Standing     just got up; can't act or be hit for a moment
	  KO           knocked out
]]

local List = {
	"Idle",
	"Windup",
	"Recovery",
	"Blocking",
	"Slipping",
	"HitStun",
	"BlockStun",
	"GuardBroken",
	"KnockedDown",
	"Standing",
	"KO",
}

local Set = {}
for _, name in List do
	Set[name] = true
end

-- States where the fighter is on the floor or otherwise out of the exchange.
local Down = { KnockedDown = true, Standing = true, KO = true }

return {
	List = List,
	Set = Set,
	Down = Down,
}
