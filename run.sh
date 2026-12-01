#!/bin/bash
#
# Docker script to configure and start a SpeakCrate text-to-speech server
#
# DO NOT RUN THIS SCRIPT ON YOUR PC OR MAC! THIS IS ONLY MEANT TO BE RUN
# IN A CONTAINER!
#
# This file is part of SpeakCrate image, available at:
# https://github.com/hwdsl2/speakcrate
#
# Copyright (C) 2026 Lin Song <linsongui@gmail.com>
#
# This work is licensed under the MIT License
# See: https://opensource.org/licenses/MIT

export PATH="/opt/venv/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

exiterr()  { echo "Error: $1" >&2; exit 1; }
nospaces() { printf '%s' "$1" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'; }
noquotes() { printf '%s' "$1" | sed -e 's/^"\(.*\)"$/\1/' -e "s/^'\(.*\)'$/\1/"; }

check_port() {
  printf '%s' "$1" | tr -d '\n' | grep -Eq '^[0-9]+$' \
  && [ "$1" -ge 1 ] && [ "$1" -le 65535 ]
}

check_ip() {
  IP_REGEX='^(([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])\.){3}([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])$'
  printf '%s' "$1" | tr -d '\n' | grep -Eq "$IP_REGEX"
}

fetch_public_ip() {
  local ip_addr ip_url
  for ip_url in https://ipv4.icanhazip.com https://api.ipify.org; do
    ip_addr=$(curl -q -4fsS --max-time 10 "$ip_url" 2>/dev/null) || continue
    ip_addr=${ip_addr%$'\r'}
    [[ "$ip_addr" != *$'\n'* && "$ip_addr" != *$'\r'* ]] || continue
    if check_ip "$ip_addr"; then
      printf '%s' "$ip_addr"
      return 0
    fi
  done
  return 1
}

# Source bind-mounted env file if present (takes precedence over --env-file)
if [ -f /kokoro.env ]; then
  # shellcheck disable=SC1091
  . /kokoro.env
fi

if [ ! -f "/.dockerenv" ] && [ ! -f "/run/.containerenv" ] \
  && [ -z "$KUBERNETES_SERVICE_HOST" ] \
  && ! head -n 1 /proc/1/sched 2>/dev/null | grep -q '^run\.sh '; then
  exiterr "This script ONLY runs in a container (e.g. Docker, Podman)."
fi

KOKORO_API_KEY_WAS_SET=${KOKORO_API_KEY+x}

# Resolve explicit external inputs before normalization or persistent writes.
# Begin secret-file helpers
# Optional external inputs only. Legacy saved-key readers remain in the caller.

secret_error() { printf 'Error: %s\n' "$1" >&2; exit 1; }

secret_resolve() {
  local name="$1" kind="$2" file_name="${1}_FILE" path value LC_ALL=C header_pattern='^[ -~]+$'
  printf -v "${name}_FROM_FILE" '%s' ''
  [[ ${!file_name+x} ]] || return 0
  [[ ! ${!name+x} ]] || secret_error "$file_name conflicts with $name (even when empty)."
  path=${!file_name}
  [[ -n "$path" ]] || secret_error "$file_name must name a nonempty file path."
  [[ -f "$path" && -r "$path" && -s "$path" ]] \
    || secret_error "$file_name must name a readable, nonempty regular file."
  # read retains terminal newlines; a successful NUL-delimited read detects NUL
  # before Bash can silently discard it. Never source or evaluate secret bytes.
  if IFS= read -r -d '' value < "$path"; then
    secret_error "$file_name contains a NUL byte."
  fi
  while [[ "$value" == *$'\n' ]]; do
    value=${value%$'\n'}
    value=${value%$'\r'}
  done
  [[ -n "$value" && "$value" != *[[:cntrl:]]* ]] \
    || secret_error "$file_name must contain one nonempty line without control characters."
  # Bearer transports use RFC 6750 b64token; passwords and URLs are text.
  if [[ "$kind" == bearer && ! "$value" =~ ^[A-Za-z0-9._~+/-]+=*$ ]]; then
    secret_error "$file_name must contain a single HTTP bearer token."
  fi
  if [[ "$kind" == header && ( ! "$value" =~ $header_pattern || "$value" == ' '* || "$value" == *' ' ) ]]; then
    secret_error "$file_name must contain ASCII header data without leading or trailing spaces."
  fi
  printf -v "$name" '%s' "$value"
  printf -v "${name}_FROM_FILE" '%s' 1
  export "${name?}"
}

# A private startup snapshot lets docker exec helpers read the running key even
# after the source changes. The directory is image-owned, outside data volumes.
# /run is not assumed to be tmpfs. No live rotation or background work occurs.
secret_snapshot() {
  local directory="$1" name="$2" value="$3" enabled="$4" temporary
  if [[ "$enabled" != 1 ]]; then
    rm -f -- "$directory/$name" || secret_error "Cannot clear previous runtime secret."
    return 0
  fi
  [[ -d "$directory" && ! -L "$directory" ]] \
    || secret_error "Private runtime secret directory is unavailable."
  chmod 700 "$directory" || secret_error "Cannot secure runtime secret directory."
  temporary=$(mktemp "$directory/.secret.XXXXXX") \
    || secret_error "Cannot prepare runtime secret."
  if ! printf '%s' "$value" > "$temporary" || ! chmod 600 "$temporary" \
    || ! mv -f -- "$temporary" "$directory/$name"; then
    rm -f -- "$temporary"
    secret_error "Cannot save runtime secret."
  fi
}
# End secret-file helpers

secret_resolve KOKORO_API_KEY bearer

# Read and sanitize environment variables
KOKORO_VOICE=$(nospaces "$KOKORO_VOICE")
KOKORO_VOICE=$(noquotes "$KOKORO_VOICE")
KOKORO_SPEED=$(nospaces "$KOKORO_SPEED")
KOKORO_SPEED=$(noquotes "$KOKORO_SPEED")
KOKORO_PORT=$(nospaces "$KOKORO_PORT")
KOKORO_PORT=$(noquotes "$KOKORO_PORT")
KOKORO_LANG_CODE=$(nospaces "$KOKORO_LANG_CODE")
KOKORO_LANG_CODE=$(noquotes "$KOKORO_LANG_CODE")
if [ "${KOKORO_API_KEY_FROM_FILE:-}" != 1 ]; then
  KOKORO_API_KEY=$(nospaces "$KOKORO_API_KEY")
  KOKORO_API_KEY=$(noquotes "$KOKORO_API_KEY")
fi
KOKORO_LOG_LEVEL=$(nospaces "$KOKORO_LOG_LEVEL")
KOKORO_LOG_LEVEL=$(noquotes "$KOKORO_LOG_LEVEL")
KOKORO_LOCAL_ONLY=$(nospaces "$KOKORO_LOCAL_ONLY")
KOKORO_LOCAL_ONLY=$(noquotes "$KOKORO_LOCAL_ONLY")

# Apply defaults
[ -z "$KOKORO_VOICE" ]     && KOKORO_VOICE=af_heart
[ -z "$KOKORO_SPEED" ]     && KOKORO_SPEED=1.0
[ -z "$KOKORO_PORT" ]      && KOKORO_PORT=8880
[ -z "$KOKORO_LOG_LEVEL" ] && KOKORO_LOG_LEVEL=INFO

# Validate port
if ! check_port "$KOKORO_PORT"; then
  exiterr "KOKORO_PORT must be an integer between 1 and 65535."
fi

# Validate voice name (Kokoro native prefix or OpenAI alias)
case "$KOKORO_VOICE" in
  af_*|am_*|bf_*|bm_*) ;;
  ef_*|em_*) ;;
  ff_*) ;;
  hf_*|hm_*) ;;
  if_*|im_*) ;;
  jf_*|jm_*) ;;
  pf_*|pm_*) ;;
  zf_*|zm_*) ;;
  alloy|echo|fable|onyx|nova|shimmer|ash|coral|sage|verse) ;;
  *) exiterr "KOKORO_VOICE '$KOKORO_VOICE' is not recognized. Use a Kokoro voice ID (e.g. af_heart, bm_george, jf_alpha) or an OpenAI alias (e.g. alloy, nova)." ;;
