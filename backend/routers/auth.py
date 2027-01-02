import hmac
import logging
from datetime import datetime, timedelta, timezone
from typing import Optional

import bcrypt
import httpx
import jwt as pyjwt
from eth_account.messages import encode_defunct
from eth_account import Account
from fastapi import APIRouter, Depends, HTTPException, Header, Request
from google.oauth2 import id_token as google_id_token
from google.auth.transport import requests as google_requests
from pydantic import BaseModel, EmailStr
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from backend.config import settings
from backend.auth.passwords import build_hasher, verify_password
from backend.auth.clerk import get_clerk_verifier
from backend.core.errors import AppError
from backend.database import get_db
from backend.middleware import (
    check_auth_endpoint_limit,
    check_auth_rate_limit,
    record_auth_failure,
    reset_auth_rate_limit,
)
from backend.models import User
from backend.rls import apply_request_identity

logger = logging.getLogger("vigil.auth")
router = APIRouter(prefix="/api/auth", tags=["auth"])

NONCES: dict[str, dict] = {}
NONCE_EXPIRY_SECONDS = 300

PASSWORD_MIN = 8
PASSWORD_MAX = 128

AUTH_METHOD_ORDER = [
    "free",
    "email",
    "google",
    "github",
    "wallet",
    "admin",
]


def _jwt_secret() -> str:
    if settings.jwt_secret_key:
        return settings.jwt_secret_key
    import hashlib
    return hashlib.sha256(f"vigil:{settings.auth_password}".encode()).hexdigest()


def _make_jwt(user_id: int, wallet_address: str | None = None, role: str | None = None) -> str:
    now = datetime.now(timezone.utc)
    payload = {
        "sub": str(user_id),
        "iat": now,
        "exp": now + timedelta(hours=settings.jwt_expire_hours),
    }
    if wallet_address:
        payload["wallet"] = wallet_address
    if role:
        payload["role"] = role
    return pyjwt.encode(payload, _jwt_secret(), algorithm=settings.jwt_algorithm)


def decode_token(token: str) -> dict:
    try:
        payload = pyjwt.decode(
            token, _jwt_secret(), algorithms=[settings.jwt_algorithm]
        )
    except pyjwt.ExpiredSignatureError:
        raise HTTPException(status_code=401, detail="Token expired")
    except pyjwt.InvalidTokenError:
        raise HTTPException(status_code=401, detail="Invalid token")
    try:
        user_id = int(payload["sub"])
    except (KeyError, TypeError, ValueError):
        raise HTTPException(status_code=401, detail="Invalid token subject")
    return {
        "user_id": user_id,
        "expires_at": datetime.fromtimestamp(payload["exp"], tz=timezone.utc),
        "wallet": payload.get("wallet"),
        "role": payload.get("role"),
    }


def verify_token(authorization: str | None = Header(None)) -> dict:
    if not authorization:
        raise HTTPException(status_code=401, detail="Missing Authorization header")
    scheme, _, token = authorization.partition(" ")
    if scheme.lower() != "bearer" or not token:
        raise HTTPException(status_code=401, detail="Invalid Authorization format")
    return decode_token(token)


def get_current_user(
    token_data: dict = Depends(verify_token),
    db: Session = Depends(get_db),
) -> User:
    user = db.query(User).filter(User.id == token_data["user_id"]).first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")
    if settings.env.lower() == "production" and user.auth_method == "free":
        raise HTTPException(status_code=403, detail="Shared operator disabled")
    apply_request_identity(db, token_data)
    return user


def require_admin(
    token_data: dict = Depends(verify_token),
    db: Session = Depends(get_db),
) -> User:
    """Only the admin space may pass this gate."""
    if token_data.get("role") != "admin":
        raise HTTPException(status_code=403, detail="Admin access required")
    user = db.query(User).filter(User.id == token_data["user_id"]).first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")
    apply_request_identity(db, token_data)
    return user



def _extract_token(request: Request) -> str | None:
    auth = request.headers.get("Authorization", "")
    if auth.startswith("Bearer "):
        return auth[7:]
    return None


async def _get_current_user_from_request(request: Request, db: Session) -> User | None:
    token = _extract_token(request)
    if not token:
        return None
    try:
        payload = pyjwt.decode(
            token, _jwt_secret(), algorithms=[settings.jwt_algorithm]
        )
        user_id = payload.get("user_id") or int(payload.get("sub", 0))
        if not user_id:
            return None
        return db.query(User).filter(User.id == user_id).first()
    except Exception:
        return None


