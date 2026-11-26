import base64
import hashlib
import json

from cryptography.fernet import Fernet, InvalidToken

from backend.config import settings
from backend.core.errors import AppError

DEV_KEK = "vigil-development-kek-not-a-production-secret"


def _material() -> str:
    material = settings.secrets_kek or settings.jwt_secret_key
    if material:
        return material
    if settings.env == "production":
        raise AppError(
            "config_error",
            "Credential encryption is not configured.",
            status_code=503,
        )
    return DEV_KEK


class CredentialCipher:
    def __init__(self, material: str | None = None):
        raw = material or _material()
        digest = hashlib.sha256(raw.encode("utf-8")).digest()
        self._fernet = Fernet(base64.urlsafe_b64encode(digest))

    def encrypt(self, values: dict) -> str:
        payload = json.dumps(values, separators=(",", ":"), sort_keys=True)
        return self._fernet.encrypt(payload.encode("utf-8")).decode("ascii")

    def decrypt(self, blob: str) -> dict:
        try:
            raw = self._fernet.decrypt(blob.encode("ascii"))
        except (InvalidToken, ValueError) as exc:
            raise AppError(
                "credential_error",
                "Stored credentials could not be decrypted.",
                status_code=409,
            ) from exc
        try:
            data = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError) as exc:
            raise AppError(
                "credential_error",
                "Stored credentials are malformed.",
                status_code=409,
            ) from exc
        if not isinstance(data, dict):
            raise AppError(
                "credential_error",
                "Stored credentials are malformed.",
                status_code=409,
            )
        return data


def cipher() -> CredentialCipher:
    return CredentialCipher()


def redact(value: str | None) -> str:
    if not value:
        return ""
    text = str(value)
    if len(text) <= 4:
        return "*" * len(text)
    return f"{'*' * 8}{text[-4:]}"


def redact_mapping(values: dict) -> dict:
    return {key: redact(value) for key, value in values.items()}


def hint(values: dict) -> str | None:
    for key in ("api_key", "token", "access_token", "password"):
        if values.get(key):
            return redact(str(values[key]))
    return None


def canonical_json(values: dict) -> str:
    return json.dumps(values, separators=(",", ":"), sort_keys=True)


def params_hash(connector_id: str, operation: str, params: dict) -> str:
    material = f"{connector_id}\x00{operation}\x00{canonical_json(params)}"
    return hashlib.sha256(material.encode("utf-8")).hexdigest()
