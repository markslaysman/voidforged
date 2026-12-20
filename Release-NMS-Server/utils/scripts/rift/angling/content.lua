-- Run offline with LuaJIT. Output is a rollback-only staging rehearsal.
package.path="quests/lua_modules/?.lua;"..package.path
local C=require("angling_config")
local F=require("angling_fish")
if arg[1]=="--preview" then
  C.first_item,C.first_spell,C.first_title=100000,40000,9000
  C.captain,C.marker,C.leviathan_npc=910001,910002,910003
  C.allocate()
  print("-- PREVIEW ONLY. Dummy IDs. Never install this output.")
end
assert(C.first_item>0 and C.first_spell>0 and C.first_title>0,"Reserve item, spell and title ranges first")
assert(C.captain>0 and C.marker>0 and C.leviathan_npc>0,"Reserve NPC IDs")
assert(C.instance_version==77 and C.zone_id==69 and C.zone=="oot","Synchronize zone, source and quest paths")
assert(C.lure_length_sec%6==0)
local function sql(fmt,...) print(string.format(fmt,...)) end
local function quote(s) return "'"..s:gsub("'","''").."'" end
print([[
-- Use a dedicated staging connection with stop-on-error and transactional tables.
START TRANSACTION;
CREATE TEMPORARY TABLE vf_guard (id INT PRIMARY KEY);
INSERT INTO vf_guard VALUES (1);
INSERT INTO vf_guard SELECT 1 WHERE
 (SELECT COUNT(*) FROM zone WHERE short_name='oot' AND zoneidnumber=69 AND version=0) <> 1
 OR EXISTS (SELECT 1 FROM zone WHERE zoneidnumber=69 AND version=77)
 OR EXISTS (SELECT 1 FROM spawn2 WHERE zone='oot' AND version IN (-1,77))]])
sql(" OR EXISTS (SELECT 1 FROM titles WHERE title_set BETWEEN %d AND %d);",C.first_title,C.first_title+9)
print([[
CREATE TEMPORARY TABLE vf_oot AS SELECT * FROM zone WHERE zoneidnumber=69 AND version=0;
UPDATE vf_oot SET id=0,version=77,cancombat=0,canbind=0,idle_when_empty=0,suspendbuffs=0,
 long_name='Ocean of Tears - Timestream Angling';
INSERT INTO zone SELECT * FROM vf_oot;]])
local function npc(id,name,race,size,gender,visible)
  sql("INSERT INTO npc_types (id,name,race,size,gender,level,`class`,hp,bodytype,npc_faction_id,special_abilities,show_name) VALUES (%d,%s,%d,%d,%d,65,1,10000,1,0,'19,1^20,1^24,1^35,1',%d);",id,quote(name),race,size,gender,visible)
end
npc(C.captain,"Captain_Ysolde_Brinewright",C.captain_race,6,1,1)
npc(C.marker,"Timecurrent",C.marker_race,2,2,0)
npc(C.leviathan_npc,"Timestream_Leviathan",C.leviathan_race,18,2,1)
local function item(id,name,kind,spell,model)
  local rod,bait,lure=kind=="rod",kind=="bait",kind=="lure"
  sql("INSERT INTO items (id,Name,itemtype,nodrop,norent,classes,races,slots,icon,idfile,subtype,stackable,stacksize,maxcharges,clickeffect,clicktype,clicklevel,clicklevel2,price) VALUES (%d,%s,%d,0,1,65535,65535,%d,%d,%s,%d,%d,%d,%d,%d,%d,1,1,0);",
    id,quote(name),rod and 36 or bait and 37 or 11,rod and 8192 or 0,rod and 739 or 500,
    quote(model or "IT63"),id==C.final_rod and 1 or 0,bait and 1 or 0,
    bait and C.bait_count or 1,lure and 1 or spell and -1 or 0,spell or -1,lure and 3 or spell and 1 or 0)
end
local function spell(id,name,race)
  local fields="id,name,goodEffect,targettype,buffdurationformula,buffduration,effectid1,effect_base_value1,formula1"
  local values=string.format("%d,%s,1,6,1000,%d,%d,%d,100",id,quote(name),race and C.illusion_ticks or C.lure_length_sec/6,race and 58 or 254,race or 0)
  for j=2,12 do fields=fields..",effectid"..j; values=values..",254" end
  for j=1,16 do fields=fields..",classes"..j; values=values..",255" end
  sql("INSERT INTO spells_new (%s) VALUES (%s);",fields,values)
end
local function title(set,name)
  sql("INSERT INTO titles (title_set,suffix,skill_id,min_skill_value,max_skill_value,min_aa_points,max_aa_points,`class`,gender,char_id,status,item_id) VALUES (%d,%s,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1);",set,quote(name))
end
item(C.rod,"Riftline Rod","rod")
item(C.bait,"Tearwater Bait","bait")
item(C.final_rod,"Rod of Every Hour","rod",nil,C.rod_models.final)
item(C.leviathan_trophy,"Timestream Leviathan Trophy")
title(C.titles.angler,"Timestream Angler")
title(C.titles.keeper,"Keeper of the Six Tides")
title(C.titles.leviathan,"Leviathan Crew")
title(C.titles.tearcatcher,"Tearcatcher")
for _,k in ipairs({"chrono","deepline","steady"}) do
  local l=C.lures[k]
  local name=k:gsub("^%l",string.upper).." Lure"
  spell(l.spell,name)
  item(l.item,name,"lure",l.spell)
end
for _,k in ipairs(C.stop_pool) do
  local p,f=C.pages[k],F[k]
  title(p.title,"of "..f.name:gsub("^The ","the "))
  item(p.trophy,f[6][1].." Trophy")
  if p.spell then spell(p.spell,f.reward,C.illusions[k]) end
  item(p.reward,f.reward,p.spell and "guise" or "rod",p.spell,C.rod_models[k])
end
print("ROLLBACK;")

