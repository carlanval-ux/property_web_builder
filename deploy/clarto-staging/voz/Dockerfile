# Notas de voz del informe semanal → texto: faster-whisper «small» (int8, CPU), solo red interna, sin salida a internet.
# El modelo va dentro de la imagen (se descarga al construir, solo lectura). Medido en este VPS (4 vCPU Haswell, 3 hilos):
# nota de 60 s en ~20–30 s (peor caso 32,5 s); ~1 GB mientras transcribe y ~70 MB en reposo (el proceso del modelo se cierra).
# El audio no toca el disco: ffmpeg decodifica por tuberías (faster-whisper 1.2.1 falla al abrir ogg con PyAV ≥ 17).
FROM python:3.12.16-slim-bookworm

ENV PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PYTHONUNBUFFERED=1 \
    HF_HUB_OFFLINE=1 \
    HF_HUB_DISABLE_TELEMETRY=1

RUN apt-get update \
 && apt-get install -y --no-install-recommends ffmpeg \
 && rm -rf /var/lib/apt/lists/*

RUN pip install faster-whisper==1.2.1 ctranslate2==4.9.1 numpy==2.5.5

# La caché de descarga de Hugging Face se borra en el mismo paso: si no, el modelo queda dos veces en la imagen.
RUN HF_HUB_OFFLINE=0 HF_HOME=/tmp/hf python -c "from faster_whisper import WhisperModel; WhisperModel('small', device='cpu', compute_type='int8', download_root='/modelos')" \
 && rm -rf /tmp/hf /root/.cache

COPY servidor.py /app/servidor.py
RUN useradd --system --uid 10002 --no-create-home voz
USER voz
EXPOSE 8000

HEALTHCHECK --interval=30s --timeout=5s --retries=3 --start-period=10s \
  CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://localhost:8000/salud', timeout=3)"]

CMD ["python", "/app/servidor.py"]
