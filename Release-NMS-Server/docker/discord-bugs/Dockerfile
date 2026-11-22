# Read-only copy of the Discord bug report channel; see bugs.py.
FROM python:3.12-slim
RUN pip install --no-cache-dir discord.py==2.4.0
COPY bugs.py /app/bugs.py
CMD ["python", "-u", "/app/bugs.py"]
