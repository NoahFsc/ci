# shellcheck shell=bash
# Laravel + Inertia + Vue, une image `app` (nginx + PHP-FPM).
#
# Réglages de projet.sh :
#   BASE=sqlite    SQLITE=/data/xxx.sqlite, chemin dans le conteneur
#   BASE=mariadb   identifiants DB_* du .env, conteneur MARIADB_CONTAINER du .env,
#                  sinon mariadb-staging avec OVERLAY et mariadb-prod sans
#   apres_migration  fonction facultative (seeders idempotents)

SAUVEGARDES=data/backups
GARDER_SAUVEGARDES=10
sauvegarde=

apres_migration() { :; }

artisan() {
    compose run --rm --no-deps app php artisan "$@"
}

# `.backup` de sqlite3, sûr pendant les écritures.
sauvegarder_sqlite() {
    : "${SQLITE:?SQLITE est requis dans projet.sh}"
    # Créé avant le premier montage, sinon Docker le crée en root.
    mkdir -p data
    sauvegarde="$(date +%Y%m%d-%H%M%S)-avant-${IMAGE_TAG//[^A-Za-z0-9._-]/_}.sqlite"
    # shellcheck disable=SC2016
    compose run --rm --no-deps -e GARDER="$GARDER_SAUVEGARDES" -e BASE="$SQLITE" -e NOM="$sauvegarde" app sh -c '
        set -e
        [ -s "$BASE" ] || { echo "Pas encore de base, rien à sauvegarder"; exit 0; }
        dossier=$(dirname "$BASE")/backups
        mkdir -p "$dossier"
        sqlite3 "$BASE" ".backup '\''$dossier/$NOM'\''"
        echo "Sauvegarde : $dossier/$NOM"
        ls -1t "$dossier"/*.sqlite | tail -n +$((GARDER + 1)) | xargs -r rm -f
    '
}

# Le mot de passe passe par l'environnement de docker exec : il n'apparaît ni
# dans les logs, ni dans les arguments visibles par `ps`.
sauvegarder_mariadb() {
    local base utilisateur hote conteneur partiel connexion=()
    base=$(lire_env DB_DATABASE)
    utilisateur=$(lire_env DB_USERNAME)
    # Le compose peut remplacer le DB_HOST du .env : le conteneur en service fait foi.
    hote=$(compose exec -T app printenv DB_HOST 2>/dev/null || lire_env DB_HOST)
    conteneur=$(lire_env MARIADB_CONTAINER)
    [ -n "$conteneur" ] || conteneur=$([ -n "${OVERLAY:-}" ] && echo mariadb-staging || echo mariadb-prod)
    [ -n "$base" ] && [ -n "$utilisateur" ] \
        || { echo "DB_DATABASE ou DB_USERNAME absent de ${DEPLOY_PATH}/.env" >&2; exit 1; }
    # En TCP quand l'hôte est connu : un compte limité au sous-réseau n'existe pas pour localhost.
    [ -z "$hote" ] || connexion=(--protocol=TCP -h "$hote")

    mkdir -p "$SAUVEGARDES"
    chmod 700 "$SAUVEGARDES"
    sauvegarde="${SAUVEGARDES}/$(date +%Y%m%d-%H%M%S)-avant-${IMAGE_TAG//[^A-Za-z0-9._-]/_}.sql.gz"
    partiel="${sauvegarde}.partiel"

    if ! (
        umask 077
        MYSQL_PWD=$(lire_env DB_PASSWORD)
        export MYSQL_PWD
        docker exec -e MYSQL_PWD "$conteneur" \
            mariadb-dump ${connexion[@]+"${connexion[@]}"} -u "$utilisateur" \
            --single-transaction --quick --no-tablespaces --databases "$base" | gzip > "$partiel"
    ) || ! gzip -dc "$partiel" | tail -n 1 | grep -q '^-- Dump completed'; then
        rm -f "$partiel"
        echo "Sauvegarde de ${base} échouée, arrêt avant la migration. Le .env pointe déjà sur ${IMAGE_TAG}." >&2
        exit 1
    fi

    mv "$partiel" "$sauvegarde"
    chmod 600 "$sauvegarde"
    echo "Sauvegarde : ${DEPLOY_PATH}/${sauvegarde} ($(du -h "$sauvegarde" | cut -f1))"
    # shellcheck disable=SC2012
    ls -1t "$SAUVEGARDES"/*-avant-*.sql.gz | tail -n +$((GARDER_SAUVEGARDES + 1)) | xargs -r rm -f
}

preparer() {
    case ${BASE:-} in
        sqlite) sauvegarder_sqlite ;;
        mariadb) sauvegarder_mariadb ;;
        *) echo "BASE doit valoir sqlite ou mariadb dans projet.sh" >&2; exit 1 ;;
    esac
    artisan migrate --force || echouer "Migration échouée. Sauvegarde d'avant migration : ${sauvegarde}"
    apres_migration
}

# verifier CHEMIN ACCEPT CODE
verifier() {
    local code
    code=$(compose exec -T app curl -s -o /dev/null -w '%{http_code}' -H "Accept: $2" "http://127.0.0.1$1" 2>/dev/null || echo 000)
    [ "$code" = "$3" ] || echouer "$1 a répondu ${code}, attendu $3"
    echo "  $1 -> ${code}"
}
