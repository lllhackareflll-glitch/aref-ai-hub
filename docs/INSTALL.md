# نصب AREF AI HUB (فارسی)

## بک‌اند (Docker — پیشنهادی)

```bash
cp .env.example .env
# SESSION_ENCRYPTION_KEY را با دستور زیر تولید و در .env بگذارید:
python3 -c "from cryptography.fernet import Fernet; print(Fernet.generate_key().decode())"
docker compose up --build
```

## بک‌اند (بدون داکر)

```bash
cd backend
pip install -r requirements.txt
uvicorn app.main:app --reload
```

## اندروید

```bash
cd android
flutter pub get
flutter build apk --release
```

## ویندوز

```powershell
flutter config --enable-windows-desktop
flutter build windows --release
.\windows\build-windows.ps1
```

## فرانت‌اند استاتیک (نمایش منو و راهنما)

```bash
cd frontend && python3 -m http.server 8080
```
