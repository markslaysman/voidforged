local C = {
  zone_id = 69,
  currency = 4, -- Hold the Line Chronal Marks (alt currency 4, laststand_config.lua)
  captain = 1210300, marker = 1210301, leviathan_npc = 1210302,
  rod = 0, bait = 0, bait_count = 100, leviathan_trophy = 0,
  -- Each page maps to { trophy=item ID, reward=item ID, title=title set ID }.
  pages = {},
  titles = { angler=0, tearcatcher=0, leviathan=0, keeper=0 },
  final_rod = 0, title_score = 1000,
  -- Each location is {x,y,z,heading} in server order. Include "unbound".
  locations = {
    drowned_bell={}, ssra_shallows={}, combine_reach={}, coldain_floe={},
    discord_shore={}, ashen_tomorrow={}, unbound={}
  },
  cast_radius = 100, ring_radius = 35, ring_count = 8,
  stop_target = 4, current_target = 2, uncommon_target = 3, last_target = 3,
  instance_padding_sec = 600, tick_ms = 1000, leaders = 3,
  source_hook_installed = false,
  enabled            = false,
  min_level          = 1,      -- user 12-19: no combat, no level requirement
  zone               = "oot",
  instance_version   = 77,      -- dedicated event-only version

  -- schedule and crew
  voyage_every_min   = 60,
  boarding_window_min = 10,
  min_crew           = 1,
  max_crew           = 24,     -- a second instance opens past this

  -- voyage shape
  stops_per_voyage   = 3,
  stop_length_sec    = 420,
  sail_length_sec    = 60,
  hidden_stop_enabled = true,
  hidden_stop_sec    = 300,
  stop_pool = { "drowned_bell", "ssra_shallows", "combine_reach",
                "coldain_floe", "discord_shore", "ashen_tomorrow" },

  -- catch chances (percent) and points
  normal_table = { junk = 10, common = 65, uncommon = 22, spectral = 3 },
  current_table = { junk = 10, era = 89, fabled = 1 },
  points = { junk = 2, common = 8, uncommon = 25, spectral = 15,
             era = 60, fabled = 300, leviathan = 500 },

  -- timecurrent
  current_length_sec = 120,
  currents_per_stop  = 1,
  extend_stop_for_late_current = true,

  -- patience
  patience_max       = 10,
  patience_points    = 3,

  -- lures: buff spell IDs, mark cost, effect
  lures = {
    chrono  = { item = 0, spell = 0, cost = 1, spectral_chance = 6 },
    deepline = { item = 0, spell = 0, cost = 2, fabled_chance = 2 },
    steady  = { item = 0, spell = 0, cost = 1, patience_points = 5 },
  },
  lure_length_sec    = 420,

  -- leviathan
  leviathan_line_per_crew = 30,
  leviathan_pull = { normal = 1, era = 3 },

  -- missions
  missions_per_voyage = 3,

  -- rewards (HtL marks)
  marks_finish       = 4,
  points_per_mark    = 75,
  marks_per_mission  = 2,
  marks_leviathan    = 5,
  marks_top_score    = 2,
  top_score_min_crew = 3,

  -- scoreboard
  best_board_size    = 10,
}

-- Reserve consecutive ranges in the content DB before generating SQL.
C.first_item = 982000  -- 19 items
C.first_spell = 44905 -- 7 spells
C.first_title = 300500 -- 10 title sets
C.illusion_ticks = 600
C.illusions = {drowned_bell=89, ssra_shallows=217, discord_shore=396, ashen_tomorrow=85}
C.rod_models = {combine_reach="IT63", coldain_floe="IT63", final="IT63"}
C.captain_race, C.marker_race, C.leviathan_race = 1,69,61
function C.allocate()
  if C.first_item<=0 or C.first_spell<=0 or C.first_title<=0 then return end
  local i,s,t=C.first_item,C.first_spell,C.first_title
  C.rod,C.bait,C.leviathan_trophy,C.final_rod=i,i+1,i+2,i+3
  C.titles={angler=t,tearcatcher=t+1,leviathan=t+2,keeper=t+3}
  for j,k in ipairs({"chrono","deepline","steady"}) do
    C.lures[k].item,C.lures[k].spell=i+3+j,s+j-1
  end
  local next_spell=s+3
  -- Preserve this ordering across revisions. These IDs are persistent.
  for j,k in ipairs({"drowned_bell","ssra_shallows","combine_reach","coldain_floe","discord_shore","ashen_tomorrow"}) do
    C.pages[k]={trophy=i+5+2*j,reward=i+6+2*j,title=t+3+j}
    if C.illusions[k] then C.pages[k].spell=next_spell; next_spell=next_spell+1 end
  end
end
C.allocate()
return C

