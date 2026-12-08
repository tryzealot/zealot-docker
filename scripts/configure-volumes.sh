echo "${_group}Configuring Docker volumes ..."

##
## Create the named volume if it is missing. Idempotent on purpose: an earlier
## install may have created only some of them.
##
ensure_volume() {
  local name=$1
  if docker volume inspect "$name" >/dev/null 2>&1; then
    echo "Volume $name already exists"
  else
    docker volume create --name="$name" >/dev/null
    echo "Created volume $name"
  fi
}

create_external_volumes() {
  ensure_volume zealot-uploads
  ensure_volume zealot-backup
  ensure_volume zealot-postgres
  ZEALOT_VOLUMES_MODE=external
  ZEALOT_VOLUMES_PATH=""
}

configure_local_volumes() {
  local path=$1
  if [ -z "$path" ]; then
    echo "ERROR: local volumes need a path; set ZEALOT_STORED_PATH or answer the prompt." >&2
    return 1
  fi
  mkdir -p "$path/zealot/uploads" "$path/zealot/backup" "$path/postgres"
  ZEALOT_VOLUMES_MODE=local
  ZEALOT_VOLUMES_PATH=$path
  echo "Using local path: $path"
}

choose_volumes() {
  local path action
  if [ "${ASSUME_YES:-0}" == 1 ]; then
    VOLUMES_CHOICE=external
    return 0
  fi

  printf "Which way do you choose to storage zealot data?\n\
  Use Docker [V]olumes (default)\n\
  Use [L]ocal file system\n"
  read -r -n 1 action
  echo ""

  case "$action" in
    L | l )
      path=$(state_volumes_path) || path=""
      if [ -z "$path" ]; then
        printf "ZEALOT_STORED_PATH="
        read -r path
      fi
      VOLUMES_PATH_CHOICE=$path
      VOLUMES_CHOICE=local;;
    * )
      VOLUMES_CHOICE=external;;
  esac
}

# Only the question is skipped when the state is already known. The action
# always runs, so a volume deleted by hand gets recreated.
forced=$(state_forced_volumes) || forced=""
desired=$(state_volumes_mode) || desired=""
if [ -z "$desired" ] || { [ "${RECONFIGURE:-0}" == 1 ] && [ -z "$forced" ]; }; then
  choose_volumes
  desired=$VOLUMES_CHOICE
fi

case "$desired" in
  external) create_external_volumes;;
  local) configure_local_volumes "${VOLUMES_PATH_CHOICE:-$(state_volumes_path || true)}" || exit 1;;
  *) echo "ERROR: invalid volumes mode '$desired' (expected external or local)." >&2; exit 1;;
esac

echo "${_endgroup}"
