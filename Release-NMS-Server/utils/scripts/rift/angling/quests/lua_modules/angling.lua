local C = require("angling_config")
local F = require("angling_fish")
local A = {}

local function draw(pool,n,random)
  local copy,out = {},{}
  for i,v in ipairs(pool) do copy[i]=v end
  for i=1,n do out[i]=table.remove(copy,random(#copy)) end
  return out
end

function A.new(crew,now,random)
  random = random or math.random
  local v = {crew=crew, route=draw(C.stop_pool,C.stops_per_voyage,random),
    missions=draw({"school","currents","rare","last","fabled","pair"},C.missions_per_voyage,random),
    phase="fish",stop=1,deadline=now+C.stop_length_sec,current=0,opened=0,
    tides=0,rare=0,count=0,common={},met={},line=0}
  for _,p in ipairs(crew) do p.score,p.patience,p.last=0,0,0 end
  return v
end

function A.member(v,id)
  for _,p in ipairs(v.crew) do if p.id==id then return p end end
end

function A.site(v) return v.route[v.stop] or "unbound" end

function A.goals(v)
  local n=#v.crew
  return {school="Catch "..C.stop_target*n.." fish at one stop",
    currents="Open "..C.current_target.." Timecurrents",
    rare="Land "..C.uncommon_target*n.." uncommon fish",
    last="Each angler lands "..C.last_target.." fish at the last regular stop",
    fabled="Catch a fabled fish",pair="Find both common fish at one stop"}
end

function A.ranks(v)
  local list={}
  for i,p in ipairs(v.crew) do list[i]=p end
  table.sort(list,function(a,b)
    if a.score==b.score then return a.id<b.id end
    return a.score>b.score
  end)
  return list
end

function A.marks(v,p,here)
  local marks=math.floor(p.score/C.points_per_mark)
  if not here then return marks end
  marks=marks+C.marks_finish
  for _,m in ipairs(v.missions) do if v.met[m] then marks=marks+C.marks_per_mission end end
  if v.landed then marks=marks+C.marks_leviathan end
  if #v.crew>=C.top_score_min_crew and p.score==A.ranks(v)[1].score then
    marks=marks+C.marks_top_score
  end
  return marks
end

-- Consume elapsed phases using absolute deadlines, including after a zone reload.
function A.advance(v,now)
  local changed=false
  while v.phase~="done" and now>=v.deadline do
    changed=true
    v.current=0
    if v.phase=="sail" then
      v.stop=v.stop+1
      v.phase="fish"
      v.opened,v.count,v.common=0,0,{}
      if v.stop>#v.route then
        v.line=C.leviathan_line_per_crew*#v.crew
        v.deadline=v.deadline+C.hidden_stop_sec
        v.current=v.deadline
      else v.deadline=v.deadline+C.stop_length_sec end
    elseif v.stop<#v.route or (v.stop==#v.route and C.hidden_stop_enabled and v.tides==#v.route) then
      v.phase="sail"
      v.deadline=v.deadline+C.sail_length_sec
    else v.phase="done" end
  end
  if v.current>0 and now>=v.current then v.current=0; changed=true end
  return changed
end

function A.tier(current,lure,roll)
  local t=current and C.current_table or C.normal_table
  if roll<=t.junk then return "junk" end
  if current then
    local chance=lure=="deepline" and C.lures.deepline.fabled_chance or t.fabled
    return roll>100-chance and "fabled" or "era"
  end
  local chance=lure=="chrono" and C.lures.chrono.spectral_chance or t.spectral
  if roll>100-chance then return "spectral" end
  if roll>100-chance-t.uncommon then return "uncommon" end
  return "common"
end

function A.cast(v,id,now,success,lure,random)
  local p=A.member(v,id)
  if not p or v.phase~="fish" or now>=v.deadline then return end
  if not success then
    p.patience=math.min(C.patience_max,p.patience+1)
    return {failed=true}
  end
  random=random or math.random
  local tier=A.tier(now<v.current,lure,random(100))
  local r={tier=tier,page=A.site(v),name=F.spectral}
  if tier=="junk" then r.page="junk"; r.index=random(#F.junk)
  elseif tier=="spectral" then
    if v.opened<C.currents_per_stop then
      r.open=true
      if v.opened==0 then v.tides=v.tides+1 end
      v.opened=v.opened+1
      v.current=now+C.current_length_sec
      if C.extend_stop_for_late_current then v.deadline=math.max(v.deadline,v.current) end
      v.current=math.min(v.current,v.deadline)
      v.met.currents=v.tides>=C.current_target
    end
  else
    if r.page=="unbound" then r.page=C.stop_pool[random(#C.stop_pool)] end
    if tier=="common" then
      r.index=random(2)
      v.common[tostring(r.index)]=true
      if v.common["1"] and v.common["2"] then v.met.pair=true end
    elseif tier=="uncommon" then
      r.index=2+random(2)
      v.rare=v.rare+1
      v.met.rare=v.rare>=#v.crew*C.uncommon_target
    elseif tier=="era" then r.index=5
    else r.index=6; v.met.fabled=true end
  end
  if r.index then r.name=F[r.page][r.index][1] end
  r.points=C.points[tier]+p.patience*(lure=="steady" and C.lures.steady.patience_points or C.patience_points)
  p.score,p.patience=p.score+r.points,0
  if tier~="junk" then
    v.count=v.count+1
    if v.count>=#v.crew*C.stop_target then v.met.school=true end
    if v.stop==#v.route then
      p.last=p.last+1
      v.met.last=true
      for _,other in ipairs(v.crew) do if other.last<C.last_target then v.met.last=false end end
    end
  end
  if v.line>0 then
    v.line=math.max(0,v.line-(tier=="era" and C.leviathan_pull.era or C.leviathan_pull.normal))
    if v.line==0 then
      v.landed,r.landed=true,true
      for _,other in ipairs(v.crew) do other.score=other.score+C.points.leviathan end
    end
  end
  return r
end

function A.record(log,r)
  if not r.index then return end
  log[r.page]=log[r.page] or {}
  local page=log[r.page]
  page[tostring(r.index)]=true
  if r.page=="junk" then return end
  for i=1,6 do if not page[tostring(i)] then return end end
  page.complete=true
  for _,key in ipairs(C.stop_pool) do if not (log[key] or {}).complete then return end end
  log.complete=true
end
return A
