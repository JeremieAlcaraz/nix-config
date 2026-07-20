#!/usr/bin/env bash
# garage-bootstrap.sh — create buckets and keys for all apps
# Run once after Garage is up. Safe to re-run (checks before creating).
set -euo pipefail

GARAGE_CLI="podman exec garage /garage"
S3_ENDPOINT="http://localhost:3900"

bucket_exists() {
  ${GARAGE_CLI} bucket info "$1" >/dev/null 2>&1
}

# ── Memos bucket + key ───────────────────────────────────────
echo "[INFO] Ensuring memos bucket..."
if bucket_exists memos; then
  echo "[OK] bucket memos already exists"
else
  ${GARAGE_CLI} bucket create memos || true
  echo "[OK] bucket memos created (or already exists)"
fi

echo "[INFO] Ensuring memos-app key..."
KEY_EXISTS=$(${GARAGE_CLI} key list 2>/dev/null | grep -c "memos-app" || true)
if [[ "${KEY_EXISTS}" -eq 0 ]]; then
  ${GARAGE_CLI} key create memos-app 2>&1 | tee /dev/stderr
  echo ""
  echo "[ACTION REQUIRED] Copy the Access Key ID and Secret Access Key above"
  echo "                  and add them to hosts/poppy/secrets/poppy.yaml (SOPS) under:"
  echo "                  apps.memos.garage_access_key_id"
  echo "                  apps.memos.garage_secret_access_key"
  echo ""
else
  echo "[OK] key memos-app already exists"
  ${GARAGE_CLI} key info memos-app 2>/dev/null | grep -E "^(Key|Secret)" || true
fi

# ── Twenty bucket + key ──────────────────────────────────────
echo "[INFO] Ensuring twenty bucket..."
if bucket_exists twenty; then
  echo "[OK] bucket twenty already exists"
else
  ${GARAGE_CLI} bucket create twenty || true
  echo "[OK] bucket twenty created (or already exists)"
fi

echo "[INFO] Ensuring twenty-app key..."
KEY_EXISTS=$(${GARAGE_CLI} key list 2>/dev/null | grep -c "twenty-app" || true)
if [[ "${KEY_EXISTS}" -eq 0 ]]; then
  ${GARAGE_CLI} key create twenty-app 2>&1 | tee /dev/stderr
  echo ""
  echo "[ACTION REQUIRED] Copy the Access Key ID and Secret Access Key above"
  echo "                  and add them to hosts/poppy/secrets/poppy.yaml (SOPS) under:"
  echo "                  apps.twenty.garage_access_key_id"
  echo "                  apps.twenty.garage_secret_access_key"
  echo ""
else
  echo "[OK] key twenty-app already exists"
  ${GARAGE_CLI} key info twenty-app 2>/dev/null | grep -E "^(Key|Secret)" || true
fi

# ── MimiFit media bucket + key ───────────────────────────────
echo "[INFO] Ensuring mimifit-media bucket..."
if bucket_exists mimifit-media; then
  echo "[OK] bucket mimifit-media already exists"
else
  ${GARAGE_CLI} bucket create mimifit-media || true
  echo "[OK] bucket mimifit-media created (or already exists)"
fi

echo "[INFO] Ensuring mimifit-resolver key..."
KEY_EXISTS=$(${GARAGE_CLI} key list 2>/dev/null | grep -c "mimifit-resolver" || true)
if [[ "${KEY_EXISTS}" -eq 0 ]]; then
  ${GARAGE_CLI} key create mimifit-resolver 2>&1 | tee /dev/stderr
  echo ""
  echo "[ACTION REQUIRED] Copy the Access Key ID and Secret Access Key above"
  echo "                  and add them to hosts/poppy/secrets/poppy.yaml (SOPS) under:"
  echo "                  apps.mimifit.garage_access_key_id"
  echo "                  apps.mimifit.garage_secret_access_key"
  echo ""
