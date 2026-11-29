echo "${_group}Generating secret key ..."

secret=$(state_env_value SECRET_KEY_BASE) || secret=""
if [ -z "$secret" ]; then
  # Keep installs that still only carry the deprecated SECRET_TOKEN working.
  secret=$(state_env_value SECRET_TOKEN) || secret=""
fi

if [ -n "$secret" ]; then
  echo "Secret key already set, skipped"
else
  # pipefail is disabled in this subshell: head -c 128 closes the pipe early,
  # which would otherwise make the pipeline (and deploy) fail with SIGPIPE.
  secret=$(set +o pipefail; LC_ALL=C head -c 4096 /dev/urandom | tr -dc 'a-z0-9' | head -c 128)
  state_env_set SECRET_KEY_BASE "$secret" || true
  # Never echo the value: this log is what the issue template asks users to paste.
  echo "Secret key written to .env"
fi

echo "${_endgroup}"
