#!/usr/bin/env bash
# 打包時解開加密的音檔。要有環境變數 AUDIO_KEY。
set -euo pipefail
[ -n "${AUDIO_KEY:-}" ] || { echo "::error::沒有 AUDIO_KEY 這個 secret，解不開音檔"; exit 1; }
openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -md sha256 -pass env:AUDIO_KEY -in tools/ios/audio.enc | tar -x
ls features/bird | grep -c '\.ogg$\|\.wav$'
