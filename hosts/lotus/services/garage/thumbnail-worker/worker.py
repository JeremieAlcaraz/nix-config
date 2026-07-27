#!/usr/bin/env python3
"""Periodic Garage/S3 thumbnail reconciliation worker."""

from __future__ import annotations

import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import boto3
from botocore.exceptions import ClientError

IMAGE_EXTENSIONS = (".jpg", ".jpeg", ".png", ".gif", ".webp", ".avif", ".svg")


def env(name: str, default: str) -> str:
    value = os.environ.get(name, default).strip()
    return value if value else default


ENDPOINT = env("S3_ENDPOINT", "http://garage:3900")
REGION = env("S3_REGION", "garage")
THUMB_PREFIX = env("GARAGE_THUMBNAIL_PREFIX", "_thumbs").strip("/") or "_thumbs"
SOURCE_PREFIX = os.environ.get("GARAGE_THUMBNAIL_SOURCE_PREFIX", "").strip().lstrip("/")
MAX_DIMENSION = env("GARAGE_THUMBNAIL_MAX_DIMENSION", "512")
QUALITY = env("GARAGE_THUMBNAIL_QUALITY", "75")
INTERVAL_SECONDS = int(env("GARAGE_THUMBNAIL_INTERVAL_SECONDS", "300"))
RUN_ONCE = env("GARAGE_THUMBNAIL_RUN_ONCE", "0") == "1"
OVERWRITE = env("GARAGE_THUMBNAIL_OVERWRITE", "0") == "1"
BUCKETS = [bucket.strip() for bucket in env("GARAGE_THUMBNAIL_BUCKETS", "brand").split(",") if bucket.strip()]


def log(message: str) -> None:
    print(message, flush=True)


def env_key_for_bucket(bucket: str, suffix: str) -> str:
    prefix = re.sub(r"[^A-Za-z0-9]", "_", bucket).upper()
    return f"{prefix}_{suffix}"


def credentials_for_bucket(bucket: str) -> tuple[str, str]:
    access_key = (
        os.environ.get("S3_ACCESS_KEY_ID")
        or os.environ.get("GARAGE_THUMBNAIL_ACCESS_KEY_ID")
        or os.environ.get(env_key_for_bucket(bucket, "STORAGE_ACCESS_KEY_ID"))
        or os.environ.get(env_key_for_bucket(bucket, "GARAGE_ACCESS_KEY_ID"))
    )
    secret_key = (
        os.environ.get("S3_SECRET_ACCESS_KEY")
        or os.environ.get("GARAGE_THUMBNAIL_SECRET_ACCESS_KEY")
        or os.environ.get(env_key_for_bucket(bucket, "STORAGE_SECRET_ACCESS_KEY"))
        or os.environ.get(env_key_for_bucket(bucket, "GARAGE_SECRET_ACCESS_KEY"))
    )

    if not access_key or not secret_key:
        raise RuntimeError(f"missing S3 credentials for bucket={bucket}")

    return access_key, secret_key


def s3_client(bucket: str):
    access_key, secret_key = credentials_for_bucket(bucket)
    return boto3.client(
        "s3",
        endpoint_url=ENDPOINT,
        region_name=REGION,
        aws_access_key_id=access_key,
        aws_secret_access_key=secret_key,
    )


def is_image_key(key: str) -> bool:
    lower = key.lower()
    return lower.endswith(IMAGE_EXTENSIONS) and not lower.startswith(f"{THUMB_PREFIX}/")


def thumbnail_key(key: str) -> str:
    return f"{THUMB_PREFIX}/{key}.webp"


def object_exists(client, bucket: str, key: str) -> bool:
    try:
        client.head_object(Bucket=bucket, Key=key)
        return True
    except ClientError as error:
        code = error.response.get("Error", {}).get("Code")
        if code in {"404", "NoSuchKey", "NotFound"}:
            return False
        raise