esac

# Validate lang code (optional — when unset, the pipeline is auto-selected from the voice ID)
case "$KOKORO_LANG_CODE" in
  a|b|e|f|h|i|j|p|z|"") ;;
  *) exiterr "KOKORO_LANG_CODE '$KOKORO_LANG_CODE' is not recognized. Valid codes: a (American English), b (British English), e (Spanish), f (French), h (Hindi), i (Italian), j (Japanese), p (Brazilian Portuguese), z (Mandarin Chinese)." ;;
esac

# Validate speed
if ! printf '%s' "$KOKORO_SPEED" | grep -Eq '^[0-9]+(\.[0-9]+)?$'; then
  exiterr "KOKORO_SPEED must be a number (e.g. 1.0)."
fi

# Validate log level
case "$KOKORO_LOG_LEVEL" in
  DEBUG|INFO|WARNING|ERROR|CRITICAL) ;;
  *) exiterr "KOKORO_LOG_LEVEL must be one of: DEBUG, INFO, WARNING, ERROR, CRITICAL." ;;
esac

mkdir -p /var/lib/kokoro

DATA_DIR="/var/lib/kokoro"
API_KEY_FILE="${DATA_DIR}/.api_key"
AUTH_ENABLED_FILE="${DATA_DIR}/.auth_enabled"
AUTO_API_KEY_MARKER="${DATA_DIR}/.auto_api_key_created"
USAGE_STATE_DIR="${DATA_DIR}/.kokoro-usage"
USAGE_BASE_URL=${KOKORO_USAGE_BASE_URL:-https://github.com/hwdsl2/ai-stack-extras/releases/download/v1.0.0}
data_mounted=false
data_existing=false

if grep -q " ${DATA_DIR} " /proc/mounts 2>/dev/null; then
  data_mounted=true
fi
if $data_mounted && find "$DATA_DIR" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null | grep -q .; then
  data_existing=true
fi

usage_arch() {
  local arch
  arch=$(uname -m 2>/dev/null || printf 'unknown')
  case "$arch" in
    x86_64|amd64) printf 'amd64' ;;
    aarch64|arm64) printf 'arm64' ;;
    *) printf 'other' ;;
  esac
}