def _client_of(request: Request) -> str:
    client = request.client.host if request.client else "unknown"
    forwarded = request.headers.get("x-forwarded-for")
    if forwarded:
        client = forwarded.split(",")[0].strip()
    return client


def _guard_sign_in_budget(request: Request, path: str) -> None:
    """Keep a sign-in path inside its request budget."""
    allowed, retry = check_auth_endpoint_limit(path, _client_of(request))
    if not allowed:
        raise HTTPException(
            status_code=429,
            detail=f"Too many sign-in attempts. Try again in {retry} seconds.",
            headers={"Retry-After": str(retry)},
        )


def _user_to_dict(user: User) -> dict:
    d: dict = {
        "id": user.id,
        "name": user.name,
        "auth_method": user.auth_method,
        "created_at": user.created_at.isoformat(),
    }
    if user.email:
        d["email"] = user.email
    if user.email_verified:
        d["email_verified"] = user.email_verified
    if user.google_id:
        d["google_id"] = user.google_id
    if user.github_id:
        d["github_id"] = user.github_id
    if user.wallet_address:
        d["wallet_address"] = user.wallet_address
    if user.avatar_url:
        d["avatar_url"] = user.avatar_url
    if user.telegram_chat_id:
        d["telegram_chat_id"] = user.telegram_chat_id
    return d


def _unified_login(
    db: Session,
    *,
    name: str,
    email: Optional[str] = None,
    auth_method: str,
    google_id: Optional[str] = None,
    github_id: Optional[str] = None,
    wallet_address: Optional[str] = None,
    avatar_url: Optional[str] = None,
    email_verified: bool = False,
) -> dict:
    user: User | None = None

    if auth_method == "email" and email:
        user = db.query(User).filter(User.email == email).first()
    elif auth_method == "google" and google_id:
        user = db.query(User).filter(
            (User.google_id == google_id) | (User.email == email)
        ).first() if email else db.query(User).filter(User.google_id == google_id).first()
    elif auth_method == "github" and github_id:
        user = db.query(User).filter(
            (User.github_id == github_id) | (User.email == email)
        ).first() if email else db.query(User).filter(User.github_id == github_id).first()
    elif auth_method == "wallet" and wallet_address:
        wallet_lower = wallet_address.lower()
        user = db.query(User).filter(User.wallet_address == wallet_lower).first()

    if not user:
        user = User(
            name=name,
            email=email,
            auth_method=auth_method,
            google_id=google_id,
            github_id=github_id,
            wallet_address=wallet_address.lower() if wallet_address else None,
            avatar_url=avatar_url,
            email_verified=email_verified,
        )
        db.add(user)
        db.commit()
        db.refresh(user)
        logger.info("Created new user id=%s via %s", user.id, auth_method)
    else:
        changed = False
        if google_id and not user.google_id:
            user.google_id = google_id
            changed = True
        if github_id and not user.github_id:
            user.github_id = github_id
            changed = True
        if wallet_address and not user.wallet_address:
            user.wallet_address = wallet_address.lower()
            changed = True
        if email and not user.email:
            user.email = email
            changed = True
        if avatar_url and not user.avatar_url:
            user.avatar_url = avatar_url
            changed = True
        if changed:
            db.commit()
            db.refresh(user)
            logger.info("Linked provider for user id=%s", user.id)

    token = _make_jwt(user.id, user.wallet_address)
    return {"token": token, "user": _user_to_dict(user)}


# ── Request / Response models ──


class RegisterRequest(BaseModel):
    name: str
    email: EmailStr
    password: str


class LoginRequest(BaseModel):
    email: EmailStr
    password: str


class GoogleLoginRequest(BaseModel):
    id_token: str


class ClerkLoginRequest(BaseModel):
    token: str


class GitHubAuthRequest(BaseModel):
    code: str


class NonceRequest(BaseModel):
    address: str


class NonceResponse(BaseModel):
    nonce: str
    address: str


class WalletLoginRequest(BaseModel):
    address: str
    signature: str
    nonce: str


class AuthResponse(BaseModel):
    token: str
    user: dict


# ── 1. Email / Password ──


