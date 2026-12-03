"""App-level account + encrypted cloud backup (Item 2).

Separate from the legacy ``users`` / ``agent_accounts`` tables (which
belong to the old local-API demo and hash passwords with PBKDF2):
these tables serve the Flutter app's own sign-up / sign-in, so a
user can restore their data after a reinstall.

Security contract (never weaken it):

- Passwords are hashed with bcrypt (cost 12) and never stored,
  logged or returned in plaintext. bcrypt rejects passwords over
  72 bytes — the API rejects those with 400 instead of silently
  truncating them.
- Session tokens are random (``secrets.token_urlsafe(48)``) with a
  30-day expiry; only the SHA-256 hash of a token is stored.
- The backup blob is opaque to this server: the Flutter client
  encrypts it with AES-256-GCM and a key derived from the user's
  password (PBKDF2-HMAC-SHA256, 210,000 iterations) BEFORE upload.
  This server stores only the base64 blob + metadata (owner, size,
  updated_at, version) and can never read the contents. It never
  receives the user's password for backup purposes (sign-in is a
  separate call) and never stores a backup password or derived key.
- One backup per account (upsert); blobs over 10 MiB are rejected
  with 413. PythonAnywhere free tier has a 512 MB disk cap.
"""