fetch_usage_asset() {
  local asset base_url
  asset=$1
  base_url=${USAGE_BASE_URL%/}
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --max-time 5 --retry 1 --retry-max-time 7 -o - "$base_url/$asset" >/dev/null 2>&1
  elif command -v wget >/dev/null 2>&1; then
    wget -q -T 5 -O /dev/null "$base_url/$asset" >/dev/null 2>&1
  else
    return 1
  fi
}

usage_valid_version() {
  case "$1" in
    ''|*[!A-Za-z0-9._:+-]*) return 1 ;;
  esac
  [ "${#1}" -le 128 ]
}

usage_valid_time() {
  case "$1" in
    ''|*[!0-9]*|0[0-9]*) return 1 ;;
  esac
  [ "${#1}" -le 10 ]
}

usage_read_version() (
  [ -e "$1" ] || return 0
  [ -f "$1" ] && [ -r "$1" ] || return 1
  usage_version=$(head -c 256 "$1" | tr '\000' '?') || return 1
  [ "${#usage_version}" -lt 256 ] || return 1
  usage_version=$(printf '%s' "$usage_version" | tr -d '[:space:]') || return 1
  [ -z "$usage_version" ] || usage_valid_version "$usage_version" || return 1
  printf '%s' "$usage_version"
)

usage_write_state() (
  # The temporary file and the destination are in the same directory.
  usage_temp=$(mktemp .usage.XXXXXX) || return 1
  trap 'rm -f -- "$usage_temp"' 0
  printf '%s\n' "$3" > "$usage_temp" &&
    chmod "$2" "$usage_temp" &&
    mv -fT -- "$usage_temp" "$1"
)

usage_asset_allowed() (
  usage_candidate=$1
  shift
  for usage_label do
    case "$usage_candidate" in
      "$usage_deploy-$usage_label"|"$usage_upgrade-$usage_label") return 0 ;;
    esac
  done
  return 1
)

