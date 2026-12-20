local sea=require("angling_sea")
function event_enter_zone(e) sea.enter(e.self) end
function event_fish_success(e) sea.cast(e.self,true) end
function event_fish_failure(e) sea.cast(e.self,false) end

function event_cast(e)
  if not e.spell.valid then return end
  local lures=require("angling_config").lures
  local id=e.spell:ID()
  for _,l in pairs(lures) do
    if id==l.spell then
      for _,other in pairs(lures) do
        if other.spell~=id then e.self:BuffFadeBySpellID(other.spell) end
      end
      return
    end
  end
end
