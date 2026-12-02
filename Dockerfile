# Backend image (also used by the worker)
FROM python:3.12-slim
WORKDIR /app
COPY backend/requirements.txt ./requirements.txt
RUN pip install --no-cache-dir -r requirements.txt
COPY backend/ ./backend/
COPY workers/ ./workers/
COPY adapters/ ./adapters/
ENV PYTHONPATH=/app
# HF Spaces runs the container as a non-root user: the SQLite DB file is
# created under /app at runtime, so the workdir must be writable by anyone.
RUN chmod -R a+rwX /app
# HF Spaces sets PORT=7860; Render/Fly default to 8000 when PORT is unset.
CMD ["sh", "-c", "uvicorn backend.app.main:app --host 0.0.0.0 --port ${PORT:-8000}"]
