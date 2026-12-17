#!/bin/sh
# Copies Exodus's Lua into the local runtime. With --sql applies the Exodus SQL to the local database
# (only the main file, never the undo); with --undo applies the undo file.
# After --sql or --undo: restart the server (world and zones). Lua-only: #reload quest.
set -e
B="$HOME/Games/VoidforgedLocal/src/Release-NMS-Server/utils/scripts/exodus"
R="$HOME/Games/VoidforgedLocal/runtime"
rsync -a "$B/lua_modules/" "$R/lua_modules/"
rsync -a "$B/quests/" "$R/quests/"
echo "Lua deployed. In game: #reload quest (enough for Lua-only changes)"
apply() {
  cd "$HOME/Games/VoidforgedLocal/src/Release-NMS-Server/docker"
  docker compose exec -T db sh -c 'mariadb -uroot -p"$MARIADB_ROOT_PASSWORD" peq' < "$B/sql/$1"
  echo "applied $1: restart the server (world and zones) before testing; #reload quest is not enough for SQL"
}
if [ "$1" = "--sql" ]; then
  apply 2026_12_14_01_exodus.sql
elif [ "$1" = "--undo" ]; then
  apply 2026_12_14_01_exodus_undo.sql
fi
