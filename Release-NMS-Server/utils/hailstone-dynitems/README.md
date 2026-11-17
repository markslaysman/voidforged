# Dynamic Items for Hailstone

A window for Voidforged's dynamic items in the [Hailstone](https://github.com/projecthailstone) client. It shows what
`#dyninfo` shows, as tables instead of popups: no pages, sortable by slot, with the differences in green and red.

## The window

- **Overview:** every slot you have dynamic items for. What you wear there comes first (marked *worn*), then each
  spare with how many of its stats are better or worse than the worn one, and its standout affix. Hover an item for
  all its stats; click it to compare.
- **Compare:** any two items, stat by stat: both values and the change, "(new)" and "(lost)" for stats only one has.
  Leave the second empty to see one item alone with the range each line could roll in (`R` = reforged).
- **Slot:** one slot: the worn item and every spare in columns, each spare's differences beside its values.
- **Worn:** the totals of everything you wear, as Dynamic / Items / Sets / Total, with a red *(cap)* where only part
  counts (item and augment Skill Mods included: they add up like everything else); your armor sets with their
  thresholds and which are active; the worn and focus effects that count.
- **Reforge:** reforging at the Chronal Artificer without the chat lines. Your reforgeable items (worn and in your
  bags), each one's next cost and random lines with their ranges. **Reforge** on a line lists what it could become,
  with each affix's range and its chance of being one of the two offered; **Pay** buys the reforge, then **Take** one
  of the new lines or **Keep** yours. Paying and choosing work only with the Artificer targeted and close (the tab
  checks, and offers **Target it**); looking works anywhere.

## The item windows

An item window (inspecting one of your own items) gets a **Dynamic** part under its stats: every line with its value
and the range it could roll in, including the ones the stock window has no place for (skill %, crits, spell type %,
heal %, instrument mods). Items are matched by name; of copies with the same name, the one whose stats match the
window is shown.

**Refresh** asks the server again (after you swap gear or loot something). `* = random affix`. The script also asks
by itself a few seconds after it starts and after you receive a new dynamic item, for the item windows.

## Installing

Until it is released as an add-on: copy the `dynitems` folder into the `scripts` folder of your Hailstone folder, so
that you have `scripts/dynitems/init.lua`. In the game, type `/lua run dynitems`. To start it at every login, tick
Autorun in the Lua Scripts window.

Then `/dyninfo` shows or hides the window (also the EQ menu: **Plugins > Dynamic Items**).

The windows are drawn for the Modern UI.

## Commands

| Command | |
|---|---|
| `/dyninfo` | show or hide the window (opening it refreshes) |
| `/dyninfo refresh` | ask the server again |

The server's own `#dyninfo` still works as before.

## How it works

The script asks the server for `#dyninfo data`, `#dyninfo data worn` and `#reforge data`. Those answer in tagged
`DYNDATA|` chat lines (listed in the server's `zone/gm_commands/dynamic_items.cpp` and `zone/gm_commands/reforge.cpp`).
The Reforge tab's buttons send `#reforge <slot> <line> quiet`, `#reforge <slot> take <n> quiet` and
`#reforge <slot> keep quiet`, which answer with `#reforge data` instead of chat lines. The script reads the lines from
the server's message packets and drops those packets, so they never reach chat. It needs `read`, `chat` (to send the
commands), `ui` and `packets`; without `packets` it reads them through a chat event (`events`) instead, and they show
in chat.
