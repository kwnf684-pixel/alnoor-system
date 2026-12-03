"""Server-side authentication foundation for the public deployment candidate.

This module is not connected to the legacy HTTP endpoints yet. No live database
or production credentials are included in the staging checkout.
"""
from __future__ import annotations

from dataclasses import dataclass
import hashlib
import hmac
import secrets
import sqlite3
import time

ITERATIONS = 600_000
SESSION_TTL = 12 * 60 * 60
IDLE_TTL = 30 * 60


def password_hash(password: str) -> str:
    if not isinstance(password, str) or not 12 <= len(password) <= 256:
        raise ValueError('Password must be 12–256 characters')
    salt = secrets.token_bytes(16)
    digest = hashlib.pbkdf2_hmac('sha256', password.encode('utf-8'), salt, ITERATIONS)
    return f'pbkdf2-sha256${ITERATIONS}${salt.hex()}${digest.hex()}'


def verify_password(password: str, encoded: str) -> bool:
    if not isinstance(password, str) or len(password) > 256:
        return False
    try:
        method, count, salt, digest = encoded.split('$')
        count = int(count)
        if method != 'pbkdf2-sha256' or not 600_000 <= count <= 2_000_000:
            return False
        salt = bytes.fromhex(salt)
        digest = bytes.fromhex(digest)
        if len(salt) != 16 or len(digest) != 32:
            return False
        computed = hashlib.pbkdf2_hmac('sha256', password.encode('utf-8'), salt, count)
        return hmac.compare_digest(computed, digest)
    except (AttributeError, TypeError, ValueError):
        return False


def _digest(token: str) -> str:
    return hashlib.sha256(token.encode('ascii')).hexdigest()


def ensure_tables(connection: sqlite3.Connection) -> None:
    connection.execute('''CREATE TABLE IF NOT EXISTS secure_sessions (
        token_hash TEXT PRIMARY KEY,
        principal_type TEXT NOT NULL CHECK(principal_type IN ('staff','citizen')),
        principal TEXT NOT NULL,
        csrf_hash TEXT NOT NULL,
        issued INTEGER NOT NULL,
        expires INTEGER NOT NULL,
        last_seen INTEGER NOT NULL
    )''')
    connection.execute('CREATE INDEX IF NOT EXISTS secure_session_principal ON secure_sessions(principal_type,principal)')


@dataclass(frozen=True)
class Session:
    principal_type: str
    principal: str
    token_hash: str


def issue_session(connection: sqlite3.Connection, kind: str, principal: str, *, now: int | None = None) -> tuple[str, str]:
    if kind not in ('staff', 'citizen') or not principal:
        raise ValueError('Invalid principal')
    now = int(time.time()) if now is None else now
    token, csrf = secrets.token_urlsafe(32), secrets.token_urlsafe(32)
    connection.execute('DELETE FROM secure_sessions WHERE expires<=? OR last_seen<=?', (now, now-IDLE_TTL))
    connection.execute('INSERT INTO secure_sessions VALUES(?,?,?,?,?,?,?)', (_digest(token),kind,principal,_digest(csrf),now,now+SESSION_TTL,now))
    return token, csrf


def validate_session(connection: sqlite3.Connection, token: str, kind: str, *, csrf: str | None = None, mutate: bool = False, now: int | None = None) -> Session | None:
    if not isinstance(token, str) or not 30 <= len(token) <= 128 or not token.isascii():
        return None
    now = int(time.time()) if now is None else now
    token_hash = _digest(token)
    row = connection.execute('SELECT principal_type,principal,csrf_hash,expires,last_seen FROM secure_sessions WHERE token_hash=?',(token_hash,)).fetchone()
    if not row or row[0] != kind or row[3] <= now or row[4] <= now-IDLE_TTL:
        return None
    if mutate and (not isinstance(csrf,str) or not 30 <= len(csrf) <= 128 or not csrf.isascii() or not hmac.compare_digest(row[2],_digest(csrf))):
        return None
    connection.execute('UPDATE secure_sessions SET last_seen=? WHERE token_hash=?',(now,token_hash))
    return Session(row[0],row[1],token_hash)


def revoke_session(connection: sqlite3.Connection, token: str) -> None:
    if isinstance(token,str) and token.isascii():
        connection.execute('DELETE FROM secure_sessions WHERE token_hash=?',(_digest(token),))


def revoke_principal(connection: sqlite3.Connection, kind: str, principal: str) -> None:
    connection.execute('DELETE FROM secure_sessions WHERE principal_type=? AND principal=?',(kind,principal))


def session_cookie(token: str, kind: str) -> str:
    if kind not in ('staff','citizen') or not 30 <= len(token) <= 128 or any(c not in 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_' for c in token):
        raise ValueError('Invalid session cookie')
    return f'__Host-alnoor-{kind}={token}; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age={SESSION_TTL}'
