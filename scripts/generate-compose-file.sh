echo "${_group}Generating docker-compose.yml ..."

# All state reads/writes go through scripts/deploy-state.sh. This script is
# only the banner + the one call that renders the file.
state_compose_ensure

echo "${_endgroup}"
