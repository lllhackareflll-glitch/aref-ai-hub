# Frontend — Mission Control (static)

Open `index.html` in a browser (or serve with `python3 -m http.server`).

- Full Persian RTL menu (10 items) + built-in guide.
- Dark Mission Control style: black / dark navy, glassmorphism, gold accents.
- The workspace area loads the **real provider website** in an iframe.
  If the provider blocks framing, use the system-browser fallback link.
- Accounts added here are metadata only (name + provider), stored in
  `localStorage` on this device. No passwords, no sessions, no fake history.
