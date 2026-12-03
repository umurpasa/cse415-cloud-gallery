"""Triggered by an S3 ObjectCreated event under uploads/.

Creates a 320px thumbnail under thumbs/ and notifies the Azure API with an
HMAC-signed callback, so the photo becomes "ready" in Cosmos DB.
"""
import hashlib
import hmac
import io
import json
import logging
import os
import urllib.parse
import urllib.request

import boto3
from PIL import Image, ImageOps

log = logging.getLogger()
log.setLevel(logging.INFO)

s3 = boto3.client("s3")
secrets = boto3.client("secretsmanager")

THUMB_SIZE = (320, 320)
_secret_cache = None


def callback_secret() -> bytes:
    global _secret_cache
    if _secret_cache is None:
        resp = secrets.get_secret_value(SecretId=os.environ["CALLBACK_SECRET_ARN"])
        _secret_cache = resp["SecretString"].encode()
    return _secret_cache


def make_thumbnail(data: bytes) -> tuple[bytes, int, int]:
    img = Image.open(io.BytesIO(data))
    img = ImageOps.exif_transpose(img)
    width, height = img.size
    img.thumbnail(THUMB_SIZE)
    if img.mode not in ("RGB", "L"):
        img = img.convert("RGB")
    out = io.BytesIO()
    img.save(out, format="JPEG", quality=85)
    return out.getvalue(), width, height


def notify(payload: dict) -> None:
    body = json.dumps(payload).encode()
    signature = hmac.new(callback_secret(), body, hashlib.sha256).hexdigest()
    req = urllib.request.Request(
        os.environ["CALLBACK_URL"],
        data=body,
        method="POST",
        headers={"Content-Type": "application/json", "X-Signature": signature},
    )
    with urllib.request.urlopen(req, timeout=15) as resp:
        log.info("callback status %s", resp.status)


def handler(event, context):
    for record in event.get("Records", []):
        bucket = record["s3"]["bucket"]["name"]
        key = urllib.parse.unquote_plus(record["s3"]["object"]["key"])
        # key format: uploads/<userId>/<photoId>.<ext>
        parts = key.split("/")
        if len(parts) != 3 or parts[0] != "uploads":
            log.warning("skipping unexpected key %s", key)
            continue
        user_id, filename = parts[1], parts[2]
        photo_id = filename.rsplit(".", 1)[0]

        obj = s3.get_object(Bucket=bucket, Key=key)
        try:
            thumb, width, height = make_thumbnail(obj["Body"].read())
        except Exception:
            log.exception("could not process %s", key)
            notify({"userId": user_id, "photoId": photo_id, "status": "failed"})
            continue

        thumb_key = f"thumbs/{user_id}/{photo_id}.jpg"
        s3.put_object(Bucket=bucket, Key=thumb_key, Body=thumb, ContentType="image/jpeg")
        log.info("thumbnail written %s", thumb_key)

        notify({
            "userId": user_id,
            "photoId": photo_id,
            "status": "ready",
            "thumbKey": thumb_key,
            "width": width,
            "height": height,
        })
    return {"ok": True}
