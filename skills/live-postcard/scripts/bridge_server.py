#!/usr/bin/env python3
"""
Live Postcard macOS PhotoKit Bridge & CLI Importer.

Usage:
  1. Start local CORS PhotoKit bridge for https://live-postcard-one.vercel.app or local web studio:
       python3 bridge_server.py 127.0.0.1 5173
  2. Directly import an existing paired Live Photo (.jpg + .mov) into macOS Photos.app:
       python3 bridge_server.py --import-pair /path/to/IMG.jpg /path/to/IMG.mov
"""
import datetime
import functools
import http.server
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import traceback

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
SKILL_DIR = os.path.dirname(SCRIPT_DIR)
ENCODER_BIN = os.path.join(SKILL_DIR, "bin", "frames_to_live")
IMPORTER_APP = os.path.join(SKILL_DIR, "bin", "LivePhotoImporter.app")
EXPORTS_ROOT = os.path.join(SKILL_DIR, "exports")


def import_pair_to_photos(jpg_path: str, mov_path: str, work_dir: str) -> dict:
    if not os.path.isdir(IMPORTER_APP):
        raise RuntimeError(
            f"缺少 PhotoKit 导入助手：{IMPORTER_APP}，请先运行 bash scripts/build_mac_tools.sh"
        )

    os.makedirs(work_dir, exist_ok=True)
    result_path = os.path.join(work_dir, "import_result.json")
    if os.path.exists(result_path):
        os.remove(result_path)

    proc = subprocess.run(
        [
            "/usr/bin/open",
            "-W",
            "-n",
            "-a",
            IMPORTER_APP,
            "--args",
            os.path.abspath(jpg_path),
            os.path.abspath(mov_path),
            result_path,
        ],
        capture_output=True,
        text=True,
        timeout=95,
    )
    if proc.returncode != 0:
        err = (proc.stderr or proc.stdout or "LaunchServices 启动导入助手失败").strip()
        raise RuntimeError(f"导入 Mac 照片失败：{err}")

    if not os.path.exists(result_path):
        raise RuntimeError("PhotoKit 导入助手未返回结果文件")

    with open(result_path, "r", encoding="utf-8") as f:
        info = json.load(f)

    if not info.get("ok"):
        raise RuntimeError(info.get("error") or "PhotoKit 写入相册失败")

    return {
        "ok": True,
        "importedCount": info.get("importedCount", 1),
        "photoAssetId": info.get("photoAssetId", ""),
        "importedFilename": info.get("importedFilename", os.path.basename(jpg_path)),
        "method": info.get("method", "PhotoKit"),
    }


def unpack_frames(payload: bytes, frames_dir: str) -> int:
    os.makedirs(frames_dir, exist_ok=True)
    offset = 0
    total = len(payload)
    idx = 0
    while offset < total:
        if offset + 4 > total:
            raise ValueError("帧数据包头部不完整")
        (length,) = struct.unpack(">I", payload[offset : offset + 4])
        offset += 4
        if length <= 0 or offset + length > total:
            raise ValueError(f"第 {idx} 帧数据长度异常 ({length})")
        frame_bytes = payload[offset : offset + length]
        offset += length
        with open(os.path.join(frames_dir, f"frame_{idx:04d}.jpg"), "wb") as f:
            f.write(frame_bytes)
        idx += 1
    return idx


class BridgeHandler(http.server.SimpleHTTPRequestHandler):
    def _send_cors_headers(self):
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header(
            "Access-Control-Allow-Headers",
            "Content-Type, X-FPS, X-Cover-Frame, X-Import-Photos",
        )
        self.send_header("Access-Control-Allow-Private-Network", "true")

    def end_headers(self):
        self._send_cors_headers()
        super().end_headers()

    def do_OPTIONS(self):
        self.send_response(204)
        self.end_headers()

    def _send_json(self, status: int, data: dict):
        body = json.dumps(data, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path.split("?", 1)[0] == "/api/health":
            self._send_json(200, {"ok": True, "mode": "live-export-v2-photokit"})
            return
        super().do_GET()

    def do_POST(self):
        if self.path.split("?", 1)[0] != "/api/export-live":
            self._send_json(404, {"ok": False, "error": "Not found"})
            return

        frames_dir = None
        try:
            content_length = int(self.headers.get("Content-Length", "0"))
            if content_length <= 0:
                self._send_json(400, {"ok": False, "error": "未收到任何帧数据"})
                return

            fps = int(self.headers.get("X-FPS", "30"))
            do_import = self.headers.get("X-Import-Photos", "1") != "0"
            cover_frame = self.headers.get("X-Cover-Frame", "0").strip() or "0"
            payload = self.rfile.read(content_length)

            stamp = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")
            base_name = f"IMG_POSTCARD_{stamp}"
            export_dir = os.path.join(EXPORTS_ROOT, base_name)
            frames_dir = os.path.join(export_dir, "frames")

            frame_count = unpack_frames(payload, frames_dir)
            if frame_count < 2:
                raise ValueError(f"帧数不足（仅收到 {frame_count} 帧）")

            if not os.path.exists(ENCODER_BIN):
                raise RuntimeError(
                    f"缺少编码器：{ENCODER_BIN}，请先运行 bash scripts/build_mac_tools.sh"
                )

            enc = subprocess.run(
                [ENCODER_BIN, frames_dir, export_dir, base_name, str(fps), cover_frame],
                capture_output=True,
                text=True,
                timeout=120,
            )
            if enc.returncode != 0:
                err = (enc.stderr or enc.stdout or "编码失败").strip()
                raise RuntimeError(f"Live Photo 合成失败：{err}")

            result = json.loads(enc.stdout.strip().splitlines()[-1])
            shutil.rmtree(frames_dir, ignore_errors=True)
            frames_dir = None

            if do_import:
                result.update(import_pair_to_photos(result["jpgPath"], result["movPath"], export_dir))

            self._send_json(200, result)
        except Exception as exc:
            traceback.print_exc()
            if frames_dir and os.path.isdir(frames_dir):
                shutil.rmtree(frames_dir, ignore_errors=True)
            self._send_json(500, {"ok": False, "error": str(exc)})


def main():
    if len(sys.argv) >= 4 and sys.argv[1] == "--import-pair":
        with tempfile.TemporaryDirectory() as tmp:
            res = import_pair_to_photos(sys.argv[2], sys.argv[3], tmp)
            print(json.dumps(res, ensure_ascii=False))
        return

    host = sys.argv[1] if len(sys.argv) > 1 else "127.0.0.1"
    port = int(sys.argv[2]) if len(sys.argv) > 2 else 5173
    handler = functools.partial(BridgeHandler, directory=SKILL_DIR)
    server = http.server.ThreadingHTTPServer((host, port), handler)
    print(f"Live Postcard PhotoKit Bridge running at http://{host}:{port}/", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