report_usage_stream() (
  usage_marker=$1 usage_build=$2 usage_existing=$3 usage_disabled=$4
  usage_deploy=$5 usage_upgrade=$6 usage_labels=$7
  shift 6
  usage_pending="${usage_marker%.version}.pending"
  usage_lock="${usage_marker%.version}.lock"
  export LC_ALL=C
  umask 077

  [ ! -L "$USAGE_STATE_DIR" ] || return 0
  if [ "$usage_disabled" = 1 ] && [ ! -e "$USAGE_STATE_DIR/$usage_pending" ] &&
      [ ! -L "$USAGE_STATE_DIR/$usage_pending" ]; then
    return 0
  fi
  mkdir -p -- "$USAGE_STATE_DIR" && CDPATH='' cd -- "$USAGE_STATE_DIR" || return 0
  # Keep the lock inode in place and let the kernel release it at exit.
  if command -v flock >/dev/null 2>&1; then
    [ ! -L "$usage_lock" ] && mkdir -p -- "$usage_lock" || return 0
    usage_lock_file="$usage_lock/lock"
    [ ! -L "$usage_lock_file" ] && { [ ! -e "$usage_lock_file" ] || [ -f "$usage_lock_file" ]; } || return 0
    exec 9>> "$usage_lock_file" || return 0
    flock -n 9 || return 0
  fi

  if [ "$usage_disabled" = 1 ]; then
    rm -f -- "$usage_pending"
    return 0
  fi

  usage_valid_version "$usage_build" || return 0
  [ ! -L "$usage_marker" ] || return 0
  usage_previous=$(usage_read_version "$usage_marker") || return 0
  usage_current_asset=
  if [ "$usage_build" != "$usage_previous" ]; then
    if [ -z "$usage_previous" ] && [ "$usage_existing" = false ]; then
      usage_current_asset="$usage_deploy-$usage_labels"
    else
      usage_current_asset="$usage_upgrade-$usage_labels"
    fi
  fi

  usage_report_build=$usage_build
  usage_report_asset=$usage_current_asset
  usage_last_attempt=
  [ ! -L "$usage_pending" ] || return 0
  if [ -e "$usage_pending" ]; then
    [ -f "$usage_pending" ] && [ -r "$usage_pending" ] || return 0
    # The sentinel preserves trailing newlines for the one-line format check.
    usage_record=$(
      head -c 512 "$usage_pending" | tr '\000' '?'
      printf '.'
    ) || return 0
    IFS='|' read -r usage_format usage_saved_build usage_saved_previous usage_saved_asset usage_saved_time <<EOF_PENDING
$usage_record
EOF_PENDING
    [ "$usage_format" = 1 ] &&
      [ "$usage_record" = "$usage_format|$usage_saved_build|$usage_saved_previous|$usage_saved_asset|$usage_saved_time
." ] &&
      usage_valid_version "$usage_saved_build" &&
      { [ -z "$usage_saved_previous" ] || usage_valid_version "$usage_saved_previous"; } &&
      usage_asset_allowed "$usage_saved_asset" "$@" &&
      usage_valid_time "$usage_saved_time" || return 0

    if [ "$usage_previous" = "$usage_saved_build" ] || [ "$usage_previous" != "$usage_saved_previous" ]; then
      # A previous send or an older image already wrote a newer marker.
      rm -f -- "$usage_pending" || return 0
    else
      usage_report_build=$usage_saved_build
      usage_report_asset=$usage_saved_asset
      usage_last_attempt=$usage_saved_time
    fi
  fi
  [ -n "$usage_report_asset" ] || return 0

  usage_now=$(date +%s) && usage_valid_time "$usage_now" || return 0
  if [ -n "$usage_last_attempt" ]; then
    if [ "$usage_now" -lt "$usage_last_attempt" ]; then
      # Rebase the cooldown if the system clock moved backwards.
      usage_write_state "$usage_pending" 0600 "1|$usage_report_build|$usage_previous|$usage_report_asset|$usage_now"
      return 0
    fi
    [ "$((usage_now - usage_last_attempt))" -ge 900 ] || return 0
  fi
  usage_write_state "$usage_pending" 0600 "1|$usage_report_build|$usage_previous|$usage_report_asset|$usage_now" || return 0

  usage_delivered=false
  # Keep the lock in this shell, even if the client starts another process.
  if fetch_usage_asset "$usage_report_asset" 9<&-; then
    usage_delivered=true
  fi
  # An older image does not take this lock. Respect any marker it advanced.
  [ ! -L "$usage_marker" ] || return 0
  usage_after=$(usage_read_version "$usage_marker") || return 0
  [ "$usage_after" = "$usage_previous" ] || return 0

  if $usage_delivered; then
    usage_write_state "$usage_marker" 0644 "$usage_report_build" && rm -f -- "$usage_pending"
  elif [ "$usage_report_build" != "$usage_build" ] && [ -n "$usage_current_asset" ]; then
    # Give the old report its next attempt before letting a new build replace it.
    usage_write_state "$usage_pending" 0600 "1|$usage_build|$usage_previous|$usage_current_asset|$usage_now"
  fi
  return 0
) 2>/dev/null

report_usage_counts() {
  local current_version accel arch
  $data_mounted || return 0

  current_version="${IMAGE_FLAVOR:-unknown}-${IMAGE_VER:-unknown}"
  case "${IMAGE_FLAVOR:-}" in
    cuda) accel=cuda ;;
    *) accel=cpu ;;
  esac
  arch=$(usage_arch)
  report_usage_stream "kokoro.version" "$current_version" "$data_existing" \
    "${KOKORO_DISABLE_USAGE_COUNTS:-0}" cu-v1-kokoro-deploy cu-v1-kokoro-upgrade "$accel-$arch" \
    cpu-amd64 cpu-arm64 cpu-other cuda-amd64 cuda-arm64 cuda-other || true
}

