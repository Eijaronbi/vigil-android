FROM python:3.12-slim
WORKDIR /app
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
RUN apt-get update && apt-get install -y --no-install-recommends libsndfile1 libgomp1 \
    && rm -rf /var/lib/apt/lists/* && useradd -m -u 10001 vigil \
    && install -d -o vigil -g vigil /data
COPY backend/requirements.* backend/
RUN pip install --no-cache-dir -r backend/requirements.txt && pip check
COPY backend/ backend/
COPY alembic.ini ./
COPY production/schema.sql production/
USER vigil
EXPOSE 8080
HEALTHCHECK --interval=10s --timeout=5s --start-period=30s --retries=4 CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8080/readyz', timeout=4)"]
CMD ["uvicorn", "backend.main:app", "--host", "0.0.0.0", "--port", "8080"]
