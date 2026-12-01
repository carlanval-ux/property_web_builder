"""Notas de voz del informe semanal → texto (faster-whisper small int8, CPU). Solo red interna, sin dependencias web.

POST /transcribir?idioma=es&max=90&vocabulario=…   cuerpo = el audio tal cual (ogg/opus de WhatsApp, máx. 5 MB)
     cabecera X-Voz-Clave = VOZ_CLAVE
     200 {"texto": "...", "segundos": 41.2}   413 {"error": "larga", "segundos": 120.3}   400/401/500 {"error": ...}
GET  /salud → 200

El audio nunca toca el disco: entra por la petición, ffmpeg lo decodifica por tuberías y se descarta al responder.
Atiende de una en una (HTTPServer sin hilos): dos notas a la vez esperan turno en vez de repartirse la CPU.
El modelo vive en un proceso hijo que se crea con la primera nota (~2 s) y se cierra tras VOZ_REPOSO segundos sin uso:
así el sistema recupera toda su memoria (soltarlo dentro del mismo proceso dejaba ~700 MB ocupados).
"""
import hmac, json, multiprocessing, os, subprocess, threading, time
from concurrent.futures import ProcessPoolExecutor
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs, urlparse

import numpy as np

CLAVE = os.environ.get("VOZ_CLAVE", "")
HILOS = int(os.environ.get("VOZ_HILOS", "3"))
REPOSO = int(os.environ.get("VOZ_REPOSO", "300"))
MAX_BYTES = 5 * 1024 * 1024
IDIOMAS = {"es", "en", "tr"}

_hijo, _ultimo, _cerrojo = None, 0.0, threading.Lock()
_modelo = None   # solo en el proceso hijo


def _transcribir_en_hijo(muestras, idioma: str, vocabulario: str | None) -> str:
    global _modelo
    if _modelo is None:
        from faster_whisper import WhisperModel
        _modelo = WhisperModel("small", device="cpu", compute_type="int8", cpu_threads=HILOS, download_root="/modelos")
    trozos, _ = _modelo.transcribe(muestras, language=idioma, beam_size=5, initial_prompt=vocabulario or None)
    return " ".join(t.text.strip() for t in trozos).strip()


def soltar_en_reposo():
    global _hijo
    while True:
        time.sleep(15)
        with _cerrojo:
            if _hijo is not None and time.time() - _ultimo > REPOSO:
                _hijo.shutdown(wait=True)
                _hijo = None


def transcribir(audio: bytes, idioma: str, maximo: float, vocabulario: str | None) -> tuple[int, dict]:
    pcm = subprocess.run(["ffmpeg", "-loglevel", "error", "-i", "pipe:0", "-ac", "1", "-ar", "16000", "-f", "f32le", "pipe:1"],
                         input=audio, capture_output=True, timeout=30)
    if pcm.returncode != 0 or not pcm.stdout:
        return 400, {"error": "audio"}
    muestras = np.frombuffer(pcm.stdout, np.float32)
    segundos = round(len(muestras) / 16000, 1)
    if segundos > maximo:
        return 413, {"error": "larga", "segundos": segundos}
    global _hijo, _ultimo
    with _cerrojo:
        if _hijo is None:
            _hijo = ProcessPoolExecutor(max_workers=1, mp_context=multiprocessing.get_context("spawn"))
        try:
            texto = _hijo.submit(_transcribir_en_hijo, muestras, idioma, vocabulario).result()
        except Exception:
            _hijo.shutdown(wait=False, cancel_futures=True)   # un hijo caído (p. ej. sin memoria) no bloquea las siguientes
            _hijo = None
            raise
        _ultimo = time.time()
    return 200, {"texto": texto, "segundos": segundos}


class Peticion(BaseHTTPRequestHandler):
    def responder(self, codigo: int, cuerpo: dict) -> None:
        datos = json.dumps(cuerpo, ensure_ascii=False).encode()
        self.send_response(codigo)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(datos)))
        self.end_headers()
        self.wfile.write(datos)

    def do_GET(self) -> None:
        self.responder(200, {"ok": True}) if self.path == "/salud" else self.responder(404, {"error": "ruta"})

    def do_POST(self) -> None:
        url = urlparse(self.path)
        if url.path != "/transcribir":
            return self.responder(404, {"error": "ruta"})
        if not CLAVE or not hmac.compare_digest(self.headers.get("X-Voz-Clave", ""), CLAVE):
            return self.responder(401, {"error": "clave"})
        largo = int(self.headers.get("Content-Length") or 0)
        if largo <= 0 or largo > MAX_BYTES:
            return self.responder(400, {"error": "tamano"})
        q = {k: v[0] for k, v in parse_qs(url.query).items()}
        idioma = q.get("idioma", "es")
        if idioma not in IDIOMAS:
            return self.responder(400, {"error": "idioma"})
        try:
            maximo = min(float(q.get("max", "90")), 300.0)
            self.responder(*transcribir(self.rfile.read(largo), idioma, maximo, q.get("vocabulario", "")[:600]))
        except Exception as e:  # noqa: BLE001 — la causa al registro, nunca el audio ni el texto
            self.log_error("fallo: %s", type(e).__name__)
            self.responder(500, {"error": "fallo"})

    def log_message(self, formato: str, *args) -> None:  # sin URLs (el vocabulario va en la consulta)
        print(f"{self.command} {urlparse(self.path).path} {args[1] if len(args) > 1 else ''}", flush=True)


if __name__ == "__main__":
    threading.Thread(target=soltar_en_reposo, daemon=True).start()
    HTTPServer(("0.0.0.0", 8000), Peticion).serve_forever()
