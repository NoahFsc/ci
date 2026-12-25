# shellcheck shell=bash
# API Node + front Vue servi par nginx, une image par application, sans base.
# `web` relaie l'API : tout se contrôle à travers lui.

# verifier CHEMIN
verifier() {
    compose exec -T web wget -qO /dev/null "http://127.0.0.1$1" || echouer "$1 ne répond pas"
    echo "  $1 ok"
}
