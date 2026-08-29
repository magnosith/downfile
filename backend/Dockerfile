FROM python:3.12-slim

# Install ffmpeg (required by yt-dlp for merging streams)
RUN apt-get update && apt-get install -y --no-install-recommends \
    ffmpeg \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY app.py .

RUN mkdir -p /app/downloads

EXPOSE 8080

CMD ["python", "app.py"]
