#!/usr/bin/env bash
# deploy-state.sh - the single owner of deploy state.
#
# Sourced by ./deploy after scripts/function.sh. Sourcing has no side effects:
# every function reads or writes state on demand.
#
# State lives in two places:
#   * the generated docker-compose.yml, whose first line is the marker
#       # zealot-docker: managed ssl=<mode> postgres=<tag> volumes=<mode> path=<path>
#   * .env, for values the user owns (ZEALOT_FORCE_SSL, ZEALOT_FORCE_VOLUME, ...)
#
# Desired state is resolved as: shell env > .env > marker. Callers that just
# collected an answer pass it in through ZEALOT_USE_SSL / ZEALOT_VOLUMES_MODE /
# ZEALOT_VOLUMES_PATH so generation sees it before the marker exists.

: "${DOCKER_COMPOSE_FILE:=docker-compose.yml}"
: "${ENV_FILE:=.env}"
: "${TEMPLATE_DOCKER_COMPOSE_PATH:=templates/docker-compose}"
: "${ZEALOT_TAG:=latest}"
: "${POSTGRES_TAG_FRESH:=18}"
: "${POSTGRES_TAG_LEGACY:=14}"
: "${RECONFIGURE:=0}"
: "${ASSUME_YES:=0}"

STATE_MARKER_PREFIX="# zealot-docker: managed"
STATE_TEMPLATE="${TEMPLATE_DOCKER_COMPOSE_PATH}/compose.yml.tmpl"

if ! declare -F clean_sed_temp_file >/dev/null; then
  clean_sed_temp_file() { :; }
fi

