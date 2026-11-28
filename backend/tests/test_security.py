from app.security import decrypt_session, encrypt_session, hash_password, verify_password


def test_password_roundtrip():
    h = hash_password("correct horse battery staple")
    assert verify_password("correct horse battery staple", h)
    assert not verify_password("wrong", h)
    assert "correct horse" not in h  # no plaintext


def test_session_encrypt_roundtrip():
    token = encrypt_session(b'{"cookies": "secret"}')
    assert decrypt_session(token) == b'{"cookies": "secret"}'
    assert b"secret" not in token
