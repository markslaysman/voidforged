-- One persistent shared NPC owns scheduling and server records.
local C=require("angling_config")
local S=require("angling_store")
local A=require("angling")
local H={}
function H.ready()
  if not C.enabled or not C.source_hook_installed or C.instance_version~=77 or C.zone_id~=69 or C.zone~="oot" then return false end
  local n,t=C.normal_table,C.current_table
  if n.junk+n.common+n.uncommon+n.spectral~=100 or t.junk+t.era+t.fabled~=100 then return false end
  if C.points_per_mark<=0 or C.stop_length_sec<=0 or C.boarding_window_min<=0 then return false end
  for _,id in ipairs({C.currency,C.captain,C.marker,C.leviathan_npc,C.rod,C.bait,
      C.leviathan_trophy,C.final_rod,C.instance_version}) do if id<=0 then return false end end
  for _,id in pairs(C.titles) do if id<=0 then return false end end
  for _,l in pairs(C.lures) do if l.item<=0 or l.spell<=0 then return false end end
  for _,k in ipairs(C.stop_pool) do
    local p=C.pages[k]
    if not p or p.title<=0 or p.trophy<=0 or p.reward<=0 or #(C.locations[k] or {})~=4 then return false end
  end
  return #(C.locations.unbound or {})==4 and C.min_crew>=1 and C.max_crew>=C.min_crew
    and C.stops_per_voyage>0 and C.stops_per_voyage<=#C.stop_pool and C.missions_per_voyage<=6
    and C.boarding_window_min<C.voyage_every_min
end
local function open(now,deadline)
  S.put("queue",{deadline=deadline,crew={}})
  eq.world_wide_message(15,"Captain Brinewright is boarding for Timestream Angling! Say 'angling' to the event host. Departure in "..math.ceil((deadline-now)/60).." minutes.")
end
local function launch(npc,crew,now)
  local duration=C.stops_per_voyage*(C.stop_length_sec+C.current_length_sec+C.sail_length_sec)+C.hidden_stop_sec+C.instance_padding_sec
  local id=eq.create_instance(C.zone,C.instance_version,duration)
  if not id or id<=0 then
    for _,p in ipairs(crew) do eq.cross_zone_message_player_by_char_id(15,p.id,"The voyage could not launch.") end
    return
  end
  local assigned={}
  for _,p in ipairs(crew) do
    eq.assign_to_instance_by_char_id(id,p.id)
    if eq.check_instance_by_char_id(id,p.id) then table.insert(assigned,p)
    else eq.cross_zone_message_player_by_char_id(15,p.id,"Boarding failed. Please contact a GM.") end
  end
  if #assigned<C.min_crew then eq.destroy_instance(id); return end
  local v=A.new(assigned,now)
  v.id,v.run,v.expires=id,"run_"..now.."_"..id,now+duration
  v.home={eq.get_zone_id(),npc:GetX(),npc:GetY(),npc:GetZ(),npc:GetHeading()}
  S.put(v.run,v)
  S.put("instance_"..id,v.run)
  local active=S.get("active",{})
  table.insert(active,v.run)
  S.put("active",active)
  for _,p in ipairs(assigned) do
    S.put("ticket_"..p.id,{run=v.run})
    eq.cross_zone_move_instance_by_char_id(p.id,id,unpack(C.locations[v.route[1]]))
  end
end
local function records()
  local active=S.get("active",{})
  local board=S.get("best",{})
  local dirty=false
  for i=#active,1,-1 do
    local run=active[i]
    local v=S.get(run)
    if v and os.time()>=v.expires and v.phase~="done" then
      v.phase="done" -- abandoned zone, pay banked score only
      S.put(run,v)
    end
    if v and v.phase=="done" then
      for _,p in ipairs(v.crew) do
        local key="ticket_"..p.id
        local ticket=S.get(key)
        if ticket and ticket.run==run and not ticket.reserved and not ticket.claim and os.time()>=v.deadline+30 then
          -- Keep a compact claim even if the crew never logs in again.
          ticket.claim={score=p.score,marks=A.marks(v,p,p.finished),landed=v.landed}
          S.put(key,ticket)
        end
        if not v.ranked then
          table.insert(board,{name=p.name,score=p.score,id=p.id,run=run})
        end
      end
      if not v.ranked then
        table.sort(board,function(a,b) return a.score>b.score end)
        while #board>C.best_board_size do table.remove(board) end
        S.put("best",board)
        v.ranked=true
        S.put(run,v)
      end
      if os.time()>=v.deadline+30 then
        if S.get("instance_"..v.id)==run then S.put("instance_"..v.id,nil) end
        S.put(run,nil)
        table.remove(active,i)
        dirty=true
      end
    end
  end
  if dirty then S.put("active",active) end