if [ "${KOKORO_API_KEY_FROM_FILE:-}" = 1 ]; then
  : # Keep the existing persistent key for rollback to legacy sources.
elif [ -n "$KOKORO_API_KEY" ]; then
  printf '%s' "$KOKORO_API_KEY" > "$API_KEY_FILE"
  chmod 600 "$API_KEY_FILE"
elif [ -z "$KOKORO_API_KEY_WAS_SET" ] && [ -f "$API_KEY_FILE" ]; then
  KOKORO_API_KEY=$(cat "$API_KEY_FILE")
elif [ -z "$KOKORO_API_KEY_WAS_SET" ] && $data_mounted && ! $data_existing; then
  KOKORO_API_KEY="kokoro-$(head -c 32 /dev/urandom | od -A n -t x1 | tr -d ' \n' | head -c 48)"
  printf '%s' "$KOKORO_API_KEY" > "$API_KEY_FILE"
  chmod 600 "$API_KEY_FILE"
  printf '%s\n' "true" > "$AUTO_API_KEY_MARKER"
  chmod 600 "$AUTO_API_KEY_MARKER"
fi
if [ -n "$KOKORO_API_KEY" ]; then
  printf '%s' "1" > "$AUTH_ENABLED_FILE"
else
  printf '%s' "0" > "$AUTH_ENABLED_FILE"
fi

secret_snapshot /run/kokoro-secrets api_key "$KOKORO_API_KEY" "${KOKORO_API_KEY_FROM_FILE:-}"

# Determine server address for display
public_ip=$(fetch_public_ip) || public_ip=""
if check_ip "$public_ip"; then
  server_addr="$public_ip"
else
  server_addr="<server ip>"
fi

# Export all config for the Python API server
export KOKORO_VOICE
export KOKORO_SPEED
export KOKORO_PORT
export KOKORO_LANG_CODE
export KOKORO_API_KEY
export KOKORO_LOG_LEVEL
export KOKORO_LOCAL_ONLY

# Point Kokoro / HuggingFace Hub at the persistent Docker volume.
export HF_HOME=/var/lib/kokoro
export HF_HUB_CACHE=/var/lib/kokoro/hub
export HUGGINGFACE_HUB_CACHE=/var/lib/kokoro/hub

# Persist config values so kokoro_manage can read them without the env file
printf '%s' "$KOKORO_PORT"    > /var/lib/kokoro/.port
printf '%s' "$KOKORO_VOICE"   > /var/lib/kokoro/.voice
printf '%s' "$server_addr" > /var/lib/kokoro/.server_addr

echo
echo "SpeakCrate - https://github.com/hwdsl2/speakcrate"

