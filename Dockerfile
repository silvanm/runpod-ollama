# CUDA 13 build: Blackwell GPUs (compute capability 12.0) run badly on cu12x.
# Needs a host driver that supports CUDA 13.0 — set the Pod's CUDA filter to >= 13.0.
FROM pytorch/pytorch:2.14.1-cuda13.0-cudnn9-runtime

# This base image uses Ubuntu's system Python 3.12 (no conda), which is
# PEP 668 "externally managed" — allow pip to install into it.
ENV PIP_BREAK_SYSTEM_PACKAGES=1

ENV DEBIAN_FRONTEND=noninteractive
ENV SHELL=/bin/bash

# Fix GPG signature issues in cross-platform builds
# build-essential: Triton (pulled in by ComfyUI's comfy-kitchen) JIT-compiles a
# C helper at import time; the -runtime base image ships no C compiler.
RUN rm -rf /var/lib/apt/lists/* \
    && apt-get clean \
    && apt-get update && apt-get install -y --no-install-recommends \
    curl wget git zstd \
    openssh-server sudo nano htop tmux \
    libgl1 libglib2.0-0 libsm6 libxrender1 libxext6 \
    build-essential python3-dev python-is-python3 \
    && rm -rf /var/lib/apt/lists/*

# Install Node.js 20 (SillyTavern needs 18+)
RUN curl -fsSL https://deb.nodesource.com/setup_20.x | bash - \
    && apt-get install -y nodejs \
    && rm -rf /var/lib/apt/lists/*

# Install Ollama
RUN curl -fsSL https://ollama.com/install.sh | sh

# torchvision/torchaudio matching the base image's torch, from the cu130 index
RUN pip freeze | grep -E '^torch==' > /tmp/torch-pin.txt \
    && pip install --no-cache-dir -c /tmp/torch-pin.txt \
       --index-url https://download.pytorch.org/whl/cu130 torchvision torchaudio

# Pin the torch stack so no later pip install (ComfyUI, Open WebUI, boot-time
# installs) can silently swap it for a different CUDA build from PyPI.
RUN pip freeze | grep -E '^(torch|torchvision|torchaudio)==' > /etc/pip-constraints.txt \
    && cat /etc/pip-constraints.txt
ENV PIP_CONSTRAINT=/etc/pip-constraints.txt

# Install ComfyUI Python deps
RUN pip install --no-cache-dir \
    comfyui-frontend-package aiohttp einops transformers safetensors accelerate \
    pyyaml Pillow scipy tqdm psutil kornia spandrel soundfile

# Install Open WebUI
RUN pip install --no-cache-dir open-webui

# Install FileBrowser (web-based file manager)
RUN curl -fsSL https://raw.githubusercontent.com/filebrowser/get/master/get.sh | bash

# Clone SillyTavern (will be copied to /workspace on first boot)
RUN git clone https://github.com/SillyTavern/SillyTavern.git /opt/SillyTavern \
    && cd /opt/SillyTavern && npm install

# Clone ComfyUI (will be copied to /workspace on first boot)
# The ADD busts the build cache whenever ComfyUI master moves — otherwise the
# GHA layer cache keeps serving a stale clone forever.
ADD https://api.github.com/repos/Comfy-Org/ComfyUI/git/refs/heads/master /tmp/comfyui-version.json
RUN git clone https://github.com/Comfy-Org/ComfyUI.git /opt/ComfyUI \
    && pip install --no-cache-dir -r /opt/ComfyUI/requirements.txt

# Fail the build if torch ended up on a non-CUDA-13 build
RUN python -c "import torch; v=torch.version.cuda; print('torch', torch.__version__, 'cuda', v); assert v and v.startswith('13'), v"

# Environment
ENV OLLAMA_HOST=0.0.0.0:11434
ENV OLLAMA_MODELS=/workspace/ollama/models
ENV HOME=/workspace/home

# Exposed ports: Ollama, ComfyUI, SillyTavern, Open WebUI, FileBrowser
EXPOSE 11434 8188 8000 3000 8080

COPY start.sh /start.sh
RUN chmod +x /start.sh

CMD ["/start.sh"]
