package.path="quests/lua_modules/?.lua;"..(arg[1] or "C:/EQEMU/build/bin/RelWithDebInfo/quests/lua_modules").."/?.lua;"..package.path
local C=require("angling_config")
C.enabled=false
C.currency=0
local A=require("angling")
local H=require("angling_hub")
local S=require("angling_store")
local Sea=require("angling_sea")
local F=require("angling_fish")
local function max(n) return n end
local function low(n) return 1 end
local function era(n) return math.min(n,50) end
local function crew(n)
  local t={}
  for i=1,n do t[i]={name="Sailor"..i,id=i} end
  return t
end
local function check(t,lure,expected)
  local counts={}
  for i=1,100 do
    local k=A.tier(t,lure,i)
    counts[k]=(counts[k] or 0)+1
  end
  for k,v in pairs(expected) do assert(counts[k]==v,k) end
end
check(false,nil,C.normal_table)
check(true,nil,C.current_table)
check(false,"chrono",{common=62,uncommon=22,spectral=6,junk=10})
check(true,"deepline",{junk=10,era=88,fabled=2})
local v=A.new(crew(3),0,low)
assert(v.route[1]~=v.route[2] and v.route[2]~=v.route[3])
assert(not A.cast(v,4,2,true))
for i=1,12 do A.cast(v,1,i,false) end
assert(A.cast(v,1,15,true,"steady",low).points==52)
assert(A.cast(v,1,16,true,nil,low).points==2)
assert(A.cast(v,1,17,true,nil,max).open)
assert(A.cast(v,2,18,true,nil,max).tier=="fabled")
assert(not A.cast(v,2,137,true,nil,max).open)
assert(v.deadline==420)
A.advance(v,420)
assert(not A.cast(v,1,421,true))
A.advance(v,1380)
assert(v.phase=="done")
v=A.new(crew(2),0,low)
for i=1,3 do
  local d=v.deadline
  if i==3 then
    for id=1,2 do
      for j=1,3 do A.cast(v,id,d-10,true,nil,era) end
      assert(v.met.last==(id==2))
    end
  end
  assert(A.cast(v,1,d-1,true,nil,max).open)
  assert(v.deadline==d+119)
  A.advance(v,v.deadline+60)