@router.post("/register", response_model=AuthResponse)
def register(request: Request, body: RegisterRequest, db: Session = Depends(get_db)):
    _guard_sign_in_budget(request, "/api/auth/register")
    existing = db.query(User).filter(User.email == body.email).first()
    if existing:
        raise HTTPException(status_code=409, detail="Email already registered")

    if len(body.password) < PASSWORD_MIN or len(body.password) > PASSWORD_MAX:
        raise HTTPException(status_code=400, detail="Password must be 8-128 characters")

    # Create the identity and its hash atomically. A concurrent registration
    # must not replace the password of the winner.
    user = User(name=body.name, email=body.email, auth_method="email",
                email_verified=False, password_hash=_password_hasher().hash(body.password))
    db.add(user)
    try:
        db.commit()
    except IntegrityError as exc:
        db.rollback()
        raise HTTPException(status_code=409, detail="Email already registered") from exc
    db.refresh(user)
    return {"token": _make_jwt(user.id), "user": _user_to_dict(user)}


def _password_hasher():
    return build_hasher(time_cost=settings.argon2_time_cost,
                        memory_cost=settings.argon2_memory_cost,
                        parallelism=settings.argon2_parallelism)


@router.post("/login", response_model=AuthResponse)
def login(request: Request, body: LoginRequest, db: Session = Depends(get_db)):
    _guard_sign_in_budget(request, "/api/auth/login")
    client = request.client.host if request.client else "unknown"
    if not check_auth_rate_limit(client):
        raise HTTPException(status_code=429, detail="Too many login attempts. Try again in 5 minutes.")
    user = db.query(User).filter(User.email == body.email).first()
    if not user or not user.password_hash:
        record_auth_failure(client)
        raise HTTPException(status_code=401, detail="Invalid email or password")

    legacy = user.password_hash.startswith(("$2a$", "$2b$", "$2y$"))
    if legacy:
        try:
            supplied = body.password.encode()
            valid = len(supplied) <= 72 and bcrypt.checkpw(supplied, user.password_hash.encode())
        except ValueError:
            valid = False
    else:
        valid = verify_password(body.password, user.password_hash).ok
    if not valid:
        record_auth_failure(client)
        raise HTTPException(status_code=401, detail="Invalid email or password")

    if legacy:
        old = user.password_hash
        updated = db.query(User).filter(User.id == user.id, User.password_hash == old).update(
            {User.password_hash: _password_hasher().hash(body.password)}
        )
        if not updated:
            db.rollback()
            raise HTTPException(status_code=401, detail="Please log in again")
        db.commit()
    reset_auth_rate_limit(client)
    return _unified_login(
        db,
        name=user.name,
        email=user.email,
        auth_method="email",
        email_verified=user.email_verified,
    )


# ── 1b. Clerk ──
#
# Clerk owns identity: the phone signs in with Clerk and sends the signed
# session token. Vigil verifies that token against Clerk's JWKS, resolves the
# account by the Clerk user id and mints its own API token for the rest of the
# app. The account is keyed by the Clerk user id, never by anything the client
# sends, so one account can never reach another account's data.

CLERK_BACKEND_API = "https://api.clerk.com/v1"


def _clerk_profile_from_claims(claims: dict) -> dict:
    """Build the account details out of the verified session token.

    The token already carries the identity, so a sign-in works even when the
    backend holds no Clerk secret key.
    """
    addresses = claims.get("email_addresses") or []
    entries: list[dict] = []
    if isinstance(addresses, list):
        for entry in addresses:
            if isinstance(entry, dict):
                entries.append(
                    {
                        "id": entry.get("id"),
                        "email_address": entry.get("email_address")
                        or entry.get("email"),
                        "verification": {"status": "verified"},
                    }
                )
            elif isinstance(entry, str):
                entries.append(
                    {
                        "id": None,
                        "email_address": entry,
                        "verification": {"status": "verified"},
                    }
                )
    single = claims.get("email_address")
    if isinstance(single, str) and single and not entries:
        entries.append(
            {
                "id": claims.get("primary_email_address_id"),
                "email_address": single,
                "verification": {"status": "verified"},
            }
        )
    return {
        "id": claims.get("sub"),
        "email_addresses": entries,
        "primary_email_address_id": claims.get("primary_email_address_id"),
        "first_name": claims.get("first_name"),
        "last_name": claims.get("last_name"),
        "username": claims.get("username"),
        "image_url": claims.get("image_url"),
    }


def _clerk_profile(user_id: str) -> dict:
    secret = settings.clerk_secret_key
    if not secret:
        return {}
    try:
        response = httpx.get(
            f"{CLERK_BACKEND_API}/users/{user_id}",
            headers={"Authorization": f"Bearer {secret}"},
            timeout=10.0,
        )
    except httpx.HTTPError:
        raise HTTPException(
            status_code=503, detail="Clerk is unreachable. Try again in a moment."
        )
    if response.status_code >= 400:
        logger.warning(
            "Clerk profile lookup failed user=%s status=%s", user_id, response.status_code
        )
        return {}
    return response.json()


