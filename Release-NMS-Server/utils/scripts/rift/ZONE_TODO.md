# Custom zone tracker (outstanding work)

Updated 2026-12-14. Zone list itself: CUSTOM_ZONES.md.

| Zone | Name | Status | Outstanding | Owner |
|---|---|---|---|---|
| 920 | vfstormwindjail (Stockades) | Live | Nothing open ("perfect") | - |
| 921 | vfrazorfenkraul (Razorfen Kraul) | Live, confirmed good in game 12-15 | Exact WoW mob spots + cave-floor start. Remember: #reload zone_data global after start changes | - |
| 922 | vfrazorfendowns (Razorfen Downs) | Live, confirmed good in game 12-15 | Checked 12-15: no roof mobs, start on floor, no trigger mobs. Only boss present is Glutton (Tuten'kash, Mordresh, Amnennar etc. missing: 96 of the WoW spawns kept) | Claude, if wanted |
| 923 | vfunderbog (Underbog) | Live | Done 12-15: invisible dummy + AOI trigger bat removed (139 spawns). Critters (Adder, Maggot, Toad) kept | - |
| 924 | vfsteamvault (Steamvault) | Live | Confirmed good 12-15 | - |
| 925 | vfslavepens (Slave Pens) | Live | Confirmed good 12-15 | - |
| 926 | vfazjolnerub (Azjol-Nerub) | Live 12-15 (81 spawns), PARKED | User: leave as is for now. Possible: some webs may block doorways (web walls vs web bridges, check before making webs walk-through) | Parked |
| 920-923 | older WoW zones | Live | Apply non-monster skip review (triggers, holiday NPCs, captives) | Claude, needs go |
| all | WoW imports | Tool | DONE 12-15: wow_spawns.py --modf (exact placement, real heights) + find_modf.py. Use for 926, 927 and every new import | - |
| 927 | vfdraktharon (Drak'Tharon Keep) | Live 12-15 (112 spawns) | User: copy client files, check arrival point (estimated entrance) | User test |
| 917 | vfnexus (The Nexus) | Built 12-15, NOT deployed (handed to ops) | 177 real spawns (241 placed, exact WoW spots), PoK lighting, 353 props; arrival point is a guess (nearest kept spot to estimated entrance) | Ops deploy, user check start |