else
  echo "[OK] key mimifit-resolver already exists"
  ${GARAGE_CLI} key info mimifit-resolver 2>/dev/null | grep -E "^(Key|Secret)" || true
fi

# ── Inspiration bucket + key ───────────────────────────────
echo "[INFO] Ensuring inspiration bucket..."
if bucket_exists inspiration; then
  echo "[OK] bucket inspiration already exists"
else
  ${GARAGE_CLI} bucket create inspiration || true
  echo "[OK] bucket inspiration created (or already exists)"
fi

echo "[INFO] Ensuring inspiration-app key..."
KEY_EXISTS=$(${GARAGE_CLI} key list 2>/dev/null | grep -c "inspiration-app" || true)
if [[ "${KEY_EXISTS}" -eq 0 ]]; then
  ${GARAGE_CLI} key create inspiration-app 2>&1 | tee /dev/stderr
  echo ""
  echo "[ACTION REQUIRED] Copy the Access Key ID and Secret Access Key above"
  echo "                  and add them to hosts/poppy/secrets/poppy.yaml (SOPS) under:"
  echo "                  apps.inspiration.garage_access_key_id"
  echo "                  apps.inspiration.garage_secret_access_key"
  echo ""
else
  echo "[OK] key inspiration-app already exists"
  ${GARAGE_CLI} key info inspiration-app 2>/dev/null | grep -E "^(Key|Secret)" || true
fi

# ── Imagia bucket + key ─────────────────────────────────────
echo "[INFO] Ensuring imagia bucket..."
if bucket_exists imagia; then
  echo "[OK] bucket imagia already exists"
else
  ${GARAGE_CLI} bucket create imagia || true
  echo "[OK] bucket imagia created (or already exists)"
fi

echo "[INFO] Ensuring imagia-app key..."
KEY_EXISTS=$(${GARAGE_CLI} key list 2>/dev/null | grep -c "imagia-app" || true)
if [[ "${KEY_EXISTS}" -eq 0 ]]; then
  ${GARAGE_CLI} key create imagia-app 2>&1 | tee /dev/stderr
  echo ""
  echo "[ACTION REQUIRED] Copy the Access Key ID and Secret Access Key above"
  echo "                  and add them to hosts/poppy/secrets/poppy.yaml (SOPS) under:"
  echo "                  apps.imagia.garage_access_key_id"
  echo "                  apps.imagia.garage_secret_access_key"
  echo ""
else
  echo "[OK] key imagia-app already exists"
  ${GARAGE_CLI} key info imagia-app 2>/dev/null | grep -E "^(Key|Secret)" || true
fi


# ── Brand bucket + key ──────────────────────────────────────
echo "[INFO] Ensuring brand bucket..."
if bucket_exists brand; then
  echo "[OK] bucket brand already exists"
else
  ${GARAGE_CLI} bucket create brand || true
  echo "[OK] bucket brand created (or already exists)"
fi

echo "[INFO] Ensuring brand-assets alias for website reads..."
${GARAGE_CLI} bucket alias brand brand-assets 2>/dev/null || echo "[OK] brand-assets alias already present or could not be added"
${GARAGE_CLI} bucket website --allow brand 2>/dev/null || echo "[WARN] could not enable brand website access"

echo "[INFO] Ensuring brand-app key..."
KEY_EXISTS=$(${GARAGE_CLI} key list 2>/dev/null | grep -c "brand-app" || true)
if [[ "${KEY_EXISTS}" -eq 0 ]]; then
  if [[ -n "${BRAND_GARAGE_ACCESS_KEY_ID:-}" && -n "${BRAND_GARAGE_SECRET_ACCESS_KEY:-}" ]]; then
    ${GARAGE_CLI} key import --yes -n brand-app "${BRAND_GARAGE_ACCESS_KEY_ID}" "${BRAND_GARAGE_SECRET_ACCESS_KEY}"
    echo "[OK] key brand-app imported from secrets"
  else
    ${GARAGE_CLI} key create brand-app 2>&1 | tee /dev/stderr
    echo ""
    echo "[ACTION REQUIRED] Copy the Access Key ID and Secret Access Key above"
    echo "                  and add them to hosts/poppy/secrets/poppy.yaml (SOPS) under:"
    echo "                  apps.brand.garage_access_key_id"
    echo "                  apps.brand.garage_secret_access_key"
    echo ""
  fi
