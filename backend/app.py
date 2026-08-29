import os
import uuid
import threading
import yt_dlp
from flask import Flask, jsonify, request, send_file
from flask_cors import CORS

app = Flask(__name__)
CORS(app)

DOWNLOAD_DIR = os.path.join(os.path.dirname(__file__), "downloads")
os.makedirs(DOWNLOAD_DIR, exist_ok=True)

# In-memory job store: { job_id: { status, progress, filename, error, formats } }
jobs = {}
jobs_lock = threading.Lock()


def get_ydl_opts_info(url):
    return {
        "quiet": True,
        "no_warnings": True,
        "skip_download": True,
    }


def get_ydl_opts_download(job_id, format_id, out_path):
    def progress_hook(d):
        if d["status"] == "downloading":
            total = d.get("total_bytes") or d.get("total_bytes_estimate") or 0
            downloaded = d.get("downloaded_bytes", 0)
            pct = round((downloaded / total) * 100, 1) if total > 0 else 0
            with jobs_lock:
                jobs[job_id]["progress"] = pct
                jobs[job_id]["status"] = "downloading"
        elif d["status"] == "finished":
            with jobs_lock:
                jobs[job_id]["progress"] = 100
                jobs[job_id]["status"] = "processing"

    return {
        "format": format_id,
        "outtmpl": out_path,
        "quiet": True,
        "no_warnings": True,
        "merge_output_format": "mp4",
        "progress_hooks": [progress_hook],
        "postprocessors": [{
            "key": "FFmpegVideoConvertor",
            "preferedformat": "mp4",
        }],
    }


def fetch_formats(url):
    with yt_dlp.YoutubeDL(get_ydl_opts_info(url)) as ydl:
        info = ydl.extract_info(url, download=False)

    formats = []
    seen = set()

    for f in info.get("formats", []):
        height = f.get("height")
        vcodec = f.get("vcodec", "none")
        acodec = f.get("acodec", "none")

        if not height or vcodec == "none":
            continue

        label = f"{height}p"
        if label in seen:
            continue
        seen.add(label)

        # Prefer format that has both video+audio, else use bestaudio merged
        fmt_id = f["format_id"]
        if acodec == "none":
            fmt_id = f"{fmt_id}+bestaudio[ext=m4a]/bestaudio"

        formats.append({
            "label": label,
            "format_id": fmt_id,
            "height": height,
            "ext": "mp4",
            "filesize": f.get("filesize") or f.get("filesize_approx"),
        })

    # Sort descending by height
    formats.sort(key=lambda x: x["height"], reverse=True)

    # Remove duplicates keeping best
    unique = []
    seen_heights = set()
    for f in formats:
        if f["height"] not in seen_heights:
            unique.append(f)
            seen_heights.add(f["height"])

    return unique, info.get("title", "video"), info.get("thumbnail")


def download_worker(job_id, url, format_id, filename_base):
    out_template = os.path.join(DOWNLOAD_DIR, f"{filename_base}.%(ext)s")
    try:
        opts = get_ydl_opts_download(job_id, format_id, out_template)
        with yt_dlp.YoutubeDL(opts) as ydl:
            ydl.download([url])

        # Find downloaded file
        found = None
        for f in os.listdir(DOWNLOAD_DIR):
            if f.startswith(filename_base):
                found = f
                break

        with jobs_lock:
            if found:
                jobs[job_id]["status"] = "done"
                jobs[job_id]["filename"] = found
            else:
                jobs[job_id]["status"] = "error"
                jobs[job_id]["error"] = "File not found after download"
    except Exception as e:
        with jobs_lock:
            jobs[job_id]["status"] = "error"
            jobs[job_id]["error"] = str(e)


# ── Routes ──────────────────────────────────────────────────────────────────

@app.route("/info", methods=["POST"])
def info():
    data = request.get_json(force=True)
    url = (data or {}).get("url", "").strip()
    if not url:
        return jsonify({"error": "Missing url"}), 400

    try:
        formats, title, thumbnail = fetch_formats(url)
        return jsonify({"title": title, "thumbnail": thumbnail, "formats": formats})
    except Exception as e:
        return jsonify({"error": str(e)}), 500


@app.route("/download", methods=["POST"])
def download():
    data = request.get_json(force=True)
    url = (data or {}).get("url", "").strip()
    format_id = (data or {}).get("format_id", "bestvideo+bestaudio/best")

    if not url:
        return jsonify({"error": "Missing url"}), 400

    job_id = str(uuid.uuid4())
    filename_base = job_id

    with jobs_lock:
        jobs[job_id] = {
            "status": "queued",
            "progress": 0,
            "filename": None,
            "error": None,
        }

    t = threading.Thread(
        target=download_worker,
        args=(job_id, url, format_id, filename_base),
        daemon=True,
    )
    t.start()

    return jsonify({"job_id": job_id})


@app.route("/status/<job_id>", methods=["GET"])
def status(job_id):
    with jobs_lock:
        job = jobs.get(job_id)
    if not job:
        return jsonify({"error": "Job not found"}), 404
    return jsonify(job)


@app.route("/file/<job_id>", methods=["GET"])
def file(job_id):
    with jobs_lock:
        job = jobs.get(job_id)

    if not job or job["status"] != "done":
        return jsonify({"error": "File not ready"}), 404

    filepath = os.path.join(DOWNLOAD_DIR, job["filename"])
    if not os.path.exists(filepath):
        return jsonify({"error": "File missing on disk"}), 404

    return send_file(filepath, mimetype="video/mp4", as_attachment=True,
                     download_name=job["filename"])


@app.route("/health", methods=["GET"])
def health():
    return jsonify({"ok": True})


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080, debug=False)
