#!/usr/bin/env bash
# Construit Infra Atlas depuis deux checkouts (infra, infra-atlas) et publie une release
# atomique sur gentian. Appelé par les workflows des deux dépôts (infra#1015, infra#1016).
# Un échec d'import, de test ou de build arrête tout avant la copie : la release servie reste en place.
set -euo pipefail

usage() { echo "Usage: deploy-atlas.sh --infra DIR --atlas DIR [dry-run|apply]" >&2; exit 2; }
INFRA="" ATLAS="" MODE="dry-run"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --infra) INFRA="$(cd "${2:?}" && pwd)"; shift 2 ;;
    --atlas) ATLAS="$(cd "${2:?}" && pwd)"; shift 2 ;;
    dry-run|apply) MODE="$1"; shift ;;
    *) usage ;;
  esac
done
[[ -n "$INFRA" && -n "$ATLAS" ]] || usage
test -d "$INFRA/hosts/gentian" || { echo "not an infra checkout: $INFRA" >&2; exit 2; }
test -f "$ATLAS/scripts/import-infra.mjs" || { echo "not an infra-atlas checkout: $ATLAS" >&2; exit 2; }

TARGET="${ATLAS_DEPLOY_TARGET:-root@host.tailnet.example}"
PNPM_VERSION="12.23.0"
KEEP=5
INFRA_SHA="$(git -C "$INFRA" rev-parse --short=8 HEAD)"
ATLAS_SHA="$(git -C "$ATLAS" rev-parse --short=8 HEAD)"
RELEASE="$(date -u +%Y%m%dT%H%M%SZ)-i${INFRA_SHA}-a${ATLAS_SHA}"

if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: build infra-atlas@${ATLAS_SHA} from infra@${INFRA_SHA} (pnpm ${PNPM_VERSION}: install, test, sync, build),"
  echo "then rsync dist/ to ${TARGET}:/srv/atlas/releases/${RELEASE}, switch current under flock, keep ${KEEP} releases."
  echo "No build, SSH or remote mutation was performed."
  exit 0
fi

pnpm() { npx --yes "pnpm@${PNPM_VERSION}" "$@"; }
cd "$ATLAS"
pnpm install --frozen-lockfile
# Les tests vérifient le code sur le snapshot commité (fixture) ; sync valide ensuite les données
# d'infra et échoue sur toute incohérence d'import, sans toucher la release servie.
pnpm test
INFRA_REPO="$INFRA" pnpm sync
pnpm build
test -f dist/index.html

SSH=(ssh -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new)
rsync -a --delete -e "${SSH[*]}" dist/ "${TARGET}:/srv/atlas/releases/${RELEASE}.partial/"

# shellcheck disable=SC2016
"${SSH[@]}" "$TARGET" "RELEASE='${RELEASE}' KEEP='${KEEP}' bash -s" <<'REMOTE'
set -euo pipefail
cd /srv/atlas
exec 9>/srv/atlas/.deploy.lock
flock -w 120 9
test -f "releases/${RELEASE}.partial/index.html"
mv -T "releases/${RELEASE}.partial" "releases/${RELEASE}"
current="$(basename "$(readlink current 2>/dev/null || echo none)")"
# Deux dépôts déclenchent : ne jamais remplacer une release construite plus tard.
if [[ "$current" =~ ^[0-9]{8}T && "$current" > "$RELEASE" ]]; then
  echo "skip: current ${current} is newer than ${RELEASE}"
else
  ln -sfn "releases/${RELEASE}" current.next
  mv -T current.next current
  current="$RELEASE"
fi
find releases -mindepth 1 -maxdepth 1 -name '*.partial' -mmin +60 -exec rm -rf -- {} +
mapfile -t old < <(find releases -mindepth 1 -maxdepth 1 -type d -name '[0-9]*' ! -name '*.partial' -printf '%f\n' | sort -r | tail -n +"$((KEEP + 1))")
for name in "${old[@]}"; do
  if [[ "$name" != "$current" ]]; then rm -rf -- "releases/${name}"; fi
done
for path in / /tools/pi /hosts/daisy/anemone; do
  code="$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1${path}")"
  [[ "$code" == 200 ]] || { echo "GET ${path} -> ${code}" >&2; exit 1; }
done
echo "gentian: serving ${current}"
REMOTE
