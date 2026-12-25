#!/usr/bin/env sh
# Releases the checked-out version: backup first, then rebuild the image and replace the containers.
# Migrations run through the one-off `migrate` service. CI runs this over SSH; it can also be run by hand.
# The caller pulls the code: this file must not change while it is running.
#   git pull --ff-only && ./deploy/deploy.sh
set -eu
cd "$(dirname "$0")/.."

echo "==> Backing up"
# No backup, no deploy: a migration may change data.
./deploy/backup.sh

echo "==> Building and replacing containers"
# --wait blocks until health checks pass and `migrate` has exited successfully; otherwise it returns an error.
docker compose up -d --build --wait

echo "==> Status"
docker compose ps
docker compose logs --no-log-prefix --tail 5 migrate

# Keep old images from filling the disk.
docker image prune -f >/dev/null

echo "==> Deployed $(git rev-parse --short HEAD)"
