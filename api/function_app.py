import json
import logging
import uuid
from datetime import datetime, timezone

import azure.functions as func
from azure.cosmos.exceptions import CosmosResourceNotFoundError

import clients
from auth import AuthError, validate_bearer, verify_signature

app = func.FunctionApp(http_auth_level=func.AuthLevel.ANONYMOUS)

ALLOWED_TYPES = {"image/jpeg": "jpg", "image/png": "png", "image/webp": "webp"}
URL_TTL = 900  # seconds


def reply(body, status=200):
    return func.HttpResponse(json.dumps(body), status_code=status, mimetype="application/json")


def current_user(req: func.HttpRequest) -> dict:
    return validate_bearer(req.headers.get("Authorization"))


def presign(method: str, key: str, **extra) -> str:
    params = {"Bucket": clients.bucket(), "Key": key, **extra}
    return clients.s3().generate_presigned_url(method, Params=params, ExpiresIn=URL_TTL)


def public_view(doc: dict) -> dict:
    view = {k: doc.get(k) for k in ("id", "caption", "status", "createdAt", "width", "height")}
    if doc.get("status") == "ready":
        view["thumbUrl"] = presign("get_object", doc["thumbKey"])
        view["originalUrl"] = presign("get_object", doc["key"])
    return view


@app.route(route="health", methods=["GET"])
def health(req: func.HttpRequest) -> func.HttpResponse:
    return reply({"status": "ok"})


@app.route(route="photos", methods=["GET"])
def list_photos(req: func.HttpRequest) -> func.HttpResponse:
    try:
        user = current_user(req)
    except AuthError as exc:
        return reply({"error": str(exc)}, 401)
    items = clients.photos_container().query_items(
        "SELECT * FROM c WHERE c.userId = @u ORDER BY c.createdAt DESC",
        parameters=[{"name": "@u", "value": user["oid"]}],
        partition_key=user["oid"],
    )
    return reply([public_view(d) for d in items])


@app.route(route="photos", methods=["POST"])
def create_photo(req: func.HttpRequest) -> func.HttpResponse:
    """Registers a photo and returns a presigned S3 URL for the browser upload."""
    try:
        user = current_user(req)
    except AuthError as exc:
        return reply({"error": str(exc)}, 401)
    try:
        body = req.get_json()
    except ValueError:
        return reply({"error": "invalid json"}, 400)

    content_type = body.get("contentType")
    if content_type not in ALLOWED_TYPES:
        return reply({"error": "only jpeg, png or webp"}, 400)
    caption = str(body.get("caption", ""))[:200]

    photo_id = uuid.uuid4().hex
    key = f"uploads/{user['oid']}/{photo_id}.{ALLOWED_TYPES[content_type]}"
    doc = {
        "id": photo_id,
        "userId": user["oid"],
        "caption": caption,
        "key": key,
        "status": "uploading",
        "createdAt": datetime.now(timezone.utc).isoformat(),
    }
    clients.photos_container().create_item(doc)
    upload_url = presign("put_object", key, ContentType=content_type)
    return reply({"id": photo_id, "uploadUrl": upload_url}, 201)


@app.route(route="photos/{photo_id}", methods=["DELETE"])
def delete_photo(req: func.HttpRequest) -> func.HttpResponse:
    try:
        user = current_user(req)
    except AuthError as exc:
        return reply({"error": str(exc)}, 401)
    photo_id = req.route_params["photo_id"]
    container = clients.photos_container()
    try:
        doc = container.read_item(photo_id, partition_key=user["oid"])
    except CosmosResourceNotFoundError:
        return reply({"error": "not found"}, 404)
    for key in (doc.get("key"), doc.get("thumbKey")):
        if key:
            clients.s3().delete_object(Bucket=clients.bucket(), Key=key)
    container.delete_item(photo_id, partition_key=user["oid"])
    return reply({"deleted": photo_id})


@app.route(route="callback/thumbnail", methods=["POST"])
def thumbnail_callback(req: func.HttpRequest) -> func.HttpResponse:
    """Called by the AWS Lambda after it creates the thumbnail."""
    body = req.get_body()
    secret = clients.secret("callback-secret").encode()
    if not verify_signature(body, req.headers.get("X-Signature"), secret):
        return reply({"error": "bad signature"}, 403)

    data = json.loads(body)
    container = clients.photos_container()
    try:
        doc = container.read_item(data["photoId"], partition_key=data["userId"])
    except CosmosResourceNotFoundError:
        return reply({"error": "not found"}, 404)

    doc["status"] = data.get("status", "failed")
    for field in ("thumbKey", "width", "height"):
        if field in data:
            doc[field] = data[field]
    container.replace_item(doc["id"], doc)
    logging.info("photo %s is %s", doc["id"], doc["status"])
    return reply({"ok": True})