else
  echo "[OK] key brand-app already exists"
  ${GARAGE_CLI} key info brand-app 2>/dev/null | grep -E "^(Key|Secret)" || true
fi

# ── J12Z content assets bucket + key ─────────────────────────
echo "[INFO] Ensuring j12z-assets bucket..."
if bucket_exists j12z-assets; then
  echo "[OK] bucket j12z-assets already exists"
else
  ${GARAGE_CLI} bucket create j12z-assets || true
  echo "[OK] bucket j12z-assets created (or already exists)"
fi

# The bucket name is intentionally the website hostname prefix for Garage s3_web:
# https://host.tailnet.example/<object-key>
echo "[INFO] Ensuring j12z-assets website access..."
${GARAGE_CLI} bucket website --allow j12z-assets 2>/dev/null || echo "[WARN] could not enable j12z-assets website access"

echo "[INFO] Ensuring j12z-assets-app key..."
KEY_EXISTS=$(${GARAGE_CLI} key list 2>/dev/null | grep -c "j12z-assets-app" || true)
if [[ "${KEY_EXISTS}" -eq 0 ]]; then
  if [[ -n "${J12Z_ASSETS_GARAGE_ACCESS_KEY_ID:-}" && -n "${J12Z_ASSETS_GARAGE_SECRET_ACCESS_KEY:-}" ]]; then
    ${GARAGE_CLI} key import --yes -n j12z-assets-app "${J12Z_ASSETS_GARAGE_ACCESS_KEY_ID}" "${J12Z_ASSETS_GARAGE_SECRET_ACCESS_KEY}"
    echo "[OK] key j12z-assets-app imported from secrets"
  else
    ${GARAGE_CLI} key create j12z-assets-app 2>&1 | tee /dev/stderr
    echo ""
    echo "[ACTION REQUIRED] Copy the Access Key ID and Secret Access Key above"
    echo "                  and add them to hosts/poppy/secrets/poppy.yaml (SOPS) under:"
    echo "                  apps.j12z_assets.garage_access_key_id"
    echo "                  apps.j12z_assets.garage_secret_access_key"
    echo ""
  fi
else
  echo "[OK] key j12z-assets-app already exists"
  ${GARAGE_CLI} key info j12z-assets-app 2>/dev/null | grep -E "^(Key|Secret)" || true
fi

# ── STT model backup bucket + key ─────────────────────────────
echo "[INFO] Ensuring stt-models bucket..."
if bucket_exists stt-models; then
  echo "[OK] bucket stt-models already exists"
else
  ${GARAGE_CLI} bucket create stt-models || true
  echo "[OK] bucket stt-models created (or already exists)"
fi

# Private bucket for local WhisperKit/CoreML STT model artifacts.
echo "[INFO] Ensuring stt-models-app key..."
KEY_EXISTS=$(${GARAGE_CLI} key list 2>/dev/null | grep -c "stt-models-app" || true)
if [[ "${KEY_EXISTS}" -eq 0 ]]; then
  if [[ -n "${STT_MODELS_GARAGE_ACCESS_KEY_ID:-}" && -n "${STT_MODELS_GARAGE_SECRET_ACCESS_KEY:-}" ]]; then
    ${GARAGE_CLI} key import --yes -n stt-models-app "${STT_MODELS_GARAGE_ACCESS_KEY_ID}" "${STT_MODELS_GARAGE_SECRET_ACCESS_KEY}"
    echo "[OK] key stt-models-app imported from secrets"
  else
    ${GARAGE_CLI} key create stt-models-app 2>&1 | tee /dev/stderr
    echo ""
    echo "[ACTION REQUIRED] Copy the Access Key ID and Secret Access Key above"
    echo "                  and add them to hosts/poppy/secrets/poppy.yaml (SOPS) under:"
    echo "                  apps.stt_models.garage_access_key_id"
    echo "                  apps.stt_models.garage_secret_access_key"
    echo ""
  fi
