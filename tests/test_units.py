import hashlib
import hmac
import io
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "api"))
sys.path.insert(0, str(ROOT / "lambda" / "thumbnail"))

import pytest  # noqa: E402
from PIL import Image  # noqa: E402

import auth  # noqa: E402


def test_signature_accepts_valid_and_rejects_tampered():
    secret, body = b"s3cret", b'{"photoId":"1"}'
    good = hmac.new(secret, body, hashlib.sha256).hexdigest()
    assert auth.verify_signature(body, good, secret)
    assert not auth.verify_signature(body + b" ", good, secret)
    assert not auth.verify_signature(body, None, secret)


def test_bearer_header_required():
    with pytest.raises(auth.AuthError):
        auth.validate_bearer(None)
    with pytest.raises(auth.AuthError):
        auth.validate_bearer("Basic abc")


def test_thumbnail_is_smaller_and_keeps_original_size(monkeypatch):
    monkeypatch.setenv("AWS_DEFAULT_REGION", "eu-central-1")
    import handler

    src = io.BytesIO()
    Image.new("RGBA", (1600, 900), (200, 50, 50, 255)).save(src, format="PNG")
    thumb, width, height = handler.make_thumbnail(src.getvalue())
    assert (width, height) == (1600, 900)
    img = Image.open(io.BytesIO(thumb))
    assert img.format == "JPEG" and max(img.size) == 320
