echo "${_group}Turning things off ..."

# A rerun that leaves docker-compose.yml byte-identical must not stop a running
# stack: "configure again" and "restart my deployment" are different intents.
# state_compose_ensure() records whether it rewrote the file.
if [[ "${STATE_COMPOSE_PREEXISTED:-0}" == 1 && "${STATE_COMPOSE_CHANGED:-0}" == 1 ]]; then
  if [[ -n "$MINIMIZE_DOWNTIME" ]]; then
    # Stop everything but proxy service
    $dc rm -fsv $($dc config --services | grep -v -E '^(web)$')
  else
    $dc down -t $STOP_TIMEOUT --rmi local --remove-orphans
  fi
else
  echo "Nothing to stop"
fi

echo "${_endgroup}"
