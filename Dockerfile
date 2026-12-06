FROM python:3.12-slim
ENV PYTHONUNBUFFERED=1 PIP_NO_CACHE_DIR=1
RUN useradd -m -u 1000 user
USER user
ENV PATH="/home/user/.local/bin:$PATH"
WORKDIR /home/user/app
COPY --chown=user requirements.txt .
RUN pip install --user -r requirements.txt
COPY --chown=user . .
RUN mkdir -p data/uploads
# locked-down by default: visitors cannot save, list, verify or delete anything. Set ADMIN_KEY as a secret to unlock for yourself.
ENV PUBLIC_MODE=1 PORT=8000
EXPOSE 8000
CMD ["sh", "-c", "uvicorn app.main:app --host 0.0.0.0 --port ${PORT}"]