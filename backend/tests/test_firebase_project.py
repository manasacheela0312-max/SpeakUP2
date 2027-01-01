from types import SimpleNamespace

import pytest

import app.api.dependencies as dependencies


def test_firebase_admin_verifies_against_configured_flutter_project(monkeypatch):
    captured = {}
    app = SimpleNamespace(project_id="speakup-f3160")
    credential = SimpleNamespace(project_id="speakup-f3160")

    def initialize_app(*, credential, options):
        captured["credential"] = credential
        captured["options"] = options
        return app

    def verify_id_token(token, *, check_revoked):
        captured["token"] = token
        captured["check_revoked"] = check_revoked
        return {"uid": "firebase-uid"}

    monkeypatch.setattr(
        dependencies,
        "get_settings",
        lambda: SimpleNamespace(firebase_project_id="speakup-f3160"),
    )
    monkeypatch.setattr(
        dependencies.firebase_admin,
        "get_app",
        lambda: (_ for _ in ()).throw(ValueError()),
    )
    monkeypatch.setattr(dependencies.firebase_admin, "initialize_app", initialize_app)
    monkeypatch.setattr(
        dependencies.firebase_admin.credentials,
        "ApplicationDefault",
        lambda: credential,
    )
    monkeypatch.setattr(dependencies.auth, "verify_id_token", verify_id_token)

    assert dependencies._verify_firebase_token("opaque-test-token") == {"uid": "firebase-uid"}
    assert captured == {
        "credential": credential,
        "options": {"projectId": "speakup-f3160"},
        "token": "opaque-test-token",
        "check_revoked": True,
    }


def test_firebase_admin_project_mismatch_is_reported_as_configuration_error(monkeypatch):
    monkeypatch.setattr(
        dependencies,
        "get_settings",
        lambda: SimpleNamespace(firebase_project_id="speakup-f3160"),
    )
    monkeypatch.setattr(
        dependencies.firebase_admin,
        "get_app",
        lambda: SimpleNamespace(project_id="other-firebase-project"),
    )
    with pytest.raises(RuntimeError, match="different project"):
        dependencies._verify_firebase_token("opaque-test-token")


def test_firebase_admin_rejects_credentials_from_another_project(monkeypatch):
    monkeypatch.setattr(
        dependencies,
        "get_settings",
        lambda: SimpleNamespace(firebase_project_id="speakup-f3160"),
    )
    monkeypatch.setattr(
        dependencies.firebase_admin,
        "get_app",
        lambda: (_ for _ in ()).throw(ValueError()),
    )
    monkeypatch.setattr(
        dependencies.firebase_admin.credentials,
        "ApplicationDefault",
        lambda: SimpleNamespace(project_id="unrelated-project"),
    )
    with pytest.raises(RuntimeError, match="different project"):
        dependencies._verify_firebase_token("opaque-test-token")