def list_image_keys(client, bucket: str):
    kwargs = {"Bucket": bucket}
    if SOURCE_PREFIX:
        kwargs["Prefix"] = SOURCE_PREFIX
    while True:
        response = client.list_objects_v2(**kwargs)
        for obj in response.get("Contents", []):
            key = obj.get("Key")
            if key and is_image_key(key):
                yield key

        if not response.get("IsTruncated"):
            break
        kwargs["ContinuationToken"] = response.get("NextContinuationToken")


def imagemagick_command() -> str:
    command = shutil.which("magick") or shutil.which("convert")
    if not command:
        raise RuntimeError("missing ImageMagick command: expected magick or convert")
    return command


def convert_to_webp(src: Path, dst: Path) -> None:
    cmd = [
        imagemagick_command(),
        f"{src}[0]",
        "-auto-orient",
        "-thumbnail",
        f"{MAX_DIMENSION}x{MAX_DIMENSION}>",
        "-strip",
        "-quality",
        QUALITY,
        f"webp:{dst}",
    ]
    subprocess.run(cmd, check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def reconcile_bucket(bucket: str) -> tuple[int, int, int, int]:
    client = s3_client(bucket)
    seen = created = skipped = failed = 0

    with tempfile.TemporaryDirectory(prefix=f"garage-thumbnail-{bucket}-") as tmpdir:
        tmp = Path(tmpdir)
        for key in list_image_keys(client, bucket):
            seen += 1
            thumb = thumbnail_key(key)

            src: Path | None = None
            dst: Path | None = None

            try:
                if not OVERWRITE and object_exists(client, bucket, thumb):
                    skipped += 1
                    continue

                suffix = Path(key).suffix or ".img"
                src = tmp / f"source-{seen}{suffix}"
                dst = tmp / f"thumb-{seen}.webp"

                client.download_file(bucket, key, str(src))
                convert_to_webp(src, dst)
                client.upload_file(
                    str(dst),
                    bucket,
                    thumb,
                    ExtraArgs={
                        "ContentType": "image/webp",
                        "CacheControl": "public, max-age=31536000, immutable",
                    },
                )
                created += 1
                log(f"[OK] bucket={bucket} key={key} thumb={thumb} bytes={dst.stat().st_size}")
            except Exception as error:  # noqa: BLE001 - continue reconciling after one bad object
                failed += 1
                print(f"[WARN] bucket={bucket} key={key} error={error}", file=sys.stderr, flush=True)
            finally:
                if src is not None:
                    src.unlink(missing_ok=True)
                if dst is not None:
                    dst.unlink(missing_ok=True)

    log(f"[SUMMARY] bucket={bucket} seen={seen} created={created} skipped={skipped} failed={failed}")
    return seen, created, skipped, failed


def run_cycle() -> int:
    total_failed = 0
    for bucket in BUCKETS:
        try:
            _, _, _, failed = reconcile_bucket(bucket)
            total_failed += failed
        except Exception as error:  # noqa: BLE001 - keep other buckets alive
            total_failed += 1
            print(f"[ERROR] bucket={bucket} reconcile_failed={error}", file=sys.stderr, flush=True)
    return total_failed


def main() -> int:
    if not BUCKETS:
        print("[ERROR] no buckets configured", file=sys.stderr)
        return 2

    log(
        "[INFO] Garage thumbnail worker starting "
        f"buckets={','.join(BUCKETS)} endpoint={ENDPOINT} interval={INTERVAL_SECONDS}s "
        f"thumb_prefix={THUMB_PREFIX} source_prefix={SOURCE_PREFIX or '-'} "
        f"max_dimension={MAX_DIMENSION} quality={QUALITY} overwrite={int(OVERWRITE)}"
    )

    while True:
        failed = run_cycle()
        if RUN_ONCE:
            return 2 if failed else 0
        time.sleep(INTERVAL_SECONDS)


if __name__ == "__main__":
    raise SystemExit(main())