##
## .env helpers
##
state_env_value() {
  local key=$1 line value
  [[ -f $ENV_FILE ]] || return 1
  while IFS= read -r line || [[ -n $line ]]; do
    [[ $line == "$key="* ]] || continue
    value=${line#*=}
    value=${value%\"}; value=${value#\"}
    value=${value%\'}; value=${value#\'}
    printf '%s' "$value"
    return 0
  done < "$ENV_FILE"
  return 1
}

state_env_has() {
  local key=$1
  [[ -f $ENV_FILE ]] || return 1
  grep -qE "^[[:space:]]*${key}=" "$ENV_FILE"
}

state_env_set() {
  local key=$1 value=$2 current escaped
  current=$(state_env_value "$key") || current=""
  if state_env_has "$key" && [ "$current" == "$value" ]; then
    return 1
  fi
  escaped=$(printf '%s' "$value" | sed -e 's/[\/&|]/\\&/g')
  if grep -qE "^#?[[:space:]]*${key}=" "$ENV_FILE" 2>/dev/null; then
    sed -i -e "s|^#\{0,1\}[[:space:]]*${key}=.*$|${key}=${escaped}|" "$ENV_FILE"
  else
    printf '\n%s=%s\n' "$key" "$value" >> "$ENV_FILE"
  fi
  clean_sed_temp_file "$ENV_FILE"
}

##
## compose markers
##
state_is_new_marker() {
  local first
  [[ -f $DOCKER_COMPOSE_FILE ]] || return 1
  IFS= read -r first < "$DOCKER_COMPOSE_FILE" || return 1
  [[ $first == "$STATE_MARKER_PREFIX "* ]]
}

state_is_legacy_marker() {
  local first second
  [[ -f $DOCKER_COMPOSE_FILE ]] || return 1
  { IFS= read -r first; IFS= read -r second; } < "$DOCKER_COMPOSE_FILE" || return 1
  [[ $first == "# Generated on "* && $second == "# USE SSL: "* ]]
}

state_managed() {
  state_is_new_marker || state_is_legacy_marker
}

state_marker_get() {
  local key=$1 first rest pair
  state_is_new_marker || return 1
  IFS= read -r first < "$DOCKER_COMPOSE_FILE"
  rest=${first#"$STATE_MARKER_PREFIX "}
  # path is written last and may contain spaces; the other fields never do.
  if [[ $key == path ]]; then
    [[ $rest == *" path="* ]] || return 1
    printf '%s' "${rest##* path=}"
    return 0
  fi
  for pair in $rest; do
    [[ $pair == "$key="* ]] && { printf '%s' "${pair#*=}"; return 0; }
  done
  return 1
}

state_legacy_ssl() {
  local line prefix="# USE SSL: "
  [[ -f $DOCKER_COMPOSE_FILE ]] || return 1
  while IFS= read -r line; do
    [[ $line == "$prefix"* ]] && { printf '%s' "${line#"$prefix"}"; return 0; }
  done < "$DOCKER_COMPOSE_FILE"
  return 1
}

state_compose_image_tag() {
  local line prefix="image: ghcr.io/tryzealot/zealot:"
  [[ -f $DOCKER_COMPOSE_FILE ]] || return 1
  while IFS= read -r line; do
    [[ $line == *"$prefix"* ]] || continue
    printf '%s' "${line##*:}"
    return 0
  done < "$DOCKER_COMPOSE_FILE"
  return 1
}

state_compose_postgres_tag() {
  local line prefix="image: postgres:"
  [[ -f $DOCKER_COMPOSE_FILE ]] || return 1
  while IFS= read -r line; do
    [[ $line == *"$prefix"* ]] || continue
    line=${line##*:}
    printf '%s' "${line%-alpine}"
    return 0
  done < "$DOCKER_COMPOSE_FILE"
  return 1
}

state_compose_postgres_data_path() {
  local line
  [[ -f $DOCKER_COMPOSE_FILE ]] || return 1
  while IFS= read -r line; do
    [[ $line == *"PGDATA: "* ]] || continue
    printf '%s' "${line##*PGDATA: }"
    return 0
  done < "$DOCKER_COMPOSE_FILE"
  return 1
}

state_compose_device_path() {
  local device
  [[ -f $DOCKER_COMPOSE_FILE ]] || return 1
  device=$(awk '/^[[:space:]]+device: / {print $2; exit}' "$DOCKER_COMPOSE_FILE")
  [[ -n $device ]] || return 1
  printf '%s' "${device%/zealot/uploads}"
}

##
## state read from the generated file only (no env, no globals)
##
state_file_ssl() {
  if state_is_new_marker; then
    state_marker_get ssl
  else
    state_legacy_ssl
  fi
}

state_file_volumes() {
  if state_is_new_marker; then
    state_marker_get volumes
    return
  fi
  state_is_legacy_marker || return 1
  if grep -q '^    external: true' "$DOCKER_COMPOSE_FILE"; then
    printf 'external'
  elif grep -q 'driver_opts:' "$DOCKER_COMPOSE_FILE"; then
    printf 'local'
  else
    return 1
  fi
}

state_file_path() {
  if state_is_new_marker; then
    state_marker_get path
  else
    state_compose_device_path
  fi
}

##
## desired state: shell env > .env > file
##
state_forced_ssl() {
  [[ -n ${ZEALOT_USE_SSL:-} ]] && { printf '%s' "$ZEALOT_USE_SSL"; return 0; }
  [[ -n ${ZEALOT_FORCE_SSL:-} ]] && { printf '%s' "$ZEALOT_FORCE_SSL"; return 0; }
  state_env_value ZEALOT_FORCE_SSL
}

state_ssl_mode() {
  local value
  value=$(state_forced_ssl) || value=""
  [[ -n $value ]] && { printf '%s' "$value"; return 0; }
  state_file_ssl
}

state_forced_volumes() {
  local value=""
  [[ -n ${ZEALOT_VOLUMES_MODE:-} ]] && { printf '%s' "$ZEALOT_VOLUMES_MODE"; return 0; }
  [[ -n ${ZEALOT_FORCE_VOLUME:-} ]] && value=$ZEALOT_FORCE_VOLUME
  [[ -n $value ]] || value=$(state_env_value ZEALOT_FORCE_VOLUME) || value=""
  case $value in
    docker) printf 'external'; return 0;;
    local) printf 'local'; return 0;;
  esac
  return 1
}

state_volumes_mode() {
  local value
  value=$(state_forced_volumes) || value=""
  [[ -n $value ]] && { printf '%s' "$value"; return 0; }
  state_file_volumes
}

state_volumes_path() {
  local value
  [[ -n ${ZEALOT_VOLUMES_PATH:-} ]] && { printf '%s' "$ZEALOT_VOLUMES_PATH"; return 0; }
  [[ -n ${ZEALOT_STORED_PATH:-} ]] && { printf '%s' "$ZEALOT_STORED_PATH"; return 0; }
  value=$(state_env_value ZEALOT_STORED_PATH) || value=""
  [[ -n $value ]] && { printf '%s' "$value"; return 0; }
  state_file_path
}

state_image_tag() {
  if [[ ${ZEALOT_TAG_SET:-0} == 1 ]]; then
    printf '%s' "$ZEALOT_TAG"
    return 0
  fi
  state_compose_image_tag || printf '%s' "$ZEALOT_TAG"
}

##
## Rendering
##
state_local_volume() {
  printf '  %s:\n    driver: local\n    driver_opts:\n      o: bind\n      type: none\n      device: %s\n' "$1" "$2"
}

state_volumes_block() {
  local mode=$1 path=$2
  case $mode in
    external)
      printf '\nvolumes:\n  zealot-uploads:\n    external: true\n  zealot-backup:\n    external: true\n  zealot-postgres:\n    external: true\n'
      ;;
    local)
      printf '\nvolumes:\n'
      state_local_volume zealot-uploads "$path/zealot/uploads"
      state_local_volume zealot-backup "$path/zealot/backup"
      state_local_volume zealot-postgres "$path/postgres"
      ;;
  esac
}

state_render() {
  local ssl=$1 volumes=$2 path=$3 tag=$4 postgres=$5 data_path=$6
  local tmpl content ports="" web="" block="" pgdata=""
  tmpl=$(<"$STATE_TEMPLATE")

  if [[ $data_path != "/var/lib/postgresql/data" ]]; then
    pgdata=$'      PGDATA: '"$data_path"$'\n'
  fi

  if [[ $ssl == false ]]; then
    ports='    ports:
      - "${ZEALOT_NO_SSL_PORT:-80}:80"
'
  else
    web='  web:
    <<: *restart_policy
    image: caddy:2-alpine
    depends_on:
      - zealot
    ports:
      - "80:80"
      - "443:443"
    volumes:
      - ./caddy/etc/caddy/Caddyfile:/etc/caddy/Caddyfile:ro
      - ./caddy/etc/caddy/certs:/etc/caddy/certs:ro
    env_file: .env
    environment:
      ACME_AGREE: "true"
'
  fi

  block=$(state_volumes_block "$volumes" "$path")

  content=${tmpl//@SSL_MODE@/$ssl}
  content=${content//@VOLUMES_MODE@/$volumes}
  content=${content//@VOLUMES_PATH@/$path}
  content=${content//@ZEALOT_TAG@/$tag}
  content=${content//@POSTGRES_TAG@/$postgres}
  content=${content//@POSTGRES_PGDATA@/$pgdata}
  content=${content//@ZEALOT_PORTS@/$ports}
  content=${content//@WEB_SERVICE@/$web}
  content=${content//@VOLUMES_BLOCK@/$block}
  printf '%s\n' "$content"
}

##
## A compose generated by the old Redis-enabled scripts is still ours (marker
## or legacy header), but carries a service the app no longer reads.
##
state_compose_has_legacy_redis() {
  [[ -f $DOCKER_COMPOSE_FILE ]] || return 1
  grep -qE '^  (redis|zealot-redis):' "$DOCKER_COMPOSE_FILE"
}

##
## Write only when the bytes changed. Returns 1 when the file was already current.
##
state_write() {
  local content=$1 tmp
  tmp=$(mktemp "${DOCKER_COMPOSE_FILE}.XXXXXX")
  printf '%s\n' "$content" > "$tmp"
  if [[ -f $DOCKER_COMPOSE_FILE ]] && cmp -s "$tmp" "$DOCKER_COMPOSE_FILE"; then
    rm -f "$tmp"
    return 1
  fi
  chmod 644 "$tmp"
  mv "$tmp" "$DOCKER_COMPOSE_FILE"
  return 0
}

##
## Generate the compose file once, or leave an existing one alone.
##
state_compose_ensure() {
  local ssl volumes path tag postgres data_path rendered
  local current_ssl current_volumes current_path current_tag current_postgres current_data_path

  STATE_COMPOSE_CHANGED=0
  STATE_COMPOSE_PREEXISTED=0
  [[ -f $DOCKER_COMPOSE_FILE ]] && STATE_COMPOSE_PREEXISTED=1

  if [[ $STATE_COMPOSE_PREEXISTED == 1 ]] && ! state_managed; then
    echo "WARN: $DOCKER_COMPOSE_FILE was not generated by zealot-docker; leaving it untouched." >&2
    echo "      Move it away or generate a fresh one if you want this script to manage it." >&2
    return 0
  fi

  ssl=$(state_ssl_mode) || ssl=""
  volumes=$(state_volumes_mode) || volumes=""
  path=$(state_volumes_path) || path=""
  tag=$(state_image_tag) || tag="$ZEALOT_TAG"

  ssl=${ssl:-false}
  volumes=${volumes:-external}
  [[ $volumes == local ]] || path=""

  if [[ $volumes == local && -z $path ]]; then
    echo "ERROR: local volumes need a path; set ZEALOT_STORED_PATH or answer the prompt." >&2
    return 1
  fi

  if [[ $STATE_COMPOSE_PREEXISTED == 0 ]]; then
    postgres=$POSTGRES_TAG_FRESH
    data_path="/var/lib/postgresql/data/$postgres"
  else
    # The running image is authoritative; the marker is only a cache. Keeping
    # the old tag and mount avoids handing a new server an old data directory.
    postgres=$(state_compose_postgres_tag) || postgres="$POSTGRES_TAG_LEGACY"
    data_path=$(state_compose_postgres_data_path) || data_path="/var/lib/postgresql/data"
    if [[ $postgres != "$POSTGRES_TAG_FRESH" ]]; then
      echo "NOTE: PostgreSQL $postgres is kept for this existing deployment."
      echo "      PostgreSQL $POSTGRES_TAG_FRESH is available for fresh installs; upgrading requires a separate data migration."
    fi
  fi

  rendered=$(state_render "$ssl" "$volumes" "$path" "$tag" "$postgres" "$data_path")

  if [[ $STATE_COMPOSE_PREEXISTED == 0 ]]; then
    state_write "$rendered"
    STATE_COMPOSE_CHANGED=1
    echo "Generated $DOCKER_COMPOSE_FILE (ssl=$ssl, volumes=$volumes, postgres=$postgres${path:+, path=$path})"
    return 0
  fi

  current_ssl=$(state_file_ssl) || current_ssl=""
  current_volumes=$(state_file_volumes) || current_volumes=""
  current_path=$(state_file_path) || current_path=""
  current_tag=$(state_compose_image_tag) || current_tag=""
  current_postgres=$(state_compose_postgres_tag) || current_postgres=""
  current_data_path=$(state_compose_postgres_data_path) || current_data_path=""

  # The marker makes this file ours, so drift is repaired in place. An
  # unmanaged file is never touched (above), and identical input produces
  # identical bytes, so a normal rerun is a no-op.
  if [[ $ssl != "$current_ssl" || $volumes != "$current_volumes" || ${path:-} != "$current_path" || $tag != "$current_tag" || $postgres != "$current_postgres" || $data_path != "$current_data_path" ]] || state_compose_has_legacy_redis; then
    if state_write "$rendered"; then
      STATE_COMPOSE_CHANGED=1
      echo "Updated $DOCKER_COMPOSE_FILE (ssl=$ssl, volumes=$volumes, postgres=$postgres, tag=$tag${path:+, path=$path})"
      echo "  was: ssl=$current_ssl volumes=$current_volumes postgres=$current_postgres tag=$current_tag"
    fi
  else
    echo "$DOCKER_COMPOSE_FILE is up to date"
  fi
}
