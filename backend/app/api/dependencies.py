import asyncio
import logging
import re
import threading
from typing import Annotated, Any

import firebase_admin
from fastapi import Depends, HTTPException, Request
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from firebase_admin import auth
from firebase_admin.exceptions import FirebaseError

from app.config import get_settings

logger = logging.getLogger(__name__)
bearer_scheme = HTTPBearer(auto_error=False)
_firebase_app_lock = threading.Lock()


def _verify_firebase_token(token: str) -> dict[str, Any]:
    settings = get_settings()
    try:
        app = firebase_admin.get_app()
    except ValueError:
        with _firebase_app_lock:
            try:
                app = firebase_admin.get_app()
            except ValueError:
                credential = firebase_admin.credentials.ApplicationDefault()
                credential_project_id = credential.project_id
                if (
                    credential_project_id
                    and credential_project_id != settings.firebase_project_id
                ):
                    logger.error(
                        "Firebase Admin credential project mismatch. configured=%s credential=%s",
                        settings.firebase_project_id,
                        credential_project_id,
                    )
                    raise RuntimeError(
                        "Firebase Admin credentials belong to a different project"
                    )
                app = firebase_admin.initialize_app(
                    credential=credential,
                    options={"projectId": settings.firebase_project_id},
                )
                logger.info(
                    "Firebase Admin initialized for project %s",
                    settings.firebase_project_id,
                )
    if app.project_id and app.project_id != settings.firebase_project_id:
        logger.error(
            "Firebase Admin project mismatch. configured=%s initialized=%s",
            settings.firebase_project_id,
            app.project_id,
        )
        raise RuntimeError("Firebase Admin is initialized for a different project")
    return auth.verify_id_token(token, check_revoked=True)


async def get_current_user(
    request: Request,
    credentials: Annotated[HTTPAuthorizationCredentials | None, Depends(bearer_scheme)],
) -> dict[str, Any]:
    if credentials is None:
        settings = get_settings()
        if (
            request.headers.get("authorization") is None
            and settings.app_env.lower() == "development"
            and settings.dev_bypass_auth
        ):
            profile = request.headers.get("x-development-profile")
            if profile is not None:
                if not re.fullmatch(r"[a-zA-Z0-9_-]{22}==", profile):
                    raise HTTPException(400, "Invalid development profile")
                return {"uid": f"dev-profile:{profile}"}
            return {"uid": "dev-local-user"}
        raise HTTPException(status_code=401, detail="Authentication is required")

    try:
        claims = await asyncio.to_thread(
            _verify_firebase_token,
            credentials.credentials,
        )
    except (
        auth.InvalidIdTokenError,
        auth.ExpiredIdTokenError,
        auth.RevokedIdTokenError,
        auth.UserNotFoundError,
        auth.UserDisabledError,
        ValueError,
    ) as exc:
        logger.warning("Firebase token rejected (%s)", type(exc).__name__)
        raise HTTPException(status_code=401, detail="Invalid Firebase ID token") from exc
    except FirebaseError as exc:
        logger.error("Firebase token verification failed (%s)", type(exc).__name__)
        raise HTTPException(
            status_code=503,
            detail="Authentication service is unavailable",
        ) from exc
    except Exception as exc:
        logger.error("Firebase token verification failed (%s)", type(exc).__name__)
        raise HTTPException(
            status_code=503,
            detail="Authentication service is unavailable",
        ) from exc

    uid = claims.get("uid")
    if not isinstance(uid, str) or not uid:
        raise HTTPException(status_code=401, detail="Firebase token has no user ID")
    return claims
