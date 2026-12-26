"""Shared image handling across the legacy catalog and the V3 media API."""
import ast
from io import BytesIO
from pathlib import Path

import pytest
from PIL import Image, PngImagePlugin, TiffImagePlugin
from sqlalchemy import func, select

from snackup.operation_models import MediaFile


def test_backend_does_not_import_imagemath():
    # GHSA-rr9w-vmjp-9cg9. Keep this unused API out of the application while
    # uploads depend on Pillow. The full dependency audit still runs in CI.
    for path in (Path(__file__).parents[1] / "snackup").rglob("*.py"):
        for node in ast.walk(ast.parse(path.read_bytes())):
            if isinstance(node, (ast.Import, ast.ImportFrom)):
                prefix = (node.module or "") + "." if isinstance(node, ast.ImportFrom) else ""
                for alias in node.names:
                    module = prefix + alias.name
                    assert module.split(".")[:2] != ["PIL", "ImageMath"], f"{path.name}:{node.lineno}"


@pytest.fixture(params=["/api/v1/media", "/api/legacy/v1/media"])
def upload(request, tokens, client):
    def send(content, mime="image/png", name="photo.png"):
        return client.post(request.param, headers=tokens["operator"], data={"purpose": "product"},
                           files={"file": (name, content, mime)})
    return send


def test_mismatched_content_cannot_reach_another_decoder(app, upload, monkeypatch):
    tiff, png = BytesIO(), BytesIO()
    for target, fmt in ((tiff, "TIFF"), (png, "PNG")):
        Image.new("RGB", (8, 8), "green").save(target, fmt)

    def forbidden(*args, **kwargs):
        pytest.fail("The upload selected an undeclared image decoder")

    monkeypatch.setattr(TiffImagePlugin.TiffImageFile, "_open", forbidden)
    monkeypatch.setattr(PngImagePlugin.PngImageFile, "_open", forbidden)
    for response in (upload(tiff.getvalue()), upload(png.getvalue(), "image/jpeg", "photo.jpg")):
        assert response.status_code == 422 and response.json()["error"]["code"] == "INVALID_IMAGE"
    with app.state.db.sessions() as db:
        assert db.scalar(select(func.count()).select_from(MediaFile)) == 0
    assert not list(app.state.settings.media_dir.iterdir())


def test_oversized_side_and_animation_are_rejected_before_pixel_load(upload, monkeypatch):
    wide, animated = BytesIO(), BytesIO()
    Image.new("RGB", (8193, 1), "red").save(wide, "PNG")
    Image.new("RGB", (8, 8), "red").save(animated, "PNG", save_all=True,
                                          append_images=[Image.new("RGB", (8, 8), "blue")])

    def forbidden(*args, **kwargs):
        pytest.fail("Unsupported dimensions or animation reached the pixel decoder")

    monkeypatch.setattr(PngImagePlugin.PngImageFile, "load", forbidden)
    for data in (wide, animated):
        response = upload(data.getvalue())
        assert response.status_code == 422 and response.json()["error"]["code"] == "INVALID_IMAGE"


def test_product_image_formats_used_by_catalog_remain_available(upload, client):
    for fmt, ext, mime in (("JPEG", "jpg", "image/jpeg"), ("JPEG", "jpeg", "image/jpeg"),
                           ("PNG", "png", "image/png"), ("WEBP", "webp", "image/webp")):
        data = BytesIO()
        Image.new("RGB", (32, 24), "green").save(data, fmt)
        response = upload(data.getvalue(), mime, "photo." + ext)
        assert response.status_code == 201, response.text
        stored = client.get(response.json()["url"])
        assert stored.status_code == 200
        with Image.open(BytesIO(stored.content)) as result:
            assert result.format == "WEBP" and result.size == (32, 24)
