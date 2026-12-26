"""Common boundaries for untrusted images from both upload APIs."""
from contextlib import contextmanager
from io import BytesIO
from typing import Iterator
import warnings

from PIL import Image

from .common import require
from .errors import ApiError


_DECODERS = {"image/jpeg": "JPEG", "image/png": "PNG", "image/webp": "WEBP"}


@contextmanager
def validated_image(content: bytes, content_type: str | None, *, invalid_message: str) -> Iterator[Image.Image]:
    """Decode only the claimed format and validate dimensions before loading pixels."""
    expected = _DECODERS.get(content_type)
    require(expected is not None, 422, "INVALID_IMAGE", "Usa JPEG, PNG o WebP.")
    try:
        with warnings.catch_warnings():
            warnings.simplefilter("error", Image.DecompressionBombWarning)
            # A supplied MIME type can select one allowed decoder, never enable
            # unrestricted detection of other formats such as TIFF.
            with Image.open(BytesIO(content), formats=(expected,)) as source:
                require(source.format == expected, 422, "INVALID_IMAGE", "El contenido no coincide con el tipo declarado.")
                require(source.width * source.height <= 20_000_000 and max(source.size) <= 8192,
                        422, "INVALID_IMAGE", "La imagen excede las dimensiones permitidas.")
                require(getattr(source, "n_frames", 1) == 1, 422, "INVALID_IMAGE", "Usa una imagen sin animación.")
                source.load()
                yield source
    except (OSError, ValueError, Image.DecompressionBombError, Image.DecompressionBombWarning):
        raise ApiError(422, "INVALID_IMAGE", invalid_message) from None
