# Timestream Angling: fishing-spot /loc survey (GM, test client)

Fill `locations` in quests/lua_modules/angling_config.lua as `{x, y, z, heading}` in SERVER order.
Standard `/loc` prints **Y, X, Z** - swap the first two. Use `#loc` (shows heading) if you can.

For each of the 7 spots, in Ocean of Tears:
- [ ] Stand on dry footing, facing fishable water; a cast succeeds (fishing works here).
- [ ] Room for 24 characters; captain stands 5 units east - not in water or a wall.
- [ ] Ring of 8 markers at radius 35 sits on/over water (Timecurrent wisps).
- [ ] Unbound only: room for the Leviathan (size 18) in water in front of the crew.

| Key | Era | x | y | z | heading |
|---|---|---|---|---|---|
| drowned_bell (also the boarding dock) | Age of Scale | | | | |
| ssra_shallows | Shissar | | | | |
| combine_reach | Combine | | | | |
| coldain_floe | Coldain winter | | | | |
| discord_shore | Discord | | | | |
| ashen_tomorrow | future | | | | |
| unbound (hidden Leviathan stop) | none | | | | |

No guessed coordinates. The event stays disabled until all 7 are filled.
