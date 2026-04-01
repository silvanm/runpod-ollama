FROM nvidia/cuda:12.8.1-runtime-ubuntu24.04

ENV DEBIAN_FRONTEND=noninteractive
ENV SHELL=/bin/bash

# Core packages
RUN apt-get update && apt-get install -y --no-install-recommends \
    curl wget git zstd python3 python3-pip python3-venv \
    nodejs npm \
    openssh-server sudo nano htop tmux \
    libgl1 libglib2.0-0 libsm6 libxrender1 libxext6 \
    && rm -rf /var/lib/apt/lists/*

# Install newer Node.js (SillyTavern needs 18+)
RUN curl -fsSL https://deb.nodesource.com/setup_20.x | bash - \
    && apt-get install -y nodejs \
    && rm -rf /var/lib/apt/lists/*

# Install Ollama
RUN curl -fsSL https://ollama.com/install.sh | sh

# Install ComfyUI dependencies into a system venv
RUN python3 -m venv /opt/comfyui-venv
RUN /opt/comfyui-venv/bin/pip install --no-cache-dir \
    torch torchvision torchaudio --index-url https://download.pytorch.org/whl/cu128
RUN /opt/comfyui-venv/bin/pip install --no-cache-dir \
    comfyui-frontend-package aiohttp einops transformers safetensors accelerate \
    pyyaml Pillow scipy tqdm psutil kornia spandrel soundfile

# Clone SillyTavern (will be moved to /workspace on first boot)
RUN git clone https://github.com/SillyTavern/SillyTavern.git /opt/SillyTavern \
    && cd /opt/SillyTavern && npm install

# Clone ComfyUI (will be used if /workspace doesn't have it yet)
RUN git clone https://github.com/comfyanonymous/ComfyUI.git /opt/ComfyUI \
    && /opt/comfyui-venv/bin/pip install --no-cache-dir -r /opt/ComfyUI/requirements.txt

# Environment
ENV OLLAMA_HOST=0.0.0.0:11434
ENV OLLAMA_MODELS=/workspace/ollama/models
ENV HOME=/workspace/home
ENV PATH="/opt/comfyui-venv/bin:${PATH}"

# Exposed ports: Ollama, ComfyUI, SillyTavern
EXPOSE 11434 8188 8000

COPY start.sh /start.sh
RUN chmod +x /start.sh

CMD ["/start.sh"]
