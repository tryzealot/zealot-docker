if [[ "$MINIMIZE_DOWNTIME" ]]; then
  echo "${_group}Waiting for Zealot to start ..."

  # Start the whole setup, except the TLS sidecar.
  $dc up -d --remove-orphans $($dc config --services | grep -v -E '^(web)$')

  if $dc config --services | grep -qx 'web'; then
    $dc exec -T web caddy reload --config /etc/caddy/Caddyfile
  fi

  # Make sure everything is up.
  $dc up -d

  echo "${_endgroup}"
else
  echo ""
  echo "-----------------------------------------------------------------"
  echo ""
  echo "You're all done! Run the following command to get Zealot running:"
  echo ""
  if [[ "${_ENV}" =~ ".env.custom" ]]; then
    echo "  $dc_base --env-file ${_ENV} up -d"
  else
    echo "  $dc_base up -d"
  fi
  echo ""
  echo "-----------------------------------------------------------------"
  echo ""
fi
