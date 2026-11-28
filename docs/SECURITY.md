# Security — AREF AI HUB

- **No plaintext passwords.** User passwords: PBKDF2-SHA256 (200k rounds).
- **Encrypted sessions:** Fernet (`SESSION_ENCRYPTION_KEY`), stored only in
  the `encrypted_sessions.ciphertext` column. Never in logs or Git.
- **No secrets in GitHub:** `.env`, `*.key`, `*.pem`, `sessions/`,
  `browser-profiles/` are in `.gitignore`. See `.env.example`.
- **Local storage:** Android uses `flutter_secure_storage` (OS keystore);
  Windows uses the OS credential store / DPAPI via the worker.
- **TLS** for all remote communication; device tokens are random 32-byte
  values, stored only as hashes.
- **Account isolation:** one browser profile per account; audit logs record
  actions without session contents.
- **CAPTCHA / MFA:** never bypassed. The user completes them in the workspace.
- **Session expiry:** `session_expires_at` is tracked; expired sessions
  trigger the re-authentication workflow.