end
function H.tick(npc)
  local now=os.time()
  if now>=(H.next_scan or 0) then records(); H.next_scan=now+5 end
  if not H.ready() then return end
  local q=S.get("queue")
  if q and now>=q.deadline then
    S.put("queue",nil)
    local crew={}
    for _,p in ipairs(q.crew) do
      if not S.get("ticket_"..p.id) then table.insert(crew,p) end
      if #crew==C.max_crew then launch(npc,crew,now); crew={} end
    end
    if #crew>=C.min_crew then launch(npc,crew,now)
    else
      for _,p in ipairs(crew) do eq.cross_zone_message_player_by_char_id(15,p.id,"Too few anglers to sail.") end
    end
  elseif not q then
    local period=C.voyage_every_min*60
    local deadline=now-now%period+period
    if deadline-now<=C.boarding_window_min*60 then open(now,deadline) end
  end
end
function H.say(e)
  local c,msg=e.other,e.message:lower()
  local id=c:CharacterID()
  if msg=="hail" then
    S.tell(c,"Say 'angling' to board, rejoin or claim marks, 'lures' for tackle, 'fish log' for your journal or 'angling best' for records.")
    return false -- let the shared host continue its greeting
  elseif msg=="fish log" then S.log(c)
  elseif msg=="angling best" then
    local board=S.get("best",{})
    if #board==0 then S.tell(c,"No voyages recorded yet.") end
    for i,p in ipairs(board) do S.tell(c,i..". "..p.name.." - "..p.score) end
  elseif msg=="angling" or msg=="angling start" or msg=="lures" or msg:match("^buy lure ") then
    local q=S.get("queue")
    local ticket=S.get("ticket_"..id)
    if ticket and msg=="angling" then
      local v=S.get(ticket.run)
      if ticket.reserved then S.tell(c,"Your ticket needs GM review.")
      elseif ticket.claim then S.pay(c,{run=ticket.run,landed=ticket.claim.landed},{id=id,score=ticket.claim.score})
      elseif not v then S.tell(c,"Your ticket needs GM review.")
      elseif v.phase=="done" then S.pay(c,v,A.member(v,id))
      elseif v.expires>os.time() and eq.check_instance_by_char_id(v.id,id) then
        c:MovePCInstance(C.zone_id,v.id,unpack(C.locations[A.site(v)]))
      else S.tell(c,"Awaiting the captain's tally.") end
    elseif not H.ready() then S.tell(c,"The voyage is offline.")
    elseif msg=="angling start" and c:GetGM() then
      if q then S.tell(c,"Boarding is already open.")
      else open(os.time(),os.time()+C.boarding_window_min*60) end
    elseif c:GetLevel()<C.min_level then S.tell(c,"Requires level "..C.min_level..".")
    elseif msg=="angling" then
      if not q or os.time()>=q.deadline then S.tell(c,"Boarding is closed.")
      elseif A.member(q,id) then S.tell(c,"Already on the roster.")
      else
        table.insert(q.crew,{id=id,name=c:GetCleanName()})
        S.put("queue",q)
        S.supply(c)
        S.tell(c,"You're aboard. Equip a fishing pole and stow your bait.")
      end
    elseif msg=="lures" then
      for k,l in pairs(C.lures) do S.tell(c,"Say 'buy lure "..k.."' for "..l.cost.." marks.") end
    else
      local l=C.lures[msg:match("^buy lure (%a+)$")]
      if l and c:GetAlternateCurrencyValue(C.currency)>=l.cost then
        c:AddAlternateCurrencyValue(C.currency,-l.cost)
        c:SummonItem(l.item,1)
      else S.tell(c,"Check the lure name and your marks.") end
    end
  else return false end
  return true
end
return H