else
  echo "[OK] key stt-models-app already exists"
  ${GARAGE_CLI} key info stt-models-app 2>/dev/null | grep -E "^(Key|Secret)" || true
fi

# ── Thumbnail worker key ──────────────────────────────────────
echo "[INFO] Ensuring thumbnail-worker key..."
KEY_EXISTS=$(${GARAGE_CLI} key list 2>/dev/null | grep -c "thumbnail-worker" || true)
if [[ "${KEY_EXISTS}" -eq 0 ]]; then
  if [[ -n "${GARAGE_THUMBNAIL_WORKER_ACCESS_KEY_ID:-}" && -n "${GARAGE_THUMBNAIL_WORKER_SECRET_ACCESS_KEY:-}" ]]; then
    ${GARAGE_CLI} key import --yes -n thumbnail-worker "${GARAGE_THUMBNAIL_WORKER_ACCESS_KEY_ID}" "${GARAGE_THUMBNAIL_WORKER_SECRET_ACCESS_KEY}"
    echo "[OK] key thumbnail-worker imported from secrets"
  else
    echo "[ERROR] key thumbnail-worker is missing and no SOPS-backed credentials were provided" >&2
    echo "        Create/import the key out-of-band, then add it under:" >&2
    echo "        apps.garage.thumbnail_worker_access_key_id" >&2
    echo "        apps.garage.thumbnail_worker_secret_access_key" >&2
    exit 1
  fi
else
  echo "[OK] key thumbnail-worker already exists"
  ${GARAGE_CLI} key info thumbnail-worker 2>/dev/null | grep -E "^(Key|Secret)" || true
fi

# ── Grant permissions ────────────────────────────────────────
echo "[INFO] Granting key permissions on buckets..."
${GARAGE_CLI} bucket allow --read --write --owner memos --key memos-app 2>/dev/null || echo "[WARN] could not grant memos permissions"
${GARAGE_CLI} bucket allow --read --write --owner inspiration --key inspiration-app 2>/dev/null || echo "[WARN] could not grant inspiration permissions"
${GARAGE_CLI} bucket allow --read --write --owner twenty --key twenty-app 2>/dev/null || echo "[WARN] could not grant twenty permissions"
${GARAGE_CLI} bucket allow --read --write --owner mimifit-media --key mimifit-resolver 2>/dev/null || echo "[WARN] could not grant MimiFit media permissions"
${GARAGE_CLI} bucket allow --read --write --owner imagia --key imagia-app 2>/dev/null || echo "[WARN] could not grant imagia permissions"
${GARAGE_CLI} bucket allow --read --write --owner brand --key brand-app 2>/dev/null || echo "[WARN] could not grant brand permissions"
${GARAGE_CLI} bucket allow --read --write --owner j12z-assets --key j12z-assets-app 2>/dev/null || echo "[WARN] could not grant j12z-assets permissions"
${GARAGE_CLI} bucket allow --read --write --owner stt-models --key stt-models-app 2>/dev/null || echo "[WARN] could not grant stt-models permissions"

for bucket in memos twenty mimifit-media inspiration imagia brand j12z-assets; do
  ${GARAGE_CLI} bucket allow --read --write "${bucket}" --key thumbnail-worker 2>/dev/null || echo "[WARN] could not grant thumbnail-worker permissions on ${bucket}"
done

echo "[INFO] Garage bootstrap complete"
echo ""
echo "Bucket list:"
${GARAGE_CLI} bucket list 2>/dev/null || true
echo ""
echo "Key list:"
${GARAGE_CLI} key list 2>/dev/null || true
