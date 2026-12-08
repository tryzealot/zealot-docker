echo "${_group}Generating domain ..."

# The domain must end up in .env even when it came from env.sh: compose passes
# .env into the app container, but does not forward arbitrary host variables.
DOMAIN="${ZEALOT_DOMAIN:-}"
[ -n "$DOMAIN" ] || DOMAIN=$(state_env_value ZEALOT_DOMAIN) || DOMAIN=""

if [ -z "$DOMAIN" ]; then
  if [ "${ASSUME_YES:-0}" == 1 ]; then
    echo "ERROR: ZEALOT_DOMAIN is required; set it in .env." >&2
    exit 1
  fi
  echo "Input zealot domain, without http(s):// (eg, zealot.test)."
  printf "ZEALOT_DOMAIN="
  read -r DOMAIN
fi

if [ -z "$DOMAIN" ]; then
  echo "ERROR: empty ZEALOT_DOMAIN, aborting." >&2
  exit 1
fi

# Accept a pasted URL and store the bare host.
DOMAIN=${DOMAIN#http://}
DOMAIN=${DOMAIN#https://}
DOMAIN=${DOMAIN%/}

if state_env_set ZEALOT_DOMAIN "$DOMAIN"; then
  echo "Domain written to .env"
else
  echo "Domain already set, skipped"
fi

echo "${_endgroup}"
