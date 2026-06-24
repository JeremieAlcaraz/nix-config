#!/usr/bin/env bash
# Generate Garage/S3 WebP thumbnails for existing image objects.
# Default convention: s3://brand/<key> -> s3://brand/_thumbs/<key>.webp
set -euo pipefail

BUCKET="${BUCKET:-brand}"
PREFIX="${PREFIX:-}"
THUMB_PREFIX="${THUMB_PREFIX:-_thumbs}"
S3_ENDPOINT="${S3_ENDPOINT:-http://127.0.0.1:3900}"
S3_REGION="${S3_REGION:-garage}"
MAX_DIMENSION="${MAX_DIMENSION:-512}"
QUALITY="${QUALITY:-75}"
OVERWRITE="${OVERWRITE:-0}"
BRAND_ENV_FILE="${BRAND_ENV_FILE:-/root/apps/brand/.env}"

if ! command -v magick >/dev/null 2>&1; then
  echo "[ERROR] missing ImageMagick 'magick' command. Install the imagemagick package." >&2
  exit 1
fi

if [[ -z "${S3_ACCESS_KEY_ID:-}" || -z "${S3_SECRET_ACCESS_KEY:-}" ]]; then
  if [[ ! -f "${BRAND_ENV_FILE}" ]]; then
    echo "[ERROR] missing credentials: set S3_ACCESS_KEY_ID/S3_SECRET_ACCESS_KEY or provide ${BRAND_ENV_FILE}" >&2
    exit 1
  fi

  set -a
  # shellcheck disable=SC1090
  source "${BRAND_ENV_FILE}"
  set +a

  S3_ACCESS_KEY_ID="${S3_ACCESS_KEY_ID:-${BRAND_STORAGE_ACCESS_KEY_ID:-}}"
  S3_SECRET_ACCESS_KEY="${S3_SECRET_ACCESS_KEY:-${BRAND_STORAGE_SECRET_ACCESS_KEY:-}}"
fi

if [[ -z "${S3_ACCESS_KEY_ID:-}" || -z "${S3_SECRET_ACCESS_KEY:-}" ]]; then
  echo "[ERROR] missing S3 credentials after loading environment" >&2
  exit 1
fi

export BUCKET PREFIX THUMB_PREFIX S3_ENDPOINT S3_REGION MAX_DIMENSION QUALITY OVERWRITE
export S3_ACCESS_KEY_ID S3_SECRET_ACCESS_KEY

python3 <<'PY'
import os
import subprocess
import sys
import tempfile
from pathlib import Path

import boto3
from botocore.exceptions import ClientError

bucket = os.environ["BUCKET"]
prefix = os.environ.get("PREFIX", "").strip().lstrip("/")
thumb_prefix = os.environ.get("THUMB_PREFIX", "_thumbs").strip("/")
endpoint = os.environ["S3_ENDPOINT"]
region = os.environ["S3_REGION"]
max_dimension = os.environ["MAX_DIMENSION"]
quality = os.environ["QUALITY"]
overwrite = os.environ.get("OVERWRITE", "0") == "1"

image_extensions = (".jpg", ".jpeg", ".png", ".gif", ".webp", ".avif", ".svg")

s3 = boto3.client(
    "s3",
    endpoint_url=endpoint,
    region_name=region,
    aws_access_key_id=os.environ["S3_ACCESS_KEY_ID"],
    aws_secret_access_key=os.environ["S3_SECRET_ACCESS_KEY"],
)


def is_image_key(key: str) -> bool:
    lower = key.lower()
    return lower.endswith(image_extensions) and not lower.startswith(f"{thumb_prefix}/")


def thumbnail_key(key: str) -> str:
    return f"{thumb_prefix}/{key}.webp"


def object_exists(key: str) -> bool:
    try:
        s3.head_object(Bucket=bucket, Key=key)
        return True
    except ClientError as error:
        code = error.response.get("Error", {}).get("Code")
        if code in {"404", "NoSuchKey", "NotFound"}:
            return False
        raise


def list_keys():
    kwargs = {"Bucket": bucket}
    if prefix:
        kwargs["Prefix"] = prefix

    while True:
        response = s3.list_objects_v2(**kwargs)
        for obj in response.get("Contents", []):
            key = obj.get("Key")
            if key and is_image_key(key):
                yield key

        if not response.get("IsTruncated"):
            break
        kwargs["ContinuationToken"] = response.get("NextContinuationToken")


def convert_to_webp(src: Path, dst: Path):
    cmd = [
        "magick",
        f"{src}[0]",
        "-auto-orient",
        "-thumbnail",
        f"{max_dimension}x{max_dimension}>",
        "-strip",
        "-quality",
        quality,
        f"webp:{dst}",
    ]
    subprocess.run(cmd, check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)


created = 0
skipped = 0
failed = 0
seen = 0

with tempfile.TemporaryDirectory(prefix="garage-thumb-backfill-") as tmpdir:
    tmp = Path(tmpdir)
    for key in list_keys():
        seen += 1
        thumb = thumbnail_key(key)

        if not overwrite and object_exists(thumb):
            skipped += 1
            print(f"[SKIP] {thumb} already exists")
            continue

        suffix = Path(key).suffix or ".img"
        src = tmp / f"source-{seen}{suffix}"
        dst = tmp / f"thumb-{seen}.webp"

        try:
            s3.download_file(bucket, key, str(src))
            convert_to_webp(src, dst)
            s3.upload_file(
                str(dst),
                bucket,
                thumb,
                ExtraArgs={
                    "ContentType": "image/webp",
                    "CacheControl": "public, max-age=31536000, immutable",
                },
            )
            created += 1
            print(f"[OK] {key} -> {thumb} ({dst.stat().st_size} bytes)")
        except Exception as error:  # continue so one bad object does not abort the whole backfill
            failed += 1
            print(f"[WARN] failed {key}: {error}", file=sys.stderr)
        finally:
            src.unlink(missing_ok=True)
            dst.unlink(missing_ok=True)

print(f"[SUMMARY] bucket={bucket} prefix={prefix or '-'} seen={seen} created={created} skipped={skipped} failed={failed}")
if failed:
    sys.exit(2)
PY
