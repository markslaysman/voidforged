local json=require("json")
local C=require("angling_config")
local F=require("angling_fish")
local A=require("angling")
local S={}
function S.get(key,default)
  local raw=eq.get_data("vf_angling_"..key)
  if not raw or raw=="" then return default end
  return json.decode(raw)
end
function S.put(key,value)
  if value==nil then eq.delete_data("vf_angling_"..key)
  else eq.set_data("vf_angling_"..key,json.encode(value)) end
end
function S.tell(c,s) c:Message(15,"[Brinewright] "..s) end
function S.supply(c)
  local inv=c:GetInventory()
  if inv:HasItemByUse(36,1,35)<0 then c:SummonItem(C.rod) end
  if inv:HasItemByUse(37,1,35)<0 then c:SummonItem(C.bait,C.bait_count) end
end
function S.title(c,log,key,set,item)
  log.titles=log.titles or {}
  if log.titles[key] then return end
  c:EnableTitleSet(set)
  c:NotifyNewTitlesAvailable()
  if item then c:SummonItem(item) end
  log.titles[key]=true
end
function S.catch(c,r)
  if not r.index then return end
  local key="log_"..c:CharacterID()
  local log=S.get(key,{})
  A.record(log,r)
  if r.tier=="fabled" then
    c:SummonItem(C.pages[r.page].trophy)
    S.title(c,log,"tearcatcher",C.titles.tearcatcher)
  end
  if log[r.page].complete then
    local page=C.pages[r.page]
    S.title(c,log,r.page,page.title,page.reward)
  end
  if log.complete then S.title(c,log,"keeper",C.titles.keeper,C.final_rod) end
  S.put(key,log)
end
function S.log(c)
  local log=S.get("log_"..c:CharacterID(),{})
  S.tell(c,"Personal best: "..(log.best or 0))
  local function show(k)
    S.tell(c,F[k].name)
    for i,f in ipairs(F[k]) do
      S.tell(c,(log[k] or {})[tostring(i)] and f[1].." - "..f[2] or "???")
    end
  end
  for _,k in ipairs(C.stop_pool) do show(k) end
  show("junk")
end
-- One outstanding ticket per character. Reserve before side effects so a retry
-- never issues duplicate currency. Interrupted reservations require GM review.
function S.pay(c,v,p)
  local key="ticket_"..p.id
  local ticket=S.get(key)
  if not ticket or ticket.run~=v.run or ticket.reserved then return end
  ticket.reserved=true
  ticket.marks=ticket.claim and ticket.claim.marks or A.marks(v,p,p.finished)
  S.put(key,ticket)
  local log=S.get("log_"..p.id,{})
  log.best=math.max(log.best or 0,p.score)
  if p.score>=C.title_score then S.title(c,log,"angler",C.titles.angler) end
  if v.landed then
    S.title(c,log,"leviathan",C.titles.leviathan)
    c:SummonItem(C.leviathan_trophy)
  end
  S.put("log_"..p.id,log)
  if ticket.marks>0 then c:AddAlternateCurrencyValue(C.currency,ticket.marks) end
  S.tell(c,p.score.." points. You earned "..ticket.marks.." marks.")
  S.put(key,nil)
end
return S
