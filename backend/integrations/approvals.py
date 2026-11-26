import hashlib
import hmac
import secrets
from datetime import datetime, timedelta

from sqlalchemy.orm import Session

from backend.core.errors import AppError
from backend.integrations.models import IntegrationApproval

APPROVAL_TTL = timedelta(minutes=10)


def _hash(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


def issue(
    db: Session,
    *,
    user_id: int,
    connector_id: str,
    operation: str,
    params_hash: str,
) -> tuple[str, datetime]:
    token = secrets.token_urlsafe(32)
    expires_at = datetime.now() + APPROVAL_TTL
    db.add(
        IntegrationApproval(
            user_id=user_id,
            connector_id=connector_id,
            operation=operation,
            params_hash=params_hash,
            token_hash=_hash(token),
            expires_at=expires_at,
        )
    )
    db.commit()
    return token, expires_at


def consume(
    db: Session,
    *,
    user_id: int,
    connector_id: str,
    operation: str,
    params_hash: str,
    token: str,
) -> None:
    if not token:
        raise AppError("approval_required", "This action needs your approval.", 409)
    record = (
        db.query(IntegrationApproval)
        .filter(IntegrationApproval.token_hash == _hash(token))
        .first()
    )
    if record is None or not hmac.compare_digest(record.token_hash, _hash(token)):
        raise AppError("approval_invalid", "That approval token is not valid.", 409)
    if record.used_at is not None:
        raise AppError("approval_reused", "That approval token was already used.", 409)
    if record.expires_at < datetime.now():
        raise AppError("approval_expired", "That approval expired. Request a new one.", 409)
    if (
        record.user_id != user_id
        or record.connector_id != connector_id
        or record.operation != operation
        or record.params_hash != params_hash
    ):
        raise AppError("approval_mismatch", "That approval was for a different action.", 409)
    record.used_at = datetime.now()
    db.commit()
