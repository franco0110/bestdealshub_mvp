#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."

env_tmp=""
cleanup_setup_temp() {
  if [[ -n "${env_tmp}" && -f "${env_tmp}" ]]; then
    rm -f -- "${env_tmp}"
  fi
}
trap cleanup_setup_temp EXIT

prompt_confirmation() {
  local prompt="$1" answer
  if [[ ! -t 0 ]] || ! exec 3<>/dev/tty 2>/dev/null; then
    echo "An interactive terminal is required to complete first-time setup." >&2
    return 1
  fi
  printf '%s [Y/n] ' "${prompt}" >&3
  if ! IFS= read -r -u 3 answer; then
    exec 3>&-
    echo "Could not read the setup confirmation from the terminal." >&2
    return 1
  fi
  exec 3>&-
  [[ -z "${answer}" || "${answer}" =~ ^[Yy]([Ee][Ss])?$ ]]
}

read_env_value() {
  local name="$1" value
  value="$(awk -F= -v key="${name}" '$1 == key { sub(/^[^=]*=/, ""); value=$0 } END { print value }' .env)"
  value="${value%$'\r'}"
  value="${value%\"}"
  value="${value#\"}"
  value="${value%\'}"
  value="${value#\'}"
  printf '%s' "${value}"
}

write_db_password() {
  local password="$1" line found=false
  env_tmp="$(mktemp .env.XXXXXX)"
  chmod 600 "${env_tmp}"
  while IFS= read -r line || [[ -n "${line}" ]]; do
    if [[ "${line}" == DB_PASSWORD=* ]]; then
      printf 'DB_PASSWORD=%s\n' "${password}" >>"${env_tmp}"
      found=true
    else
      printf '%s\n' "${line}" >>"${env_tmp}"
    fi
  done <.env
  if [[ "${found}" == false ]]; then
    printf 'DB_PASSWORD=%s\n' "${password}" >>"${env_tmp}"
  fi
  mv "${env_tmp}" .env
  env_tmp=""
  chmod 600 .env
}

if [[ ! -f .env ]]; then
  if [[ ! -f .env.example ]]; then
    echo "Missing .env.example; cannot create the root Compose environment file." >&2
    exit 1
  fi
  if ! prompt_confirmation "Copy .env.example to .env?"; then
    echo "Create .env from .env.example, then rerun setup." >&2
    exit 1
  fi
  cp .env.example .env
  chmod 600 .env
  echo "Created root .env."
fi

compose_value() {
  local name="$1" default="$2" value
  value="${!name:-}"
  if [[ -z "${value}" ]]; then
    value="$(awk -F= -v key="${name}" '$1 == key { sub(/^[^=]*=/, ""); value=$0 } END { print value }' .env)"
  fi
  value="${value%\"}"
  value="${value#\"}"
  value="${value%\'}"
  value="${value#\'}"
  printf '%s' "${value:-${default}}"
}

db_password="$(read_env_value DB_PASSWORD)"
if [[ -z "${db_password}" || "${db_password}" == "change-this-local-password" ]]; then
  if [[ ! -t 0 ]] || ! exec 3<>/dev/tty 2>/dev/null; then
    echo "Set DB_PASSWORD in .env or rerun setup from an interactive terminal." >&2
    exit 1
  fi
  while true; do
    printf '%s' "Choose a DB_PASSWORD (12+ letters, numbers, dot, underscore, or hyphen): " >&3
    if ! IFS= read -r -s -u 3 db_password; then
      exec 3>&-
      echo "Could not read DB_PASSWORD from the terminal." >&2
      exit 1
    fi
    printf '\n' >&3
    if [[ ! "${db_password}" =~ ^[A-Za-z0-9._-]{12,}$ ||
          "${db_password}" == "change-this-local-password" ]]; then
      echo "Use at least 12 allowed characters and do not use the example placeholder." >&2
      continue
    fi
    printf '%s' "Confirm DB_PASSWORD: " >&3
    if ! IFS= read -r -s -u 3 db_password_confirmation; then
      exec 3>&-
      echo "Could not read DB_PASSWORD confirmation from the terminal." >&2
      exit 1
    fi
    printf '\n' >&3
    if [[ "${db_password}" == "${db_password_confirmation}" ]]; then
      break
    fi
    echo "Passwords did not match; try again." >&2
  done
  exec 3>&-
  unset db_password_confirmation
  write_db_password "${db_password}"
fi
unset db_password
unset DB_PASSWORD
chmod 600 .env

scaffold_laravel=false
if [[ ! -f src/artisan ]]; then
  if ! prompt_confirmation "Laravel source is missing. Scaffold the React starter kit in src/?"; then
    echo "Add the Laravel application under src/, then rerun setup." >&2
    exit 1
  fi
  scaffold_laravel=true
elif [[ ! -f src/composer.lock || ! -f src/package-lock.json ]]; then
  echo "Laravel source is incomplete: src/composer.lock and src/package-lock.json are required." >&2
  exit 1
fi

docker_context="$(docker context show)"
echo "Docker context: ${docker_context}"
echo "Compose project: $(compose_value COMPOSE_PROJECT_NAME projectone)"

docker compose config -q
docker compose build setup
docker compose up -d postgres redis
if [[ "${scaffold_laravel}" == true ]]; then
  mkdir -p src
  LOCAL_UID="$(id -u)" LOCAL_GID="$(id -g)" \
    docker compose --profile bootstrap run --rm --no-deps \
      --entrypoint bash setup /opt/docker/scaffold.sh
fi
LOCAL_UID="$(id -u)" LOCAL_GID="$(id -g)" docker compose --profile bootstrap run --rm setup
docker compose up -d --build

echo
echo "Application: http://localhost:$(compose_value APP_PORT 8080)"
echo "Vite:        http://localhost:$(compose_value VITE_PORT 5173)"
echo "Reverb:      ws://localhost:$(compose_value REVERB_PORT 6001)"