def _clerk_email(profile: dict) -> str | None:
    """Pick the primary email address out of a Clerk profile."""
    addresses = profile.get("email_addresses") or []
    if not isinstance(addresses, list):
        return None
    primary_id = profile.get("primary_email_address_id")
    chosen: dict | None = None
    for entry in addresses:
        if not isinstance(entry, dict):
            continue
        if primary_id and entry.get("id") == primary_id:
            chosen = entry
            break
        if chosen is None:
            verification = entry.get("verification") or {}
            if isinstance(verification, dict) and verification.get("status") == "verified":
                chosen = entry
    if chosen is None and addresses and isinstance(addresses[0], dict):
        chosen = addresses[0]
    if chosen is None:
        return None
    email = (chosen.get("email_address") or "").strip().lower()
    return email or None


def _clerk_account(
    db: Session, clerk_user_id: str, profile: dict
) -> User:
    email = _clerk_email(profile)
    name = " ".join(
        part for part in [profile.get("first_name"), profile.get("last_name")] if part
    ).strip()
    if not name:
        name = (profile.get("username") or "").strip()
    if not name:
        name = email.split("@")[0] if email else "Vigil User"
    avatar = profile.get("image_url")

    user = db.query(User).filter(User.clerk_user_id == clerk_user_id).first()
    if user is not None:
        changed = False
        if email and not user.email:
            user.email = email
            changed = True
        if avatar and not user.avatar_url:
            user.avatar_url = avatar
            changed = True
        if not user.email_verified:
            user.email_verified = True
            changed = True
        if changed:
            db.commit()
            db.refresh(user)
        return user

    if email:
        existing = db.query(User).filter(User.email == email).first()
        if existing is not None and not existing.clerk_user_id:
            existing.clerk_user_id = clerk_user_id
            existing.auth_method = "clerk"
            existing.email_verified = True
            if not existing.name:
                existing.name = name
            existing.password_hash = None
            existing.google_id = None
            existing.github_id = None
            existing.wallet_address = None
            if not existing.avatar_url and avatar:
                existing.avatar_url = avatar
            db.commit()
            db.refresh(existing)
            logger.info("Linked legacy account id=%s to Clerk", existing.id)
            return existing

    user = User(
        name=name,
        email=email,
        auth_method="clerk",
        clerk_user_id=clerk_user_id,
        avatar_url=avatar,
        email_verified=True,
    )
    db.add(user)
    try:
        db.commit()
    except Exception:
        db.rollback()
        user.email = None
        db.add(user)
        db.commit()
    db.refresh(user)
    logger.info("Created new user id=%s via clerk", user.id)
    return user


@router.post("/clerk", response_model=AuthResponse)
def clerk_login(
    request: Request, body: ClerkLoginRequest, db: Session = Depends(get_db)
):
    _guard_sign_in_budget(request, "/api/auth/clerk")
    client = request.client.host if request.client else "unknown"
    if not check_auth_rate_limit(client):
        raise HTTPException(
            status_code=429,
            detail="Too many login attempts. Try again in 5 minutes.",
        )
    try:
        principal = get_clerk_verifier().verify(body.token)
    except AppError as exc:
        record_auth_failure(client)
        raise HTTPException(status_code=exc.status_code, detail=exc.message)
    profile = _clerk_profile(principal.user_id)
    if not profile:
        profile = _clerk_profile_from_claims(principal.claims)
    user = _clerk_account(db, principal.user_id, profile)
    reset_auth_rate_limit(client)
    return {
        "token": _make_jwt(user.id, user.wallet_address),
        "user": _user_to_dict(user),
    }


# ── 1c. Free access ──
#
# Free access means no account at all. The phone asks for a free session and
# the backend hands back a normal Vigil token for the local operator account.
# Nothing outside this machine is contacted, so Vigil keeps working when an
# identity provider (Clerk, Google, GitHub) is unreachable or gone.


class FreeLoginRequest(BaseModel):
    device_id: Optional[str] = None


