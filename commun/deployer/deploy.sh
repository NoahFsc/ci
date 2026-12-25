#!/usr/bin/env bash
#
# Déploie la stack du répertoire courant. Variables attendues :
#   IMAGE_TAG    version à déployer, épinglée dans le .env
#   DEPLOY_PATH  répertoire de la stack, pour les messages
#   OVERLAY      surcouche compose facultative (staging)
#   SOURCE       URL du dépôt, pour ne purger que ses images
#   GHCR_USER, GHCR_TOKEN  login jetable au registre
#
# stack.sh (commun à la stack) définit preparer et verifier.
# projet.sh (dans deploy/ du projet) définit controler et ses réglages.

set -euo pipefail

: "${IMAGE_TAG:?IMAGE_TAG est requis}"
: "${DEPLOY_PATH:?DEPLOY_PATH est requis}"
: "${SOURCE:?SOURCE est requis}"
: "${GHCR_USER:?GHCR_USER est requis}"
: "${GHCR_TOKEN:?GHCR_TOKEN est requis}"

fichiers=(-f compose.yml)
[ -z "${OVERLAY:-}" ] || fichiers+=(-f "$OVERLAY")

compose() {
    docker compose "${fichiers[@]}" "$@"
}

echouer() {
    echo "$1" >&2
    compose ps || true
    compose logs --tail 50 || true
    exit 1
}

# Lit une valeur du .env comme Compose : dernière occurrence, guillemets
# retirés, « $$ » ramené à « $ » hors guillemets simples. Jamais de `source` :
# le .env n'est pas du shell.
lire_env() {
    local valeur
    valeur=$(sed -n "s/^$1=//p" .env | tail -n 1)
    valeur=${valeur%$'\r'}
    case $valeur in
        \'*\') valeur=${valeur#?}; printf '%s' "${valeur%?}"; return ;;
        \"*\") valeur=${valeur#?}; valeur=${valeur%?} ;;
    esac
    printf '%s' "${valeur//\$\$/\$}"
}

epingler_version() {
    grep -q '^IMAGE_TAG=' .env || { echo "IMAGE_TAG absent de ${DEPLOY_PATH}/.env" >&2; exit 1; }
    sed -i "s|^IMAGE_TAG=.*|IMAGE_TAG=${IMAGE_TAG}|" .env
    grep -qx "IMAGE_TAG=${IMAGE_TAG}" .env || { echo "Réécriture de IMAGE_TAG échouée" >&2; exit 1; }
}

preparer() { :; }
controler() { :; }

# shellcheck source=/dev/null
source ./stack.sh
# shellcheck source=/dev/null
source ./projet.sh

# Login jetable : le serveur ne garde aucun token, et `deploy` sert à d'autres
# stacks dont les login et logout ne doivent pas toucher celui-ci.
DOCKER_CONFIG=$(mktemp -d)
export DOCKER_CONFIG
trap 'rm -rf "$DOCKER_CONFIG"' EXIT
printf '%s' "$GHCR_TOKEN" | docker login ghcr.io -u "$GHCR_USER" --password-stdin

compose config -q
epingler_version
compose pull
preparer
compose up -d --remove-orphans --wait --wait-timeout 120 || echouer "Les services ne sont pas sains"
controler

docker image prune -af --filter "label=org.opencontainers.image.source=${SOURCE}" --filter 'until=168h'
echo "${IMAGE_TAG} déployé dans ${DEPLOY_PATH}"
