echo "${_group}Configuring cert file(s) ..."

CADDY_VOLUME_PATH="${CADDY_PATH}${CADDY_ROOTFS_PATH}"
CADDY_FILE="${CADDY_VOLUME_PATH}/${CADDYFILE_NAME}"
CERTS_PATH="${CADDY_VOLUME_PATH}/${CERTS_NAME}"
DOCKER_CADDY_FILE="${CADDY_ROOTFS_PATH}/${CADDYFILE_NAME}"
DOCKER_CERTS_PATH="${CADDY_ROOTFS_PATH}/${CERTS_NAME}"

##
## Check or generate Caddyfile
##
check_or_generate_caddyfile () {
  mkdir -p "$CADDY_VOLUME_PATH" "$CERTS_PATH"
  if [ -f "$CADDY_FILE" ]; then
    echo "${CADDY_FILE} file already exists, skipped."
  else
    echo "Creating $CADDY_FILE file"
    cp -n "$TEMPLATE_CADDY_FILE" "$CADDY_FILE"
  fi
}

##
## Check or configure Let's Encrypt SSL
##
check_or_configure_letsencrypt_ssl () {
  local email
  email="${ZEALOT_CERT_EMAIL:-}"
  [ -n "$email" ] || email=$(state_env_value ZEALOT_CERT_EMAIL) || email=""

  if [ -z "$email" ]; then
    if [ "${ASSUME_YES:-0}" == 1 ]; then
      echo "ERROR: ZEALOT_CERT_EMAIL is required for Let's Encrypt; set it in .env." >&2
      return 1
    fi
    echo "What is your email for Let's Encrypt?"
    printf "ZEALOT_CERT_EMAIL="
    read -r email
  fi

  if [ -z "$email" ]; then
    echo "ERROR: empty ZEALOT_CERT_EMAIL, aborting." >&2
    return 1
  fi

  if state_env_set ZEALOT_CERT_EMAIL "$email"; then
    echo "Let's Encrypt email written to .env"
  else
    echo "Let's Encrypt email already set, skipped"
  fi

  check_or_generate_caddyfile
  ZEALOT_USE_SSL=letsencrypt
}

##
## Check or generate self signed SSL
##
check_or_generate_selfsigned_ssl () {
  local domain cert_name key_name cert_file key_file waited docker_certs_escaped
  domain="${ZEALOT_DOMAIN:-}"
  [ -n "$domain" ] || domain=$(state_env_value ZEALOT_DOMAIN) || domain=""

  if [ -z "$domain" ]; then
    echo "ERROR: ZEALOT_DOMAIN is required for a self-signed certificate." >&2
    return 1
  fi

  echo "${_group}Configuring self signed SSL/TLS cert ... ${domain}"

  cert_name="${domain}.pem"
  key_name="${domain}-key.pem"
  cert_file="${CERTS_PATH}/${cert_name}"
  key_file="${CERTS_PATH}/${key_name}"

  if [ -f "$cert_file" ] && [ -f "$key_file" ]; then
    echo "Certificate already exists, skipped: $cert_file"
  else
    # -w makes mkcert write the leaf cert/key into the mounted CAROOT instead
    # of relying on the image's WORKDIR.
    docker run --rm --name zealot-mkcert \
      -v "$(pwd)/${CERTS_PATH}:/root/.local/share/mkcert" \
      -w /root/.local/share/mkcert \
      icyleafcn/mkcert \
      /bin/ash -c "mkcert -install && mkcert ${domain}" 1> /dev/null || true

    waited=0
    while [ $waited -lt 30 ] && { [ ! -f "$cert_file" ] || [ ! -f "$key_file" ]; }; do
      sleep 1
      waited=$((waited + 1))
    done

    if [ ! -f "$cert_file" ] || [ ! -f "$key_file" ]; then
      echo "ERROR: mkcert did not produce $cert_file / $key_file after 30s." >&2
      return 1
    fi

    echo "Generated cert and key to $CERTS_PATH"
  fi

  state_env_set ZEALOT_CERT "$cert_name" || true
  state_env_set ZEALOT_CERT_KEY "$key_name" || true

  check_or_generate_caddyfile

  if grep -qF '{$ZEALOT_CERT_EMAIL}' "$CADDY_FILE"; then
    docker_certs_escaped=$(printf '%s' "$DOCKER_CERTS_PATH" | sed -e 's/[\/&|]/\\&/g')
    sed -i -e "s|{\$ZEALOT_CERT_EMAIL}|${docker_certs_escaped}/{\$ZEALOT_CERT} ${docker_certs_escaped}/{\$ZEALOT_CERT_KEY}|" "$CADDY_FILE"
    clean_sed_temp_file "$CADDY_FILE"
    echo "Self-signed cert and key written to $CADDY_FILE"
  fi

  ZEALOT_USE_SSL=self-signed
}

##
## Start deploy flow
##
choose_ssl_mode () {
  local action
  if [ "${ASSUME_YES:-0}" == 1 ]; then
    SSL_CHOICE=letsencrypt
    return 0
  fi

  printf "How do you deploy?\n\
  Use [L]et's Encrypt SSL (default)\n\
  Use [S]elf-signed SSL\n\
  Do [n]ot use SSL? \n"
  read -r -n 1 action
  echo ""

  case "$action" in
    S | s ) SSL_CHOICE=self-signed;;
    N | n ) SSL_CHOICE=false;;
    * ) SSL_CHOICE=letsencrypt;;
  esac
}

# Only the question is skipped when the state is already known. The action
# always runs, so a half-finished install (missing Caddyfile or cert) heals.
forced=$(state_forced_ssl) || forced=""
desired=$(state_ssl_mode) || desired=""
if [ -z "$desired" ] || { [ "${RECONFIGURE:-0}" == 1 ] && [ -z "$forced" ]; }; then
  choose_ssl_mode
  desired=$SSL_CHOICE
fi

case "$desired" in
  letsencrypt) check_or_configure_letsencrypt_ssl || exit 1;;
  self-signed) check_or_generate_selfsigned_ssl || exit 1;;
  false) ZEALOT_USE_SSL=false;;
  *) echo "ERROR: invalid SSL mode '$desired' (expected letsencrypt, self-signed, or false)." >&2; exit 1;;
esac

echo "${_endgroup}"