@router.post("/free", response_model=AuthResponse)
def free_login(request: Request, db: Session = Depends(get_db)):
    if settings.env.lower() == "production":
        raise HTTPException(status_code=403, detail="Shared operator disabled. Sign in with an account.")
    _guard_sign_in_budget(request, "/api/auth/free")
    user = (
        db.query(User)
        .filter(User.auth_method == "free")
        .order_by(User.id)
        .first()
    )
    if user is None:
        user = User(
            name="Operator",
            email=None,
            auth_method="free",
            email_verified=False,
        )
        db.add(user)
        db.commit()
        db.refresh(user)
        logger.info("Created free access user id=%s", user.id)
    return {
        "token": _make_jwt(user.id, user.wallet_address),
        "user": _user_to_dict(user),
    }


# ── 2. Google OAuth ──


@router.post("/google", response_model=AuthResponse)
def google_login(body: GoogleLoginRequest, db: Session = Depends(get_db)):
    if not settings.google_oauth_client_id:
        raise HTTPException(status_code=503, detail="Google OAuth not configured")

    try:
        info = google_id_token.verify_oauth2_token(
            body.id_token,
            google_requests.Request(),
            settings.google_oauth_client_id,
        )
    except ValueError as e:
        raise HTTPException(status_code=401, detail=f"Invalid Google token: {e}")

    google_id = info.get("sub")
    email = info.get("email", "")
    name = info.get("name", email.split("@")[0] or "Google User")
    avatar = info.get("picture")

    if not google_id:
        raise HTTPException(status_code=401, detail="Google token missing sub")

    return _unified_login(
        db,
        name=name,
        email=email or None,
        auth_method="google",
        google_id=google_id,
        avatar_url=avatar,
        email_verified=info.get("email_verified", "true") == "true",
    )


# ── 3. GitHub OAuth ──


@router.post("/github", response_model=AuthResponse)
async def github_login(body: GitHubAuthRequest, db: Session = Depends(get_db)):
    if not settings.github_oauth_client_id or not settings.github_oauth_client_secret:
        raise HTTPException(status_code=503, detail="GitHub OAuth not configured")

    async with httpx.AsyncClient(timeout=15) as client:
        token_resp = await client.post(
            "https://github.com/login/oauth/access_token",
            json={
                "client_id": settings.github_oauth_client_id,
                "client_secret": settings.github_oauth_client_secret,
                "code": body.code,
            },
            headers={"Accept": "application/json"},
        )
    if token_resp.status_code != 200:
        raise HTTPException(status_code=401, detail="GitHub token exchange failed")

    token_data = token_resp.json()
    access_token = token_data.get("access_token")
    if not access_token:
        raise HTTPException(status_code=401, detail="GitHub did not return access token")

    headers = {"Authorization": f"Bearer {access_token}", "Accept": "application/vnd.github+json"}
    async with httpx.AsyncClient(timeout=15) as client:
        user_resp = await client.get("https://api.github.com/user", headers=headers)
    if user_resp.status_code != 200:
        raise HTTPException(status_code=401, detail="Failed to fetch GitHub user")

    gh = user_resp.json()
    github_id = str(gh.get("id"))
    name = gh.get("name") or gh.get("login") or "GitHub User"
    email = gh.get("email")
    avatar = gh.get("avatar_url")

    if not email:
        async with httpx.AsyncClient(timeout=15) as client:
            emails_resp = await client.get(
                "https://api.github.com/user/emails", headers=headers
            )
        if emails_resp.status_code == 200:
            for e in emails_resp.json():
                if e.get("primary") and e.get("verified"):
                    email = e["email"]
                    break

    return _unified_login(
        db,
        name=name,
        email=email,
        auth_method="github",
        github_id=github_id,
        avatar_url=avatar,
        email_verified=True,
    )


# ── 4. Wallet (Ethereum / EIP-191) ──


@router.post("/nonce", response_model=NonceResponse)
def get_nonce(body: NonceRequest):
    import secrets
    import time as time_module
    address = body.address.lower()
    nonce = secrets.token_hex(16)
    NONCES[address] = {
        "nonce": nonce,
        "expires_at": time_module.time() + NONCE_EXPIRY_SECONDS,
    }
    return NonceResponse(nonce=nonce, address=address)


