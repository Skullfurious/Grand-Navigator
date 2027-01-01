Changed
- Pins on nine surveyed spiral towers prefer the upper deck. Supplied heights and nearby stationary NPC anchors take priority.
- Follow stairs using recent movement in surveyed Stormwind and Ironforge interiors and Undercity. Recheck the floor after jumps, lift exits and changes of direction.
- Keep guidance active when the destination is above or below the player.
- Check promising walking links from both ends of a trip. Consider lifts when the coarse map cannot connect the destination. Cache walking distances independently of speed.
- Preserve the starting floor on long walks, repair failed height transitions and clear stale guidance when the player leaves the route during planning.
- Avoid Enemies now considers visible hostile creatures when the client provides their positions. Nearby threats can trigger local replanning. The existing town avoidance setting controls both.
- Skip redundant search edges while preserving separate arrival heights on steep ground.

Fixed
- Clear the final walking route and pending previews when a trip ends. Discard orphaned trip legs and expire API destinations on a fresh login.
- Allow complete routes to replace shorter partial routes. Check distance to the actual shore or partial endpoint before ending guidance.
- Show drop, landing, water transition and ride markers even with world map endpoint dots hidden. Label tram boarding stops.
- Preserve water segments during route repairs.