end
assert(v.line==60 and v.tides==3)
local before=v.crew[2].score
for i=1,20 do A.cast(v,1,v.deadline-1,true,nil,era) end
assert(v.landed and v.crew[2].score==before+500)
A.cast(v,1,v.deadline-1,true,nil,low)
assert(v.crew[2].score==before+500)
A.advance(v,v.deadline)
assert(v.phase=="done")
v=A.new(crew(3),0,low)
v.met.school,v.met.currents=true,true
for _,p in ipairs(v.crew) do p.score=600 end
assert(A.marks(v,v.crew[1],true)==18 and A.marks(v,v.crew[2],true)==18)
assert(A.marks(v,v.crew[1],false)==8)
table.remove(v.crew)
assert(A.marks(v,v.crew[1],true)==16)
local log={}
for _,page in ipairs(C.stop_pool) do
  assert(#F[page]==6)
  for i=1,6 do assert(not log.complete); A.record(log,{page=page,index=i}) end
end
assert(log.complete)
print("PASS odds, lures, patience, deadlines, missions, hidden stop, shared Line, payouts, log")

-- Real server JSON with an in-memory EQEmu adapter.
local db,players,assigned,now,zone,instance={}, {}, {},3000,1,0
os.time=function() return now end
local function noop() end
local npc={GetX=low,GetY=low,GetZ=low,GetHeading=low,SendTo=noop}
eq={
 get_data=function(k) return db[k] or "" end,set_data=function(k,s) db[k]=s end,delete_data=function(k) db[k]=nil end,
 get_zone_id=function() return zone end,get_zone_instance_id=function() return instance end,
 get_zone_instance_version=function() return 77 end,
 world_wide_message=noop,create_instance=function() assigned[#assigned+1]={}; return #assigned end,
 assign_to_instance_by_char_id=function(i,id) assigned[i][id]=true end,
 check_instance_by_char_id=function(i,id) return assigned[i][id] end,
 cross_zone_move_instance_by_char_id=function(id,i) players[id].where=i end,
 get_entity_list=function() return {
  GetNPCByNPCTypeID=function() return {valid=false} end,
  GetClientByCharID=function(_,id) return players[id].where==instance and players[id] or {valid=false} end} end,
 spawn2=noop,depop_all=noop,stop_timer=noop
}
assert(not H.ready())
C.enabled,C.source_hook_installed=true,true
assert(not H.ready())
C.currency,C.captain,C.marker,C.leviathan_npc,C.rod,C.bait,C.leviathan_trophy,C.final_rod=1,2,3,4,5,6,7,8
for k in pairs(C.titles) do C.titles[k]=1 end
for _,l in pairs(C.lures) do l.item,l.spell=1,2 end
C.first_item,C.first_spell,C.first_title=100000,40000,9000
C.allocate()
for _,k in ipairs(C.stop_pool) do C.locations[k]={1,1,1,1} end
C.locations.unbound={1,1,1,1}
assert(H.ready())
H.tick(npc)
for id=1,25 do
  local c={valid=true,marks=0,where=0,CharacterID=function() return id end,GetCleanName=function() return "Test"..id end,
   GetLevel=function() return 65 end,Message=noop,GetInventory=function() return {HasItemByUse=low} end,
   IsLD=function() return false end,GetX=low,GetY=low,GetZ=low,FindBuff=noop,SummonItem=noop,
   EnableTitleSet=noop,NotifyNewTitlesAvailable=noop,MovePCInstance=noop,MovePC=function(self) self.where=0 end,
   AddAlternateCurrencyValue=function(self,_,m) self.marks=self.marks+m end}
  players[id]=c
  for i=1,2 do H.say({other=c,message="angling"}) end
end
now=3600
H.tick(npc)
assert(#assigned==2 and players[25].where==2 and not assigned[1][25])
zone,instance=69,1
Sea.enter(players[1])
local run=S.get("instance_1")
local initial=S.get(run)
assert(#initial.crew==24)
math.random=max
Sea.cast(players[1],true)
Sea.cast(players[2],true)
assert(S.get(run).crew[2].score==300)
players[2].where=0
now=4980
Sea.tick(npc)
assert(players[1].marks>=4 and players[2].marks==0 and players[25].marks==0)
zone,instance=1,0
H.tick(npc)
assert(#S.get("best")==10)
now=now+35
H.tick(npc)
assert(not S.get(run) and S.get("ticket_2").claim.marks==4)
for i=1,2 do H.say({other=players[2],message="angling"}) end
assert(players[2].marks==4 and not S.get("ticket_2"))
print("PASS JSON round trips, duplicate signup, 24+1 split, instance isolation, tally, board, single dropout claim")


local lines={}
local output=print
print=function(s) lines[#lines+1]=s end
arg[1]="--preview"
dofile("content.lua")
print=output
local counts,seen={},{}
for _,s in ipairs(lines) do
  local name,id=s:match("^INSERT INTO ([%w_]+) .-VALUES %((%d+),")
  if name and id and name~="vf_guard" then
    assert(not seen[name..id],"duplicate ID")
    seen[name..id]=true
    counts[name]=(counts[name] or 0)+1
  end
end
assert(counts.items==19 and counts.npc_types==3 and counts.spells_new==7 and counts.titles==10)
assert(lines[#lines]=="ROLLBACK;")
assert(table.concat(lines):find("1,6,1000,70,254",1,true))
dofile("quests/oot/v77/player.lua")
local faded={}
event_cast({spell={valid=true,ID=function() return C.lures.chrono.spell end},
  self={BuffFadeBySpellID=function(_,id) faded[id]=true end}})
assert(faded[C.lures.deepline.spell] and faded[C.lures.steady.spell] and not faded[C.lures.chrono.spell])
dofile("quests/oot/v77/Captain_Ysolde_Brinewright.lua")
dofile("shared_host_example.lua")
print("PASS content counts, unique IDs, rollback, lure duration and replacement, quest script loading")

