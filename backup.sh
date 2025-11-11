#!/bin/sh
set -eu

notify() {
  [ -z "$TG_TOKEN" ] && return
  curl -s -X POST "https://api.telegram.org/bot$TG_TOKEN/sendMessage" \
    -d chat_id="$TG_CHAT" -d text="$1" >/dev/null || true
}

NOW=$(date +"%Y%m%d-%H%M%S")
DEST="/backups/$NOW"
mkdir -p "$DEST"

trap 'notify "❌ Backup FAILED: $NOW"; exit 1' INT TERM ERR

echo "[*] Dump PostgreSQL..."
pg_dump --no-owner --format=custom "$PG_URL" > "$DEST/db.dump"

echo "[*] Tar MinIO bucket..."
mc alias set localminio http://$MINIO_ENDPOINT $MINIO_ACCESS_KEY $MINIO_SECRET_KEY --api S3v4
mc ls localminio/$MINIO_BUCKET >/dev/null 2>&1 || mc mb localminio/$MINIO_BUCKET >/dev/null 2>&1
mkdir -p "$DEST/media"
mc mirror --overwrite localminio/$MINIO_BUCKET "$DEST/media"
tar -czf "$DEST/media.tar.gz" -C "$DEST" media
rm -rf "$DEST/media"

echo "[*] Bundle & encrypt..."
tar -czf "$DEST/bundle.tar.gz" -C "$DEST" db.dump media.tar.gz
openssl enc -aes-256-cbc -salt -pbkdf2 -in "$DEST/bundle.tar.gz" -out "$DEST/backup.enc" -k "$BACKUP_PASSWORD"
rm -f "$DEST/bundle.tar.gz" "$DEST/db.dump" "$DEST/media.tar.gz"

sha256sum "$DEST/backup.enc" > "$DEST/backup.enc.sha256"

find /backups -maxdepth 1 -mindepth 1 -type d -mtime +7 -exec rm -rf {} + || true

echo "[*] Upload to Google Drive with rclone..."
rclone mkdir rtdrive:zalo-backups >/dev/null 2>&1 || true
rclone sync /backups rtdrive:zalo-backups

notify "✅ Backup OK: $NOW"
echo "[✓] Done: $DEST/backup.enc"