if ! grep -q " /var/lib/kokoro " /proc/mounts 2>/dev/null; then
  echo
  echo "Note: /var/lib/kokoro is not mounted. Model files will be lost on"
  echo "      container removal. Mount a Docker volume at /var/lib/kokoro"
  echo "      to persist the downloaded model across container restarts."
  if [ -z "$KOKORO_API_KEY" ] && [ -z "$KOKORO_API_KEY_WAS_SET" ]; then
    echo "      API key authentication was not auto-enabled because the"
    echo "      data directory is not persistent."
  fi
elif [ -z "$KOKORO_API_KEY" ] && [ -z "$KOKORO_API_KEY_WAS_SET" ] && $data_existing; then
  echo
  echo "Warning: Existing SpeakCrate data was found but no API key is configured."
  echo "         Preserving no-auth behavior for backward compatibility."
  echo "         Set KOKORO_API_KEY to enable authentication."
fi

echo
echo "Starting SpeakCrate text-to-speech server..."
echo "  Voice:     $KOKORO_VOICE"
echo "  Speed:     $KOKORO_SPEED"
if [ -n "$KOKORO_LANG_CODE" ]; then
  echo "  Lang:      $KOKORO_LANG_CODE"
else
  echo "  Lang:      auto (derived from voice ID)"
fi
echo "  Port:      $KOKORO_PORT"
if [ -n "$KOKORO_LOCAL_ONLY" ]; then
  echo "  Mode:      local-only (no HuggingFace downloads)"
fi

if [ -z "$KOKORO_LOCAL_ONLY" ]; then
  if [ ! -d "/var/lib/kokoro/hub/models--hexgrad--Kokoro-82M" ]; then
    echo
    echo "Note: Kokoro model not found in cache. It will be downloaded"
    echo "      from HuggingFace on first start (~320 MB)."
  fi
fi
echo

# Graceful shutdown — registered before starting the server so any SIGTERM
# received during the model-download startup phase is handled cleanly.
cleanup() {
  echo
  echo "Stopping SpeakCrate server..."
  kill "${KOKORO_PID:-}" 2>/dev/null
  wait "${KOKORO_PID:-}" 2>/dev/null
  exit 0
}
trap cleanup INT TERM

# Start the FastAPI server in the background
cd /opt/src && python3 /opt/src/api_server.py &
KOKORO_PID=$!

# Wait for the server to become ready.
# Allow up to 300 seconds — first-run model download can take several minutes.
wait_for_server() {
  local i=0
  while [ "$i" -lt 300 ]; do
    if ! kill -0 "$KOKORO_PID" 2>/dev/null; then
      return 1
    fi
    if curl -sf "http://127.0.0.1:${KOKORO_PORT}/health" >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
    i=$((i + 1))
  done
  return 1
}

if ! wait_for_server; then
  if ! kill -0 "$KOKORO_PID" 2>/dev/null; then
    echo "Error: SpeakCrate server failed to start. Check the container logs for details." >&2
  else
    echo "Error: SpeakCrate server did not become ready within 300 seconds." >&2
    kill "$KOKORO_PID" 2>/dev/null
  fi
  exit 1
fi

report_usage_counts

echo
echo "==========================================================="
echo " SpeakCrate text-to-speech server is ready"
echo "==========================================================="
echo " Voice:    $KOKORO_VOICE"
echo " Endpoint: http://${server_addr}:${KOKORO_PORT}"
echo "==========================================================="
echo
echo "Synthesize speech:"
echo "  curl http://${server_addr}:${KOKORO_PORT}/v1/audio/speech \\"
if [ -n "$KOKORO_API_KEY" ]; then
  echo "    -H \"Authorization: Bearer <api-key>\" \\"
fi
echo "    -H \"Content-Type: application/json\" \\"
echo "    -d '{\"model\":\"tts-1\",\"input\":\"Hello world\",\"voice\":\"af_heart\"}' \\"
echo "    --output speech.mp3"
echo
if [ -n "$KOKORO_API_KEY" ]; then
  echo "API key authentication is enabled."
  echo "Replace <api-key> with the key from: docker exec <container> kokoro_manage --getkey"
  echo
fi
echo "Interactive API docs: http://${server_addr}:${KOKORO_PORT}/docs"
echo
echo "To set up HTTPS, see: Using a reverse proxy"
echo "  https://github.com/hwdsl2/speakcrate#using-a-reverse-proxy"
echo
echo "Setup complete."
echo

# Wait for the server process to exit
wait "$KOKORO_PID"