@router.post("/wallet-login", response_model=AuthResponse)
def wallet_login(body: WalletLoginRequest, db: Session = Depends(get_db)):
    import time as time_module
    address = body.address.lower()
    nonce_data = NONCES.pop(address, None)
    if not nonce_data:
        raise HTTPException(status_code=400, detail="No nonce requested")
    if time_module.time() > nonce_data["expires_at"]:
        raise HTTPException(status_code=400, detail="Nonce expired")
    if body.nonce != nonce_data["nonce"]:
        raise HTTPException(status_code=400, detail="Invalid nonce")

    message = f"Vigil\nAddress: {address}\nNonce: {nonce_data['nonce']}"
    try:
        message_hash = encode_defunct(text=message)
        recovered = Account.recover_message(message_hash, signature=body.signature)
        if recovered.lower() != address:
            raise HTTPException(status_code=401, detail="Signature does not match address")
    except Exception as e:
        raise HTTPException(status_code=401, detail=f"Signature verification failed: {e}")

    user = db.query(User).filter(User.wallet_address == address).first()
    if user:
        return _unified_login(
            db,
            name=user.name,
            wallet_address=address,
            auth_method="wallet",
        )

    return _unified_login(
        db,
        name=address[:10],
        wallet_address=address,
        auth_method="wallet",
    )


@router.post("/connect-wallet")
def connect_wallet(
    body: WalletLoginRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    import time as time_module
    address = body.address.lower()
    nonce_data = NONCES.pop(address, None)
    if not nonce_data:
        raise HTTPException(status_code=400, detail="No nonce requested")
    if time_module.time() > nonce_data["expires_at"]:
        raise HTTPException(status_code=400, detail="Nonce expired")
    if body.nonce != nonce_data["nonce"]:
        raise HTTPException(status_code=400, detail="Invalid nonce")

    message = f"Vigil\nAddress: {address}\nNonce: {nonce_data['nonce']}"
    message_hash = encode_defunct(text=message)
    recovered = Account.recover_message(message_hash, signature=body.signature)
    if recovered.lower() != address:
        raise HTTPException(status_code=401, detail="Signature does not match address")

    current_user.wallet_address = address
    db.commit()
    return {"ok": True, "wallet_address": address}


# ── 5. Admin (master password) ──


def _admin_passwords() -> list[str]:
    passwords = []
    if settings.admin_password:
        passwords.append(settings.admin_password)
    if settings.auth_password and settings.auth_password != "vigil":
        passwords.append(settings.auth_password)
    return passwords


@router.post("/admin-login", response_model=AuthResponse)
def admin_login(request: Request, body: dict, db: Session = Depends(get_db)):
    _guard_sign_in_budget(request, "/api/auth/admin-login")
    client = request.client.host if request.client else "unknown"
    if not check_auth_rate_limit(client):
        raise HTTPException(status_code=429, detail="Too many login attempts. Try again in 5 minutes.")
    provided = body.get("password", "")
    if not provided:
        record_auth_failure(client)
        raise HTTPException(status_code=401, detail="Invalid admin password")

    accepted = False
    for password in _admin_passwords():
        if hmac.compare_digest(provided.encode(), password.encode()):
            accepted = True
            break
    if not accepted:
        record_auth_failure(client)
        raise HTTPException(status_code=401, detail="Invalid admin password")

    reset_auth_rate_limit(client)

    user = db.query(User).filter(User.auth_method == "admin").order_by(User.id).first()
    if user is None:
        user = User(
            name="Administrator",
            email=None,
            auth_method="admin",
            email_verified=True,
        )
        db.add(user)
        db.commit()
        db.refresh(user)

    token = _make_jwt(user.id, user.wallet_address, role="admin")
    return AuthResponse(token=token, user=_user_to_dict(user))


# ── Config ──


@router.get("/config")
def auth_config():
    return {
        "google_oauth_client_id": settings.google_oauth_client_id,
        "free": {"enabled": settings.env.lower() != "production"},
        "google": {
            "client_id": settings.google_oauth_client_id,
            "enabled": bool(settings.google_oauth_client_id),
        },
        "github": {
            "client_id": settings.github_oauth_client_id,
            "enabled": bool(settings.github_oauth_client_id),
        },
        "wallet": {"enabled": True},
        "admin": {"enabled": bool(_admin_passwords())},
        "email_password": {"enabled": True},
        "methods_order": [m for m in AUTH_METHOD_ORDER if m != "free" or settings.env.lower() != "production"],
    }


# ── Session ──


@router.post("/logout")
def logout(token_data: dict = Depends(verify_token)):
    return {"ok": True}


@router.get("/verify")
def check_token(token_data: dict = Depends(verify_token)):
    return {
        "ok": True,
        "expires_at": token_data["expires_at"].isoformat(),
        "wallet": token_data.get("wallet"),
        "user_id": token_data["user_id"],
    }


@router.get("/me")
def get_me(current_user: User = Depends(get_current_user)):
    return _user_to_dict(current_user)
