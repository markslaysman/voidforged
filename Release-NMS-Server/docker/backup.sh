#!/bin/sh
# Dumps the game and login databases to BACKUP_DIR, keeping KEEP_DAYS days (the newest KEEP_MIN of each database are
# always kept, however old). Run from cron; see README.md.
set -eu
cd "$(dirname "$0")"
BACKUP_DIR="${BACKUP_DIR:-$HOME/voidforged/backups}"
KEEP_DAYS="${KEEP_DAYS:-3}"
KEEP_MIN="${KEEP_MIN:-5}"
stamp=$(date +%Y-%m-%d_%H%M)
umask 077
mkdir -p "$BACKUP_DIR"

dump() {
	tmp="$BACKUP_DIR/.$1_$stamp.tmp"
	docker compose exec -T db sh -c "mariadb-dump -uroot -p\"\$MARIADB_ROOT_PASSWORD\" --single-transaction --routines \
		--triggers --events --max-allowed-packet=256M --default-character-set=utf8mb4 $1" | gzip -6 > "$tmp"
	# A dump that stopped early has no closing line, so it never replaces a good one
	if ! gzip -dc "$tmp" | tail -n 1 | grep -q 'Dump completed'; then
		rm -f "$tmp"
		echo "backup of $1 failed" >&2
		exit 1
	fi
	mv "$tmp" "$BACKUP_DIR/$1_$stamp.sql.gz"
}

dump "${DB_NAME:-peq}"
dump "${LOGIN_DB_NAME:-voidforged_login}"
# Older than KEEP_DAYS x 24 hours, except each database's newest KEEP_MIN dumps
for db in "${DB_NAME:-peq}" "${LOGIN_DB_NAME:-voidforged_login}"; do
	ls -1t "$BACKUP_DIR"/"$db"_*.sql.gz 2>/dev/null | tail -n +$((KEEP_MIN + 1)) | while read -r f; do
		if [ -n "$(find "$f" -mmin +$((KEEP_DAYS * 1440)))" ]; then rm -f "$f"; fi
	done
done
echo "backup ok $stamp"
