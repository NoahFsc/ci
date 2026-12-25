# shellcheck shell=bash disable=SC2034
BASE=sqlite
SQLITE=/data/projet.sqlite

controler() {
    verifier /up '*/*' 200
    verifier / 'text/html' 200
}
