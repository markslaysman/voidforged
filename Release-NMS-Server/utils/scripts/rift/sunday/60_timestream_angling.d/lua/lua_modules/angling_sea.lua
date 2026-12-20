local A=require("angling")
local C=require("angling_config")
local S=require("angling_store")
local F=require("angling_fish")
local Sea={}
local function voyage()
  local id=eq.get_zone_instance_id()
  if id<=0 or eq.get_zone_id()~=C.zone_id or eq.get_zone_instance_version()~=C.instance_version then return end
  local run=S.get("instance_"..id)
  if run then return S.get(run) end
end
local function client(p)
  local c=eq.get_entity_list():GetClientByCharID(p.id)
  if c.valid and not c:IsLD() then return c end
end
local function each(v,fn)
  for _,p in ipairs(v.crew) do
    local c=client(p)
    if c then fn(c,p) end
  end
end
local function say(v,msg) each(v,function(c) S.tell(c,msg) end) end
local function place(c,v)
  local loc=C.locations[A.site(v)]
  c:MovePCInstance(C.zone_id,v.id,unpack(loc))
end
local function home(c,v) c:MovePC(unpack(v.home)) end
local function ring(v)
  eq.depop_all(C.marker)
  eq.depop_all(C.leviathan_npc)
  if v.current==0 then return end
  local l=C.locations[A.site(v)]
  for i=1,C.ring_count do
    local a=i*2*math.pi/C.ring_count
    eq.spawn2(C.marker,0,0,l[1]+math.cos(a)*C.ring_radius,l[2]+math.sin(a)*C.ring_radius,l[3],0)
  end
  if v.line>0 then eq.spawn2(C.leviathan_npc,0,0,l[1]+C.ring_radius,l[2],l[3],0) end
end
function Sea.enter(c)
  local v=voyage()
  if not v then return end
  if not A.member(v,c:CharacterID()) or v.phase=="done" then return home(c,v) end
  local l=C.locations[A.site(v)]
  if not eq.get_entity_list():GetNPCByNPCTypeID(C.captain).valid then
    eq.spawn2(C.captain,0,0,l[1]+5,l[2],l[3],l[4])
    ring(v)
  end
  local names={}
  for i,k in ipairs(v.route) do names[i]=F[k].name end
  S.tell(c,table.concat(names," -> "))
  local goals=A.goals(v)
  for _,m in ipairs(v.missions) do S.tell(c,goals[m]) end
  S.tell(c,F[A.site(v)].name.." | "..v.phase.." | "..math.max(0,v.deadline-os.time()).."s remaining")
  if (c:GetX()-l[1])^2+(c:GetY()-l[2])^2>C.cast_radius^2 then place(c,v) end
end
function Sea.tick(npc)
  local v=voyage()
  if not v then return end
  local old=v.stop
  if A.advance(v,os.time()) then
    if v.phase=="done" then
      each(v,function(_,p) p.finished=true end)
    end
    S.put(v.run,v)
    ring(v)
    if v.phase~="fish" then
      for i,p in ipairs(A.ranks(v)) do
        if v.phase=="done" or i<=C.leaders then say(v,i..". "..p.name.." - "..p.score) end
      end
    end
    if v.phase=="sail" then say(v,"Lines up! We sail for "..F[v.route[v.stop+1] or "unbound"].name..".")
    elseif v.phase=="done" then
      if v.line>0 then say(v,"The Leviathan slips beneath the waves.") end
      for _,m in ipairs(v.missions) do say(v,(v.met[m] and "Met: " or "Missed: ")..A.goals(v)[m]) end
    elseif old~=v.stop then
      local l=C.locations[A.site(v)]
      npc:SendTo(l[1]+5,l[2],l[3])
      each(v,function(c) place(c,v) end)
      say(v,F[A.site(v)].name..". Cast away!"..(v.line>0 and " Line: "..v.line or ""))
    else say(v,"The Timecurrent fades.") end
  end
  if v.phase=="done" then
    each(v,function(c,p) S.pay(c,v,p); home(c,v) end)
    eq.stop_timer("angling")
  end
end
function Sea.cast(c,success)
  local v=voyage()
  if not v then return end
  local l=C.locations[A.site(v)]
  if (c:GetX()-l[1])^2+(c:GetY()-l[2])^2+(c:GetZ()-l[3])^2>C.cast_radius^2 then return end
  local lure
  for k,b in pairs(C.lures) do
    if c:FindBuff(b.spell) then
      if lure then c:BuffFadeBySpellID(b.spell) else lure=k end
    end
  end
  local before={}
  for _,m in ipairs(v.missions) do before[m]=v.met[m] end
  local r=A.cast(v,c:CharacterID(),os.time(),success,lure)
  if not r then return end
  S.put(v.run,v)
  local p=A.member(v,c:CharacterID())
  if r.failed then return S.tell(c,"Patience: "..p.patience) end
  S.catch(c,r)
  S.tell(c,r.name.." +"..r.points.." | Score "..p.score..(v.line>0 and " | Line "..v.line or ""))
  if r.open then ring(v); say(v,p.name.." opened a Timecurrent! "..(v.current-os.time()).." seconds.") end
  if r.landed then eq.depop_all(C.leviathan_npc); say(v,"Leviathan landed! +"..C.points.leviathan.." each.") end
  for _,m in ipairs(v.missions) do
    if v.met[m] and not before[m] then say(v,"Mission met: "..A.goals(v)[m]) end
  end
end
return Sea
