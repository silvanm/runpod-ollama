#!/bin/bash
set -e

echo "=== RunPod Multi-Service Startup ==="

# --- Setup home directory on network volume ---
mkdir -p /workspace/home
export HOME=/workspace/home

# Point root's home to persistent volume so SSH sessions use it too
sed -i 's|root:/root|root:/workspace/home|' /etc/passwd

# Ensure persistent PATH is available in interactive sessions
grep -q 'npm-global' /workspace/home/.bashrc 2>/dev/null || \
    echo 'export PATH="/workspace/.npm-global/bin:$PATH"' >> /workspace/home/.bashrc

# --- Setup ComfyUI ---
COMFYUI_DIR="/workspace/runpod-slim/ComfyUI"
if [ ! -d "$COMFYUI_DIR" ]; then
    echo "[ComfyUI] First run — copying ComfyUI to workspace..."
    mkdir -p /workspace/runpod-slim
    cp -r /opt/ComfyUI "$COMFYUI_DIR"
fi

# Sync the workspace ComfyUI to the exact commit baked into the image (non-fatal).
# The pip deps live in the image and match that commit, so no pip install at
# boot. Fetches from the local /opt/ComfyUI clone — no network needed.
# To update ComfyUI: rebuild the image. Set COMFYUI_SYNC=false to opt out.
if [ "${COMFYUI_SYNC:-true}" = "true" ]; then
    IMAGE_SHA=$(git -C /opt/ComfyUI rev-parse HEAD)
    cd "$COMFYUI_DIR"
    git remote set-url origin https://github.com/Comfy-Org/ComfyUI.git 2>/dev/null || true
    if [ "$(git rev-parse HEAD 2>/dev/null)" != "$IMAGE_SHA" ]; then
        echo "[ComfyUI] Syncing workspace to image version ${IMAGE_SHA:0:7}..."
        if ! git diff --quiet HEAD 2>/dev/null; then
            git stash push -m "auto-stash before sync to ${IMAGE_SHA:0:7} ($(date -Iseconds))" \
                && echo "[ComfyUI] Local changes stashed — see 'git stash list'"
        fi
        git fetch --quiet /opt/ComfyUI HEAD \
            && git checkout --quiet --detach "$IMAGE_SHA" \
            && echo "[ComfyUI] Now at ${IMAGE_SHA:0:7}" \
            || echo "[ComfyUI] Sync failed — keeping current version (deps may not match)"
    fi
fi

# --- Setup SillyTavern ---
SILLYTAVERN_DIR="/workspace/SillyTavern"
if [ ! -d "$SILLYTAVERN_DIR" ]; then
    echo "[SillyTavern] First run — copying SillyTavern to workspace..."
    cp -r /opt/SillyTavern "$SILLYTAVERN_DIR"
fi

# Update SillyTavern on boot (non-fatal)
echo "[SillyTavern] Checking for updates..."
cd "$SILLYTAVERN_DIR" && git pull --ff-only 2>/dev/null || true
npm install --production 2>/dev/null || true

# --- Install Claude Code on persistent volume ---
NPM_GLOBAL="/workspace/.npm-global"
if [ ! -x "$NPM_GLOBAL/bin/claude" ]; then
    echo "[Claude Code] Installing..."
    npm install -g @anthropic-ai/claude-code --prefix "$NPM_GLOBAL"
fi
export PATH="$NPM_GLOBAL/bin:$PATH"

# --- Setup Ollama models directory ---
mkdir -p /workspace/ollama/models

# --- Start Ollama ---
echo "[Ollama] Starting on port 11434..."
ollama serve &
OLLAMA_PID=$!

# Wait for Ollama to be ready
for i in $(seq 1 30); do
    if curl -s http://localhost:11434/api/tags >/dev/null 2>&1; then
        echo "[Ollama] Ready."
        break
    fi
    sleep 1
done

# --- Start ComfyUI ---
echo "[ComfyUI] Starting on port 8188..."
cd "$COMFYUI_DIR"
python main.py \
    --listen 0.0.0.0 \
    --port 8188 \
    --highvram \
    &
COMFYUI_PID=$!

# --- Start SillyTavern ---
echo "[SillyTavern] Starting on port 8000..."
cd "$SILLYTAVERN_DIR"
node server.js --port 8000 --listen &
SILLYTAVERN_PID=$!

# --- Start Open WebUI ---
echo "[Open WebUI] Starting on port 3000..."
export DATA_DIR=/workspace/open-webui
mkdir -p "$DATA_DIR"
open-webui serve --host 0.0.0.0 --port 3000 &
OPENWEBUI_PID=$!

# --- Start FileBrowser ---
echo "[FileBrowser] Starting on port 8080..."
FILEBROWSER_DB="/workspace/.filebrowser.db"
filebrowser --address 0.0.0.0 --port 8080 --root /workspace \
    --database "$FILEBROWSER_DB" --noauth &
FILEBROWSER_PID=$!

echo "=== All services started ==="
echo "  Ollama:      http://localhost:11434"
echo "  ComfyUI:     http://localhost:8188"
echo "  SillyTavern: http://localhost:8000"
echo "  Open WebUI:  http://localhost:3000"
echo "  FileBrowser: http://localhost:8080"

# Keep container alive — restart crashed services
while true; do
    if ! kill -0 $OLLAMA_PID 2>/dev/null; then
        echo "[Ollama] Crashed — restarting..."
        ollama serve &
        OLLAMA_PID=$!
    fi
    if ! kill -0 $COMFYUI_PID 2>/dev/null; then
        echo "[ComfyUI] Crashed — restarting..."
        cd "$COMFYUI_DIR"
        python main.py --listen 0.0.0.0 --port 8188 --highvram &
        COMFYUI_PID=$!
    fi
    if ! kill -0 $SILLYTAVERN_PID 2>/dev/null; then
        echo "[SillyTavern] Crashed — restarting..."
        cd "$SILLYTAVERN_DIR"
        node server.js --port 8000 --listen &
        SILLYTAVERN_PID=$!
    fi
    if ! kill -0 $OPENWEBUI_PID 2>/dev/null; then
        echo "[Open WebUI] Crashed — restarting..."
        open-webui serve --host 0.0.0.0 --port 3000 &
        OPENWEBUI_PID=$!
    fi
    if ! kill -0 $FILEBROWSER_PID 2>/dev/null; then
        echo "[FileBrowser] Crashed — restarting..."
        filebrowser --address 0.0.0.0 --port 8080 --root /workspace \
            --database "$FILEBROWSER_DB" --noauth &
        FILEBROWSER_PID=$!
    fi
    sleep 10
done
